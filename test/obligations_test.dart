import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_generator/features/finance/obligations.dart';

void main() {
  test('a bill falls as it is paid and survives saving', () {
    final bill = Obligation(
        id: '1',
        kind: Obligation.supplier,
        name: 'Ink',
        date: DateTime(2026, 1, 10),
        amount: 1000,
        payments: [(date: DateTime(2026, 2, 1), amount: 400)]);
    final saved = Obligation.decode(bill.encode());
    expect(saved.balanceAt(DateTime(2026, 1, 1)), 0);
    expect(saved.balanceAt(DateTime(2026, 1, 31)), 1000);
    expect(saved.balanceAt(DateTime(2026, 2, 1)), 600);
    expect(saved.copy(voidReason: 'x').balanceAt(DateTime(2026, 3, 1)), 0);
  });

  test('a prepayment is used up month by month', () {
    final rent = Obligation(
        id: '2',
        kind: Obligation.prepayment,
        name: 'Rent',
        date: DateTime(2026),
        amount: 1200,
        months: 12);
    expect(rent.balanceAt(DateTime(2026, 1, 31)), 1100);
    expect(rent.balanceAt(DateTime(2026, 12, 31)), 0);
  });
}
