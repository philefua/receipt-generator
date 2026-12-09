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

  test('a classified cash-out is counted once, under the right heading', () {
    // The report counts a 300.00 "Taken by owner" cash-out as drawings in
    // financing. It was classified as an advance to a director, so it moves
    // to investing; the classifying entry itself is left out of [fund].
    final flow = cashFlow(
        operating: 0,
        investing: 0,
        financing: -30000,
        fund: (_) => 0,
        linkedAdvances: 30000);
    expect(flow['Investing activities'], -30000);
    expect(flow['Financing activities'], 0);
    expect(flow['Net change in cash'], -30000);
  });

  test('bills and tax paid come off operating; "Other" shows on its own', () {
    final flow = cashFlow(
        operating: 10000,
        investing: 0,
        financing: 0,
        fund: (_) => 0,
        billsAndTaxPaid: 4000,
        notClassified: -500);
    expect(flow['Operating activities'], 6000);
    expect(flow['Petty cash "Other", not yet classified'], -500);
    expect(flow['Net change in cash'], 5500);
  });

  test('the change in cash and banks is checked against the records', () {
    final agree = cashFlow(
        operating: 5000,
        investing: 0,
        financing: 0,
        fund: (_) => 0,
        cashAtOpening: 100000,
        cashToday: 105000);
    expect(agree['Not explained by the records'], 0);
    final apart = cashFlow(
        operating: 5000,
        investing: 0,
        financing: 0,
        fund: (_) => 0,
        cashAtOpening: 100000,
        cashToday: 95000);
    expect(apart['Not explained by the records'], -10000);
  });

  test('without the balances there are no check lines', () {
    final flow = cashFlow(
        operating: 1, investing: 0, financing: 0, fund: (_) => 0);
    expect(flow.containsKey('Not explained by the records'), isFalse);
    expect(flow.containsKey('Petty cash "Other", not yet classified'), isFalse);
  });
}
