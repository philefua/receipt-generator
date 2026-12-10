import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_generator/features/finance/cash_settlements.dart';
import 'package:receipt_generator/features/finance/obligations.dart';
import 'package:receipt_generator/features/finance/tax_payables.dart';

void main() {
  final day = DateTime(2026, 12, 8);
  final bill = Obligation(
      id: '1',
      kind: Obligation.supplier,
      name: 'Ink',
      date: day,
      amount: 1000,
      payments: [(date: day, amount: 300), (date: day, amount: 200)],
      paidFrom: ['cash', floatCash]);
  final tax = TaxEntry(
      id: '2',
      tax: 'VAT',
      remittance: true,
      date: day,
      amount: 50,
      paidFrom: floatCash);

  int total(Obligation o, TaxEntry t) =>
      floatOutFor([o], [t]).fold(0, (sum, e) => sum + e.amountMinor);

  test('only new float payments leave the float, and voids return them', () {
    expect(total(bill, tax), 250);
    expect(total(bill.copy(voidReason: 'x'), tax.voided('x')), 0);
  });
}
