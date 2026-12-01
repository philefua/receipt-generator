import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_generator/features/finance/report_engine.dart';
import 'package:receipt_generator/features/finance/report_inputs.dart';
import 'package:receipt_generator/features/finance/report_period.dart';

import 'report_fixtures.dart';

ReportPettyCashTopUp top(DateTime d, num naira, {bool voided = false}) =>
    ReportPettyCashTopUp(date: d, amountMinor: m(naira), voided: voided);

void main() {
  final period =
      ReportPeriod.custom(DateTime(2026, 11, 1), DateTime(2026, 11, 30));

  test('the Summary shows the balance at the end of the period', () {
    final input = ReportInput(
      expenses: [
        exp('c1', DateTime(2026, 11, 12), 'seed_op_rent', 'Rent', 'operating',
            300, 'Cash'),
        exp('b1', DateTime(2026, 11, 13), 'seed_op_rent', 'Rent', 'operating',
            700, 'Bank transfer'),
        exp('d1', DateTime(2026, 11, 14), 'seed_np_drawings', 'Owner drawings',
            'non_pnl', 100, 'Cash'),
        exp('v1', DateTime(2026, 11, 15), 'seed_op_rent', 'Rent', 'operating',
            5000, 'Cash',
            voided: true),
      ],
      pettyCash: [
        top(DateTime(2026, 11, 2), 1000),
        top(DateTime(2026, 11, 20), 500),
        top(DateTime(2026, 11, 21), 999, voided: true),
        top(DateTime(2026, 12, 2), 4000), // after the period
      ],
    );
    final rep = ReportEngine.generate(input, period);
    // 1,500 in, less 300 and 100 paid from Cash. Bank and voided are not counted.
    expect(rep.summary.pettyCashBalanceMinor, m(1100));
    // The Cash and Bank expenses count in expenses as any other.
    expect(rep.expenses.totalMinor, m(1000));
  });

  test('top-ups change neither profit nor cash movement', () {
    final base = dataset();
    ReportInput withTopUps(List<ReportPettyCashTopUp> t) => ReportInput(
          settings: base.settings,
          receipts: base.receipts,
          expenses: base.expenses,
          writeoffs: base.writeoffs,
          stockCounts: base.stockCounts,
          assets: base.assets,
          loans: base.loans,
          repayments: base.repayments,
          legacy: base.legacy,
          pettyCash: t,
        );
    final a = ReportEngine.generate(withTopUps(const []), period);
    final b = ReportEngine.generate(
        withTopUps([top(DateTime(2026, 11, 2), 123456)]), period);
    expect(b.summary.netProfitMinor, a.summary.netProfitMinor);
    expect(b.summary.cashInMinor, a.summary.cashInMinor);
    expect(b.summary.cashOutMinor, a.summary.cashOutMinor);
    expect(b.summary.cashNetMinor, a.summary.cashNetMinor);
    expect(b.cashflow.closingBalanceMinor, a.cashflow.closingBalanceMinor);
  });

  test('a shop that never used petty cash sees no petty cash line', () {
    expect(ReportEngine.generate(dataset(), period).summary.pettyCashBalanceMinor,
        isNull);
    final allVoided = ReportInput(
      pettyCash: [top(DateTime(2026, 11, 2), 100, voided: true)],
    );
    expect(
        ReportEngine.generate(allVoided, period).summary.pettyCashBalanceMinor,
        isNull);
  });

  test('the balance can be negative', () {
    final input = ReportInput(
      expenses: [
        exp('e1', DateTime(2026, 11, 12), 'seed_op_rent', 'Rent', 'operating',
            900, 'Cash'),
      ],
      pettyCash: [top(DateTime(2026, 11, 2), 400)],
    );
    expect(ReportEngine.generate(input, period).summary.pettyCashBalanceMinor,
        m(-500));
  });
}
