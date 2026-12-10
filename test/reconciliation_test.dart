import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_generator/features/finance/reconciliation.dart';

void main() {
  test('timing items are allowed for before comparing', () {
    expect(
        reconciliationDifference(
            book: 1000, actual: 900, inTransit: 300, unpresented: 200),
        0);
    expect(reconciliationDifference(book: 1000, actual: 950), -50);
  });
}
