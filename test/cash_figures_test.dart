import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_generator/features/finance/loan_math.dart';
import 'package:receipt_generator/features/finance/petty_cash_math.dart';
import 'package:receipt_generator/features/finance/report_engine.dart';
import 'package:receipt_generator/features/finance/report_inputs.dart';
import 'package:receipt_generator/features/finance/report_period.dart';

final DateTime _day = DateTime(2026, 11, 10);

ReportPettyCashTopUp _top(int minor, String source) =>
    ReportPettyCashTopUp(date: _day, amountMinor: minor, source: source);

void main() {
  final period =
      ReportPeriod.custom(DateTime(2026, 11, 1), DateTime(2026, 11, 30));

  test('cash taken by the owner is drawings in the Cashflow', () {
    final c = ReportEngine.generate(
      ReportInput(pettyCashOuts: [
        ReportPettyCashOut(date: _day, amountMinor: 5000, ownerTook: true),
      ]),
      period,
    ).cashflow;
    expect(c.ownerDrawingsMinor, 5000);
    expect(c.netChangeMinor, -5000);
    expect(c.cashOutMinor, 5000);
  });

  test('"Other" petty cash in and out is shown as not yet classified', () {
    final c = ReportEngine.generate(
      ReportInput(
        pettyCash: [_top(9000, PettyCashSource.other)],
        pettyCashOuts: [
          ReportPettyCashOut(date: _day, amountMinor: 2000, other: true),
        ],
      ),
      period,
    ).cashflow;
    expect(c.otherPettyInMinor, 9000);
    expect(c.otherPettyOutMinor, 2000);
    expect(c.netChangeMinor, 7000);
    expect(c.cashInMinor - c.cashOutMinor, c.netChangeMinor);
  });

  test('a bank withdrawal is a transfer, not cash in', () {
    final c = ReportEngine.generate(
      ReportInput(pettyCash: [_top(4000, PettyCashSource.bankWithdrawal)]),
      period,
    ).cashflow;
    expect(c.netChangeMinor, 0);
    expect(c.cashInMinor, 0);
    expect(c.byMethod.firstWhere((m) => m.method == 'Cash').netMinor, 4000);
  });

  test('loans, assets and repayments in Cash move the float', () {
    final input = ReportInput(
      pettyCash: [_top(1000, PettyCashSource.bankWithdrawal)],
      pettyCashAutoFrom: DateTime(2026, 11, 1),
      loans: [
        ReportLoan(
          id: 'l1',
          lenderName: 'Director',
          receivedInto: 'Cash',
          spec: LoanSpec(
              id: 'l1', dateReceived: _day, principalMinor: 50000),
        ),
      ],
    );
    expect(ReportEngine.generate(input, period).summary.pettyCashBalanceMinor,
        51000);
  });

  test('entries before the start day do not move the float', () {
    expect(
      floatEntriesSince(DateTime(2026, 11, 11),
          [FloatEntry(date: _day, amountMinor: 1)]),
      isEmpty,
    );
    expect(floatEntriesSince(null, [FloatEntry(date: _day, amountMinor: 1)]),
        isEmpty);
  });
}
