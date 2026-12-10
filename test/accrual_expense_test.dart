import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_generator/features/finance/obligations.dart';
import 'package:receipt_generator/features/finance/tax_payables.dart';

void main() {
  final nov = (DateTime(2026, 11), DateTime(2026, 11, 30));
  final dec = (DateTime(2026, 12), DateTime(2026, 12, 31));

  Obligation make(String kind, String category) => Obligation(
      id: '1',
      kind: kind,
      name: 'x',
      date: DateTime(2026, 11, 5),
      amount: 1200,
      months: 12,
      category: category,
      payments: [(date: DateTime(2026, 12, 1), amount: 1200)]);

  test('a bill is an expense when incurred, not when paid', () {
    final bill = Obligation.decode(make(Obligation.supplier, 'ink').encode());
    expect(bill.category, 'ink');
    expect(bill.expenseBetween(nov.$1, nov.$2), 1200);
    expect(bill.expenseBetween(dec.$1, dec.$2), 0);
  });

  test('stock bought on credit is not an expense', () {
    final bill = make(Obligation.supplier, Obligation.stockCategory);
    expect(bill.expenseBetween(nov.$1, nov.$2), 0);
  });

  test('a prepayment counts one share a month', () {
    final rent = make(Obligation.prepayment, 'rent');
    expect(rent.expenseBetween(nov.$1, nov.$2), 100);
    expect(rent.expenseBetween(dec.$1, dec.$2), 100);
  });

  test('only pension and income tax charges are expenses', () {
    int cost(String tax, {bool paid = false}) => TaxEntry(
            id: '1',
            tax: tax,
            remittance: paid,
            date: DateTime(2026, 11, 5),
            amount: 500)
        .expenseBetween(nov.$1, nov.$2);
    expect(cost('Pension'), 500);
    expect(cost('VAT'), 0);
    expect(cost('Income tax', paid: true), 0);
  });
}
