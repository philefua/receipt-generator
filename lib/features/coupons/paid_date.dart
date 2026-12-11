import 'package:hive/hive.dart';

import '../../models/receipt.dart';
import '../finance/finance_boxes.dart';
import '../finance/legacy_balance_resolver.dart';
import '../finance/legacy_link_repository.dart';
import '../finance/models/receipt_link.dart';

/// Works out the date a sale became fully paid. That date starts the sale's
/// coupon window.
///
/// Read-only. It never touches the balance maths: whether a sale is fully
/// paid at all is decided by `BalanceRepository.outstandingByCode`; this only
/// says WHEN, from records that already exist:
///   - a sale paid in full at the counter: its own date;
///   - otherwise the latest of the linked `-B` balance receipts, the linked
///     older (typed) balance receipts, and the active write-offs
///     ("Settle with adjustment"). A voided write-off no longer counts, so
///     voiding one and settling again later moves the date forward.
class PaidDate {
  PaidDate._();

  /// Pure rule. Never earlier than [issuedAt].
  static DateTime fromDates({
    required DateTime issuedAt,
    required bool paidInFullAtIssue,
    Iterable<DateTime> balancePaymentDates = const <DateTime>[],
    Iterable<DateTime> settlementDates = const <DateTime>[],
  }) {
    var latest = issuedAt;
    if (paidInFullAtIssue) return latest;
    for (final d in balancePaymentDates) {
      if (d.isAfter(latest)) latest = d;
    }
    for (final d in settlementDates) {
      if (d.isAfter(latest)) latest = d;
    }
    return latest;
  }

  /// The date [sale] became fully paid, read from the records.
  ///
  /// [receipts] is the receipt list the caller already has. [legacyLinked]
  /// and [links] can be passed in to avoid reading them again; when omitted
  /// they are read here. Call this only for a sale that is fully paid.
  static DateTime forSale(
    Receipt sale, {
    required Iterable<Receipt> receipts,
    Iterable<LegacyBalanceEntry>? legacyLinked,
    Iterable<ReceiptLink>? links,
  }) {
    final code = sale.receiptCode;

    final payments = <DateTime>[
      for (final r in receipts)
        if (r.isBalancePayment && r.linkedReceiptId == code) r.issuedAt,
    ];
    for (final e in legacyLinked ?? _legacyLinked()) {
      if (e.originalCode == code && e.appliedMinor > 0) {
        payments.add(e.issuedAt);
      }
    }

    final settlements = <DateTime>[
      for (final l in links ?? _links())
        if (l.kind == ReceiptLink.kindWriteoff &&
            l.voidedAt == null &&
            (l.originalReceiptCode == code || l.receiptCode == code))
          l.createdAt,
    ];

    return fromDates(
      issuedAt: sale.issuedAt,
      paidInFullAtIssue: sale.balanceOwed < 0.005,
      balancePaymentDates: payments,
      settlementDates: settlements,
    );
  }

  static List<LegacyBalanceEntry> _legacyLinked() {
    try {
      return LegacyLinkRepository.instance.resolve().linked;
    } catch (_) {
      return const <LegacyBalanceEntry>[];
    }
  }

  static List<ReceiptLink> _links() {
    try {
      if (!Hive.isBoxOpen(FinanceBoxes.receiptLinksBox)) {
        return const <ReceiptLink>[];
      }
      return Hive.box<ReceiptLink>(FinanceBoxes.receiptLinksBox).values
          .toList();
    } catch (_) {
      return const <ReceiptLink>[];
    }
  }
}
