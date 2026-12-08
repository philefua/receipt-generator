import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_generator/features/finance/models/fund_entry.dart';
import 'package:receipt_generator/features/finance/statements.dart';

void main() {
  test('owner funds join the right cash flow heading', () {
    final amounts = {
      FundKind.shares: 500,
      FundKind.dividend: 100,
      FundKind.directorAdvance: 50,
      FundKind.directorLoan: 999,
    };
    final flow = cashFlow(
        operating: 1000,
        investing: -200,
        financing: 0,
        fund: (k) => amounts[k] ?? 0);
    expect(flow['Investing activities'], -250);
    expect(flow['Financing activities'], 400);
    expect(flow['Net change in cash'], 1150);
  });
}
