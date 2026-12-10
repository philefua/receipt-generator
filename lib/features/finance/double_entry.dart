import 'obligations.dart';
import 'tax_payables.dart';

typedef DatedAmount = ({String label, DateTime date, int amount});

/// Bills, bill payments and tax remittances that an expense could repeat.
List<DatedAmount> settlementItems(
        Iterable<Obligation> bills, Iterable<TaxEntry> taxes) =>
    [
      for (final o in bills)
        if (o.voidReason.isEmpty) ...[
          (label: 'Record: ${o.name}', date: o.date, amount: o.amount),
          for (final p in o.payments)
            (label: 'Payment: ${o.name}', date: p.date, amount: p.amount),
        ],
      for (final t in taxes)
        if (t.remittance && t.voidReason.isEmpty)
          (label: '${t.tax} remittance', date: t.date, amount: t.amount),
    ];

/// Same amount within [days] days. A suggestion only; nothing is changed.
List<(DatedAmount, DatedAmount)> likelyDoubles(
    Iterable<DatedAmount> expenses, Iterable<DatedAmount> items,
    {int days = 3}) {
  int day(DateTime d) =>
      DateTime.utc(d.year, d.month, d.day).millisecondsSinceEpoch ~/ 86400000;
  return [
    for (final e in expenses)
      for (final i in items)
        if (e.amount == i.amount && (day(e.date) - day(i.date)).abs() <= days)
          (e, i),
  ];
}
