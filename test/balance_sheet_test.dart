import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_generator/features/finance/balance_sheet.dart';

void main() {
  test('the difference is shown, not filled in', () {
    const ok = BalanceSheet({'a': 1000}, {'l': 400}, {'e': 600});
    const bad = BalanceSheet({'a': 1000}, {'l': 400}, {'e': 500});
    expect(ok.difference, 0);
    expect(bad.difference, 100);
    expect(BalanceSheet.total(bad.equity), 500);
  });
}
