import 'package:hive/hive.dart';

import '../../models/receipt.dart';
import '../finance/legacy_balance_resolver.dart';
import '../finance/legacy_link_repository.dart';
import 'coupon_boxes.dart';
import 'coupon_service.dart';
import 'models/coupon_batch.dart';
import 'models/coupon_code.dart';
import 'trusted_clock.dart';

/// One coupon that was used on a sale, for the Manager "Redeemed coupons"
/// list. Built only from receipts: a receipt saved after the coupon update
/// (it has an issued percent) that carries a code in its coupon reference.
class RedeemedCoupon {
  /// The code exactly as it was used.
  final String code;

  /// Manager code or receipt code.
  final CouponSource source;

  /// The discount % applied on the sale that used it.
  final double appliedPercent;

  /// When the sale that used it was saved.
  final DateTime usedOn;

  /// The receipt of the sale that used it.
  final String receiptCode;
  final String customerName;
  final String customerWhatsapp;
  final String cashierName;

  /// The discount amount on that sale.
  final double discountAmount;

  /// The manager batch, for a manager code.
  final String? batchId;

  const RedeemedCoupon({
    required this.code,
    required this.source,
    required this.appliedPercent,
    required this.usedOn,
    required this.receiptCode,
    required this.customerName,
    required this.customerWhatsapp,
    required this.cashierName,
    required this.discountAmount,
    this.batchId,
  });

  String get sourceLabel =>
      source == CouponSource.manager ? 'Manager code' : 'Receipt code';
}

/// One row of the Coupons sheet in the Excel history export.
class CouponSheetRow {
  final String code;

  /// "Manager code" or "Receipt code".
  final String source;

  /// The batch a manager code came from (its date and size), else empty.
  final String batch;

  /// The applied % when used, otherwise the % the code gives.
  final double percent;

  /// Unused, Used, Expired or Voided.
  final String status;

  /// The last valid day, when known.
  final DateTime? validUntil;

  /// When it was used, if it was.
  final DateTime? usedOn;

  /// The receipt of the sale that used it, if it was.
  final String usedOnReceipt;

  const CouponSheetRow({
    required this.code,
    required this.source,
    required this.batch,
    required this.percent,
    required this.status,
    this.validUntil,
    this.usedOn,
    this.usedOnReceipt = '',
  });
}

/// Read-only views of coupon use, for the Redeemed coupons list and the
/// Coupons sheet. Nothing here writes anything.
///
/// The pure functions take everything as arguments so they can be tested
/// without Hive. The `fromHive` functions read the boxes and never throw.
class CouponRecords {
  CouponRecords._();

  static const String statusUnused = 'Unused';
  static const String statusUsed = 'Used';
  static const String statusExpired = 'Expired';
  static const String statusVoided = 'Voided';

  static const String _receiptsBoxName = 'receipts_box';

  /// True when [r] used a coupon under the current rules (decision 3): a
  /// sale saved after the update whose coupon reference holds a code. Free
  /// text on older receipts never counts.
  static bool usedACoupon(Receipt r) =>
      r.issuedCouponPercent != null &&
      !r.isBalancePayment &&
      r.couponReference.isNotEmpty;

  /// Every coupon used on a sale, newest first.
  static List<RedeemedCoupon> redeemed(
    Iterable<Receipt> receipts, {
    Map<String, CouponCode> managerCodes = const <String, CouponCode>{},
  }) {
    final list = <RedeemedCoupon>[];
    for (final r in receipts) {
      if (!usedACoupon(r)) continue;
      final manager = managerCodes[r.couponReference];
      list.add(
        RedeemedCoupon(
          code: r.couponReference,
          source: manager != null ? CouponSource.manager : CouponSource.receipt,
          appliedPercent: r.discountPercent,
          usedOn: r.issuedAt,
          receiptCode: r.receiptCode,
          customerName: r.customerName,
          customerWhatsapp: r.customerWhatsapp,
          cashierName: r.cashierName,
          discountAmount: r.discountAmount,
          batchId: manager?.batchId,
        ),
      );
    }
    list.sort((a, b) => b.usedOn.compareTo(a.usedOn));
    return list;
  }

  /// Keeps the entries whose code, receipt, customer name or number contains
  /// [query]. Case is ignored here: this is a search box, not validation.
  static List<RedeemedCoupon> filter(List<RedeemedCoupon> all, String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return all;
    return [
      for (final e in all)
        if (e.code.toLowerCase().contains(q) ||
            e.receiptCode.toLowerCase().contains(q) ||
            e.customerName.toLowerCase().contains(q) ||
            e.customerWhatsapp.toLowerCase().contains(q))
          e,
    ];
  }

  static String batchLabel(CouponBatch? batch, String batchId) {
    if (batch == null) return batchId;
    return '${CouponValidation.formatDate(batch.createdAt)} '
        '(${batch.quantity} codes)';
  }

  /// The rows of the Coupons sheet: every manager code (unused, used,
  /// expired or voided), then every receipt code that has been used.
  ///
  /// [receiptLastValidDay] gives a used receipt code's last valid day from
  /// that receipt's own records; it may return null when unknown.
  static List<CouponSheetRow> sheetRows({
    required List<Receipt> receipts,
    required Iterable<CouponCode> managerCodes,
    required Map<String, CouponBatch> batches,
    required DateTime today,
    required DateTime? Function(Receipt sale) receiptLastValidDay,
  }) {
    final usedBy = <String, Receipt>{};
    for (final r in receipts) {
      if (usedACoupon(r)) usedBy.putIfAbsent(r.couponReference, () => r);
    }

    final managerList = managerCodes.toList()
      ..sort((a, b) {
        final byTime = a.createdAt.compareTo(b.createdAt);
        return byTime != 0 ? byTime : a.code.compareTo(b.code);
      });
    final managerSet = <String>{for (final c in managerList) c.code};

    final rows = <CouponSheetRow>[];
    for (final c in managerList) {
      final used = usedBy[c.code];
      final lastDay = TrustedClock.dateOnly(c.expiresOn);
      final String status;
      if (used != null) {
        status = statusUsed;
      } else if (c.isVoided) {
        status = statusVoided;
      } else if (today.isAfter(lastDay)) {
        status = statusExpired;
      } else {
        status = statusUnused;
      }
      rows.add(
        CouponSheetRow(
          code: c.code,
          source: 'Manager code',
          batch: batchLabel(batches[c.batchId], c.batchId),
          percent: used?.discountPercent ?? c.discountPercent,
          status: status,
          validUntil: lastDay,
          usedOn: used?.issuedAt,
          usedOnReceipt: used?.receiptCode ?? '',
        ),
      );
    }

    final bySaleCode = <String, Receipt>{
      for (final r in receipts)
        if (!r.isBalancePayment) r.receiptCode: r,
    };
    final receiptRows = <CouponSheetRow>[];
    for (final entry in usedBy.entries) {
      if (managerSet.contains(entry.key)) continue;
      final used = entry.value;
      final sale = bySaleCode[entry.key];
      DateTime? lastDay;
      if (sale != null) {
        try {
          lastDay = receiptLastValidDay(sale);
        } catch (_) {
          lastDay = null;
        }
      }
      receiptRows.add(
        CouponSheetRow(
          code: entry.key,
          source: 'Receipt code',
          batch: '',
          percent: used.discountPercent,
          status: statusUsed,
          validUntil: lastDay,
          usedOn: used.issuedAt,
          usedOnReceipt: used.receiptCode,
        ),
      );
    }
    receiptRows.sort((a, b) => a.usedOn!.compareTo(b.usedOn!));
    rows.addAll(receiptRows);
    return rows;
  }

  // ---------------------------------------------------------------------
  // Reading from Hive (never throws)
  // ---------------------------------------------------------------------

  static List<Receipt> _readReceipts() {
    try {
      if (!Hive.isBoxOpen(_receiptsBoxName)) return const <Receipt>[];
      return Hive.box<Receipt>(_receiptsBoxName).values.toList();
    } catch (_) {
      return const <Receipt>[];
    }
  }

  static Map<String, CouponCode> _managerCodes() {
    try {
      final box = CouponBoxes.codes;
      if (box == null) return const <String, CouponCode>{};
      return <String, CouponCode>{for (final c in box.values) c.code: c};
    } catch (_) {
      return const <String, CouponCode>{};
    }
  }

  static Map<String, CouponBatch> _batches() {
    try {
      final box = CouponBoxes.batches;
      if (box == null) return const <String, CouponBatch>{};
      return <String, CouponBatch>{for (final b in box.values) b.batchId: b};
    } catch (_) {
      return const <String, CouponBatch>{};
    }
  }

  static List<LegacyBalanceEntry> _legacyLinked() {
    try {
      return LegacyLinkRepository.instance.resolve().linked;
    } catch (_) {
      return const <LegacyBalanceEntry>[];
    }
  }

  /// The Redeemed coupons list, from the receipts box.
  static List<RedeemedCoupon> redeemedFromHive() =>
      redeemed(_readReceipts(), managerCodes: _managerCodes());

  /// The Coupons sheet rows. [receipts] is the list the export already has;
  /// when omitted the receipts box is read. Returns an empty list if coupon
  /// data cannot be read, so the export still works.
  static List<CouponSheetRow> sheetRowsFromHive({List<Receipt>? receipts}) {
    try {
      final all = receipts ?? _readReceipts();
      List<LegacyBalanceEntry>? legacy;
      return sheetRows(
        receipts: all,
        managerCodes: _managerCodes().values,
        batches: _batches(),
        today: TrustedClock.instance.trustedToday(),
        receiptLastValidDay: (sale) => CouponService.receiptLastValidDay(
          sale,
          receipts: all,
          legacyLinked: legacy ??= _legacyLinked(),
        ),
      );
    } catch (_) {
      return const <CouponSheetRow>[];
    }
  }
}
