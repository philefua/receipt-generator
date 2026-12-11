import 'dart:math';

import 'package:hive/hive.dart';
import 'package:uuid/uuid.dart';

import '../../models/receipt.dart';
import '../finance/balance_repository.dart';
import '../finance/legacy_balance_resolver.dart';
import '../finance/legacy_link_repository.dart';
import 'coupon_boxes.dart';
import 'coupon_math.dart';
import 'models/coupon_batch.dart';
import 'models/coupon_code.dart';
import 'models/coupon_settings.dart';
import 'paid_date.dart';
import 'trusted_clock.dart';

/// Why a code was accepted or refused.
enum CouponReason {
  valid,
  empty,
  notFound,
  voided,
  alreadyUsed,
  expired,
  ownReceipt,
  balanceOwing,
  notACoupon,
  noDiscount,
}

/// Where a valid code came from.
enum CouponSource { manager, receipt }

/// The answer of [CouponService.validate].
class CouponValidation {
  final CouponReason reason;

  /// The code that was checked (trimmed, otherwise exactly as typed).
  final String code;

  /// Set when the code was found.
  final CouponSource? source;

  /// The discount % the code gives. Set only when [reason] is valid.
  final double? allowedPercent;

  /// The last day the code can be used. Set when valid, and when expired
  /// (the day it expired on).
  final DateTime? lastValidDay;

  /// Set when [reason] is alreadyUsed: the date of the receipt that used it.
  final DateTime? usedOn;

  /// The manager batch, for a manager code.
  final String? batchId;

  const CouponValidation({
    required this.reason,
    required this.code,
    this.source,
    this.allowedPercent,
    this.lastValidDay,
    this.usedOn,
    this.batchId,
  });

  bool get isValid => reason == CouponReason.valid;

  static String formatDate(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}/'
      '${d.month.toString().padLeft(2, '0')}/'
      '${d.year.toString().padLeft(4, '0')}';

  /// The message for the cashier.
  String get message {
    switch (reason) {
      case CouponReason.valid:
        final who = source == CouponSource.manager
            ? 'manager code'
            : 'receipt code';
        final until = lastValidDay == null
            ? ''
            : ', valid until ${formatDate(lastValidDay!)}';
        return 'Valid ($who)$until';
      case CouponReason.empty:
        return 'Enter a coupon code.';
      case CouponReason.notFound:
        return 'Code not found. Codes are case-sensitive.';
      case CouponReason.voided:
        return 'Code voided';
      case CouponReason.alreadyUsed:
        return usedOn == null
            ? 'Already used'
            : 'Already used on ${formatDate(usedOn!)}';
      case CouponReason.expired:
        return lastValidDay == null
            ? 'Code expired'
            : 'Code expired on ${formatDate(lastValidDay!)}';
      case CouponReason.ownReceipt:
        return "Can't use this sale's own receipt";
      case CouponReason.balanceOwing:
        return 'Receipt still has a balance owing';
      case CouponReason.notACoupon:
        return 'Not a valid coupon';
      case CouponReason.noDiscount:
        return 'This receipt has no coupon discount';
    }
  }
}

/// Raised by [CouponService.generateBatch] with a message for the manager.
class CouponException implements Exception {
  final String message;
  const CouponException(this.message);

  @override
  String toString() => message;
}

/// What [CouponService.generateBatch] returns once everything is saved.
class CouponBatchResult {
  final CouponBatch batch;

  /// The codes, in the order they were generated.
  final List<CouponCode> codes;

  const CouponBatchResult({required this.batch, required this.codes});
}

/// Generates manager coupon codes and checks any coupon code.
///
/// There is no "redeem" step. A code is used when a receipt saved after the
/// coupon update carries it in its coupon reference, so saving the receipt IS
/// the redemption. All dates come from [TrustedClock].
class CouponService {
  /// [codeFactory] is for tests: it supplies the candidate codes.
  CouponService({Random? random, this.codeFactory})
    : _random = random ?? Random.secure();

  static final CouponService instance = CouponService();

  final Random _random;
  final String Function()? codeFactory;

  static const String _receiptsBoxName = 'receipts_box';

  /// Capitals and digits without 0, O, 1, I and L (31 characters).
  static const String alphabet = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';

  // ---------------------------------------------------------------------
  // Generating a batch
  // ---------------------------------------------------------------------

  String _chunk() => String.fromCharCodes(<int>[
    for (var i = 0; i < 4; i++)
      alphabet.codeUnitAt(_random.nextInt(alphabet.length)),
  ]);

  String _candidate(String prefix) =>
      codeFactory != null ? codeFactory!() : '$prefix-${_chunk()}-${_chunk()}';

  /// Makes [quantity] codes that each give [percent]%, saves them, and only
  /// then returns them. Throws [CouponException] (and saves nothing) when an
  /// input is out of range or coupon data is not available.
  ///
  /// The codes are written in one `putAll`, then the batch record. If the
  /// batch record fails, the codes (which nobody has seen yet) are removed
  /// again so nothing half-made is left.
  Future<CouponBatchResult> generateBatch({
    required int quantity,
    required double percent,
  }) async {
    final problem = CouponMath.validateBatchInput(
      quantity: quantity,
      percent: percent,
    );
    if (problem != null) throw CouponException(problem);

    final codesBox = CouponBoxes.codes;
    final batchesBox = CouponBoxes.batches;
    if (codesBox == null || batchesBox == null) {
      throw const CouponException(
        'Coupon data is not available on this device.',
      );
    }

    final clock = TrustedClock.instance;
    await clock.raise();

    final settings = CouponBoxes.settings;
    final rawPrefix = settings.couponPrefix.trim();
    final prefix = rawPrefix.isEmpty ? CouponSettings.defaultPrefix : rawPrefix;
    final storedDays = settings.couponValidityDays;
    final days = storedDays < 1 ? 1 : (storedDays > 365 ? 365 : storedDays);

    final today = clock.trustedToday();
    final createdAt = clock.trustedNow();
    final expiresOn = DateTime(today.year, today.month, today.day + days);
    final rounded = CouponMath.roundPercent(percent);
    final batchId = const Uuid().v4();

    // A code must never equal an existing code or receipt code.
    final receiptCodes = <String>{
      for (final r in _readReceipts()) r.receiptCode,
    };
    final made = <String, CouponCode>{};
    while (made.length < quantity) {
      final candidate = _candidate(prefix);
      if (made.containsKey(candidate) ||
          codesBox.containsKey(candidate) ||
          receiptCodes.contains(candidate)) {
        continue;
      }
      made[candidate] = CouponCode(
        code: candidate,
        batchId: batchId,
        discountPercent: rounded,
        createdAt: createdAt,
        expiresOn: expiresOn,
      );
    }

    final batch = CouponBatch(
      batchId: batchId,
      quantity: quantity,
      discountPercent: rounded,
      createdAt: createdAt,
      validityDays: days,
    );

    try {
      await codesBox.putAll(made);
      await batchesBox.put(batchId, batch);
    } catch (e) {
      try {
        await codesBox.deleteAll(made.keys);
      } catch (_) {
        // Best effort: the codes were never returned, so nobody holds them.
      }
      throw const CouponException(
        'The coupon batch could not be saved. Nothing was generated.',
      );
    }

    return CouponBatchResult(
      batch: batch,
      codes: made.values.toList(growable: false),
    );
  }

  // ---------------------------------------------------------------------
  // Checking a code
  // ---------------------------------------------------------------------

  /// Checks a code. Raises the trusted date first, then runs [validateSync].
  Future<CouponValidation> validate(
    String input, {
    String? currentReceiptCode,
  }) async {
    await TrustedClock.instance.raise();
    return validateSync(input, currentReceiptCode: currentReceiptCode);
  }

  /// The same check with no `await` in it, so the save-time re-check can run
  /// back to back with the receipt write.
  ///
  /// [currentReceiptCode] is the receipt number of the sale being built, if
  /// it has one, so a sale cannot use its own code. [receipts] is the receipt
  /// list the caller already has; when omitted the receipts box is read.
  ///
  /// Order: trim; manager code (voided, used, expired); otherwise receipt code
  /// (balance receipt, own sale, no discount, balance owing, used, expired);
  /// else not found.
  CouponValidation validateSync(
    String input, {
    String? currentReceiptCode,
    Iterable<Receipt>? receipts,
  }) {
    final code = input.trim();
    if (code.isEmpty) {
      return CouponValidation(reason: CouponReason.empty, code: code);
    }

    final all = (receipts ?? _readReceipts()).toList();
    final today = TrustedClock.instance.trustedToday();

    // 1. A manager code.
    final manager = CouponBoxes.codes?.get(code);
    if (manager != null) {
      if (manager.isVoided) {
        return CouponValidation(
          reason: CouponReason.voided,
          code: code,
          source: CouponSource.manager,
          batchId: manager.batchId,
        );
      }
      final usedBy = _redeemedBy(code, all);
      if (usedBy != null) {
        return CouponValidation(
          reason: CouponReason.alreadyUsed,
          code: code,
          source: CouponSource.manager,
          usedOn: usedBy.issuedAt,
          batchId: manager.batchId,
        );
      }
      final lastDay = TrustedClock.dateOnly(manager.expiresOn);
      if (today.isAfter(lastDay)) {
        return CouponValidation(
          reason: CouponReason.expired,
          code: code,
          source: CouponSource.manager,
          lastValidDay: lastDay,
          batchId: manager.batchId,
        );
      }
      return CouponValidation(
        reason: CouponReason.valid,
        code: code,
        source: CouponSource.manager,
        allowedPercent: manager.discountPercent,
        lastValidDay: lastDay,
        batchId: manager.batchId,
      );
    }

    // 2. A receipt code, matched exactly (case-sensitive, any length).
    Receipt? sale;
    for (final r in all) {
      if (r.receiptCode == code) {
        sale = r;
        break;
      }
    }
    if (sale == null) {
      return CouponValidation(reason: CouponReason.notFound, code: code);
    }

    final legacyLinked = _legacyLinked();
    final legacyCodes = <String>{for (final e in legacyLinked) e.code};
    if (sale.isBalancePayment || legacyCodes.contains(code)) {
      return CouponValidation(
        reason: CouponReason.notACoupon,
        code: code,
        source: CouponSource.receipt,
      );
    }
    if (currentReceiptCode != null && currentReceiptCode == code) {
      return CouponValidation(
        reason: CouponReason.ownReceipt,
        code: code,
        source: CouponSource.receipt,
      );
    }

    // Saved while the manager had receipt-code discounts set to 0%: its code
    // gives nothing, now or later.
    final issued = sale.issuedCouponPercent;
    if (issued != null && issued <= 0) {
      return CouponValidation(
        reason: CouponReason.noDiscount,
        code: code,
        source: CouponSource.receipt,
      );
    }

    // Fully paid: the existing balance logic, not a new calculation.
    final outstanding = BalanceRepository.outstandingByCode(all);
    if ((outstanding[code] ?? 0) != 0) {
      return CouponValidation(
        reason: CouponReason.balanceOwing,
        code: code,
        source: CouponSource.receipt,
      );
    }

    final usedBy = _redeemedBy(code, all);
    if (usedBy != null) {
      return CouponValidation(
        reason: CouponReason.alreadyUsed,
        code: code,
        source: CouponSource.receipt,
        usedOn: usedBy.issuedAt,
      );
    }

    final lastDay = receiptLastValidDay(
      sale,
      receipts: all,
      legacyLinked: legacyLinked,
    );
    if (today.isAfter(lastDay)) {
      return CouponValidation(
        reason: CouponReason.expired,
        code: code,
        source: CouponSource.receipt,
        lastValidDay: lastDay,
      );
    }
    return CouponValidation(
      reason: CouponReason.valid,
      code: code,
      source: CouponSource.receipt,
      allowedPercent:
          sale.issuedCouponPercent ?? CouponSettings.legacyReceiptPercent,
      lastValidDay: lastDay,
    );
  }

  // ---------------------------------------------------------------------
  // Helpers
  // ---------------------------------------------------------------------

  /// The last day a sale's own code can be used: the day the sale became
  /// fully paid plus the days stored on the receipt (21 for a receipt from
  /// before the update). Read only from the receipt's own records, never
  /// from the current settings. Call it for a fully paid sale.
  static DateTime receiptLastValidDay(
    Receipt sale, {
    required Iterable<Receipt> receipts,
    Iterable<LegacyBalanceEntry>? legacyLinked,
  }) {
    final paid = TrustedClock.dateOnly(
      PaidDate.forSale(sale, receipts: receipts, legacyLinked: legacyLinked),
    );
    final days =
        sale.issuedCouponValidDays ?? CouponSettings.legacyValidityDays;
    return DateTime(paid.year, paid.month, paid.day + days);
  }

  /// The receipt that used [code], if any: a receipt saved after the update
  /// (it has an issued percent) whose coupon reference is exactly [code].
  /// Free text on older receipts never counts.
  static Receipt? _redeemedBy(String code, List<Receipt> all) {
    for (final r in all) {
      if (r.issuedCouponPercent != null &&
          !r.isBalancePayment &&
          r.couponReference == code) {
        return r;
      }
    }
    return null;
  }

  static List<Receipt> _readReceipts() {
    try {
      if (!Hive.isBoxOpen(_receiptsBoxName)) return const <Receipt>[];
      return Hive.box<Receipt>(_receiptsBoxName).values.toList();
    } catch (_) {
      return const <Receipt>[];
    }
  }

  static List<LegacyBalanceEntry> _legacyLinked() {
    try {
      return LegacyLinkRepository.instance.resolve().linked;
    } catch (_) {
      return const <LegacyBalanceEntry>[];
    }
  }
}
