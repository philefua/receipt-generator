import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_generator/features/finance/statement_figures.dart';

void main() {
  test('no statement sheets without confirmed opening balances', () {
    expect(statementSheets(DateTime.now()), isEmpty);
  });
}
