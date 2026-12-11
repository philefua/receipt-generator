import 'package:hive/hive.dart';

import '../../models/receipt.dart';
import 'coupon_boxes.dart';
import 'models/coupon_batch.dart';
import 'models/coupon_code.dart';
import 'trusted_clock.dart';

/// Where a manager code stands right now.
///
/// Order of precedence: used, voided, expired, active. A used code can never
/// be voided; an expired code stays listed as expired.
enum CouponState { active, used, expired, voided }

/// One manager code with its current state.
class CouponRow {
  final CouponCode code;
  final CouponState state;

  /// The date of the receipt that used the code. Set only when [state] is
  /// used.
  final DateTime? usedOn;

  const CouponRow({required this.code, required this.state, this.usedOn});
}

/// One batch with its counts, for the history list.
class BatchSummary {
  final CouponBatch batch;

  /// Not yet used, not voided and not expired: can still be given out.
  final int unused;
  final int used;
  final int expired;
  final int voided;

  /// The last valid day of the codes in this batch.
  final DateTime lastValidDay;

  const BatchSummary({
    required this.batch,
    required this.unused,
    required this.used,
    required this.expired,
    required this.voided,
    required this.lastValidDay,
  });

  int get total => unused + used + expired + voided;
}

/// What the Manager "Coupon Codes" screens read and change. No screens in
/// here, so it can be tested on its own.
///
/// Used-state is never stored: a code is used when a receipt saved after the
/// coupon update carries it in its coupon reference.
class CouponAdmin {
  CouponAdmin._();
  static final CouponAdmin instance = CouponAdmin._();

  static const String _receiptsBoxName = 'receipts_box';

  /// Codes used so far, with the date of the receipt that used each one.
  Map<String, DateTime> _usedCodes() {
    final used = <String, DateTime>{};
    try {
      if (Hive.isBoxOpen(_receiptsBoxName)) {
        for (final r in Hive.box<Receipt>(_receiptsBoxName).values) {
          if (r.issuedCouponPercent != null &&
              !r.isBalancePayment &&
              r.couponReference.isNotEmpty) {
            used.putIfAbsent(r.couponReference, () => r.issuedAt);
          }
        }
      }
    } catch (_) {
      // Receipts not readable: treat every code as not used here. The
      // cashier-side check (CouponService.validate) is the one that counts.
    }
    return used;
  }

  CouponRow _classify(
    CouponCode code,
    Map<String, DateTime> used,
    DateTime today,
  ) {
    final usedOn = used[code.code];
    if (usedOn != null) {
      return CouponRow(code: code, state: CouponState.used, usedOn: usedOn);
    }
    if (code.isVoided) {
      return CouponRow(code: code, state: CouponState.voided);
    }
    if (today.isAfter(TrustedClock.dateOnly(code.expiresOn))) {
      return CouponRow(code: code, state: CouponState.expired);
    }
    return CouponRow(code: code, state: CouponState.active);
  }

  List<CouponCode> _allCodes() =>
      CouponBoxes.codes?.values.toList() ?? <CouponCode>[];

  /// Every batch, newest first, with its counts.
  List<BatchSummary> batches() {
    final batchBox = CouponBoxes.batches;
    if (batchBox == null) return <BatchSummary>[];
    final used = _usedCodes();
    final today = TrustedClock.instance.trustedToday();

    final byBatch = <String, List<CouponCode>>{};
    for (final c in _allCodes()) {
      byBatch.putIfAbsent(c.batchId, () => <CouponCode>[]).add(c);
    }

    final list = <BatchSummary>[];
    for (final batch in batchBox.values) {
      var unused = 0, usedCount = 0, expired = 0, voided = 0;
      DateTime? last;
      for (final c in byBatch[batch.batchId] ?? const <CouponCode>[]) {
        switch (_classify(c, used, today).state) {
          case CouponState.active:
            unused++;
          case CouponState.used:
            usedCount++;
          case CouponState.expired:
            expired++;
          case CouponState.voided:
            voided++;
        }
        final day = TrustedClock.dateOnly(c.expiresOn);
        if (last == null || day.isAfter(last)) last = day;
      }
      final created = TrustedClock.dateOnly(batch.createdAt);
      list.add(
        BatchSummary(
          batch: batch,
          unused: unused,
          used: usedCount,
          expired: expired,
          voided: voided,
          lastValidDay:
              last ??
              DateTime(
                created.year,
                created.month,
                created.day + batch.validityDays,
              ),
        ),
      );
    }
    list.sort((a, b) => b.batch.createdAt.compareTo(a.batch.createdAt));
    return list;
  }

  /// The codes of one batch, each with its state.
  List<CouponRow> rowsForBatch(String batchId) {
    final used = _usedCodes();
    final today = TrustedClock.instance.trustedToday();
    final codes = _allCodes().where((c) => c.batchId == batchId).toList()
      ..sort((a, b) {
        final byTime = a.createdAt.compareTo(b.createdAt);
        return byTime != 0 ? byTime : a.code.compareTo(b.code);
      });
    return [for (final c in codes) _classify(c, used, today)];
  }

  /// The codes that can still be given out again: not used, not voided and
  /// not expired.
  List<CouponCode> shareableCodes(String batchId) => [
    for (final r in rowsForBatch(batchId))
      if (r.state == CouponState.active) r.code,
  ];

  /// Voids one unused code. Returns a message for the manager when it cannot
  /// be done, or null when the code is voided.
  Future<String?> voidCode(String code) async {
    final record = CouponBoxes.codes?.get(code);
    if (record == null) return 'Code not found.';
    final row = _classify(
      record,
      _usedCodes(),
      TrustedClock.instance.trustedToday(),
    );
    switch (row.state) {
      case CouponState.used:
        return 'This code has been used and cannot be voided.';
      case CouponState.voided:
        return 'This code is already voided.';
      case CouponState.expired:
        return 'This code has already expired.';
      case CouponState.active:
        record.status = CouponCode.statusVoided;
        await record.save();
        return null;
    }
  }
}
