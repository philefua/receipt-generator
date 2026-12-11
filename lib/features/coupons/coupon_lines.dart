import 'package:hive/hive.dart';

import '../../models/receipt.dart';
import 'coupon_service.dart';
import 'coupon_share.dart';
import 'models/coupon_settings.dart';
import 'paid_date.dart';
import 'trusted_clock.dart';

/// The short coupon lines printed on receipts, shown in previews and written
/// in the WhatsApp text. Every line is at most 32 characters so it fits the
/// 58 mm printer. The deadline is never stored: it is worked out from the
/// records (the date the sale was fully paid plus the days stored on the
/// receipt), so a reprint always agrees with history.
class CouponLines {
  CouponLines._();

  /// The last valid day: [paid] plus [days], date only.
  static DateTime lastValidDay(DateTime paid, int days) {
    final p = TrustedClock.dateOnly(paid);
    return DateTime(p.year, p.month, p.day + days);
  }

  /// The offer a sale receipt carries for its own code.
  ///
  /// Fully paid at issue: "valid until dd/mm/yyyy". With a balance owing the
  /// deadline is not known yet, so it says how many days follow full payment.
  static List<String> offerLines({
    required double percent,
    required int days,
    required DateTime issuedAt,
    required bool paidInFull,
  }) {
    if (percent <= 0) return const <String>[];
    final head = 'Your code gives ${CouponShare.formatPercent(percent)}% off';
    if (paidInFull) {
      final until = CouponValidation.formatDate(lastValidDay(issuedAt, days));
      return <String>[head, 'Valid until $until'];
    }
    return <String>[head, 'Valid $days days after fully paid'];
  }

  /// The two lines a balance receipt adds when it clears the balance.
  static List<String> balanceClearedLines({
    required String originalCode,
    required DateTime lastDay,
  }) => <String>[
    'Coupon for receipt $originalCode',
    'valid until ${CouponValidation.formatDate(lastDay)}',
  ];

  /// Offer lines for a saved sale receipt. Empty for a balance receipt and for
  /// a receipt saved before the coupon update (it has no stored percent).
  static List<String> saleOfferLinesFor(Receipt r) {
    try {
      if (r.isBalancePayment) return const <String>[];
      final percent = r.issuedCouponPercent;
      if (percent == null) return const <String>[];
      return offerLines(
        percent: percent,
        days: r.issuedCouponValidDays ?? CouponSettings.legacyValidityDays,
        issuedAt: r.issuedAt,
        paidInFull: r.balanceOwed < 0.005,
      );
    } catch (_) {
      return const <String>[];
    }
  }

  /// The deadline lines for a balance receipt that clears its sale's balance.
  /// Empty when the receipt leaves a balance, is not a balance receipt, its
  /// sale cannot be found, or that sale's code gives no discount (saved while
  /// receipt-code discounts were 0%). "Settle with adjustment" has no receipt, so it
  /// prints nothing. [receipts] defaults to the receipts box.
  static List<String> balanceClearedLinesFor(
    Receipt balanceReceipt, {
    Iterable<Receipt>? receipts,
  }) {
    try {
      if (!balanceReceipt.isBalancePayment) return const <String>[];
      if (balanceReceipt.balanceOwed >= 0.005) return const <String>[];
      final code = balanceReceipt.linkedReceiptId;
      if (code == null || code.isEmpty) return const <String>[];

      final all = (receipts ?? _readReceipts()).toList();
      Receipt? sale;
      for (final r in all) {
        if (r.receiptCode == code && !r.isBalancePayment) {
          sale = r;
          break;
        }
      }
      if (sale == null) return const <String>[];
      // A sale saved while receipt-code discounts were 0% has no coupon.
      final issued = sale.issuedCouponPercent;
      if (issued != null && issued <= 0) return const <String>[];

      // The clearing receipt may not be in the box yet when it is printed.
      final withThis = all.any((r) => r.receiptCode == balanceReceipt.receiptCode)
          ? all
          : <Receipt>[...all, balanceReceipt];
      final paid = PaidDate.forSale(sale, receipts: withThis);
      final days =
          sale.issuedCouponValidDays ?? CouponSettings.legacyValidityDays;
      return balanceClearedLines(
        originalCode: code,
        lastDay: lastValidDay(paid, days),
      );
    } catch (_) {
      return const <String>[];
    }
  }

  static List<Receipt> _readReceipts() {
    try {
      if (!Hive.isBoxOpen('receipts_box')) return const <Receipt>[];
      return Hive.box<Receipt>('receipts_box').values.toList();
    } catch (_) {
      return const <Receipt>[];
    }
  }
}
