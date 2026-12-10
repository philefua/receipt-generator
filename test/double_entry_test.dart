import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_generator/features/finance/double_entry.dart';
import 'package:receipt_generator/features/finance/obligations.dart';

void main() {
  DatedAmount expense(int day, int amount) =>
      (label: 'e', date: DateTime(2026, 12, day), amount: amount);

  test('matches the same amount close in date, ignoring voided bills', () {
    final bill = Obligation(
        id: '1',
        kind: Obligation.supplier,
        name: 'Ink',
        date: DateTime(2026, 12, 1),
        amount: 1000);
    final items = settlementItems([bill], const []);
    expect(likelyDoubles([expense(4, 1000)], items), hasLength(1));
    expect(likelyDoubles([expense(5, 1000)], items), isEmpty);
    expect(likelyDoubles([expense(1, 999)], items), isEmpty);
    expect(settlementItems([bill.copy(voidReason: 'x')], const []), isEmpty);
  });
}
