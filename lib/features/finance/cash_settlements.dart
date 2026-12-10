import 'package:hive/hive.dart';

import 'finance_boxes.dart';
import 'obligations.dart';
import 'petty_cash_math.dart';
import 'tax_payables.dart';

/// The paid-from value for cash that comes out of the petty cash float.
/// Cash entries saved before this link existed hold another value and are
/// left alone, so nothing is deducted twice.
const floatCash = 'petty_cash_float';

/// Cash that left the float to pay bills, prepayments and taxes. Voided
/// records drop out, which puts the money back.
List<FloatEntry> floatOutFor(
        Iterable<Obligation> bills, Iterable<TaxEntry> taxes) =>
    [
      for (final o in bills)
        if (o.voidReason.isEmpty)
          if (o.kind == Obligation.prepayment) ...[
            if (o.paidFrom.contains(floatCash))
              FloatEntry(date: o.date, amountMinor: o.amount),
          ] else
            for (var i = 0; i < o.payments.length; i++)
              if (i < o.paidFrom.length && o.paidFrom[i] == floatCash)
                FloatEntry(
                    date: o.payments[i].date,
                    amountMinor: o.payments[i].amount),
      for (final t in taxes)
        if (t.remittance && t.voidReason.isEmpty && t.paidFrom == floatCash)
          FloatEntry(date: t.date, amountMinor: t.amount),
    ];

List<FloatEntry> cashSettlementEntries() {
  Iterable<String> read(String name) => Hive.isBoxOpen(name)
      ? Hive.box<dynamic>(name).values.whereType<String>()
      : const [];
  return floatOutFor(
    read(FinanceBoxes.obligationsBox).map(Obligation.decode),
    read(FinanceBoxes.taxBox).map(TaxEntry.decode),
  );
}
