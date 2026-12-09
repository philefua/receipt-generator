import 'package:excel/excel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_generator/features/finance/report_data.dart';
import 'package:receipt_generator/features/finance/report_workbook.dart';

import 'report_fixtures.dart';

// With VAT switched on, profit leaves out the VAT inside sales and adds back
// the input VAT on costs. Cash and receivables are not touched. The November
// 2026 shop in report_fixtures.dart has 7.5% VAT, sales of 149,000 and input
// VAT of 300 (direct) and 750 (operating) on live expenses. A voided expense
// carries 999 and must be ignored.

void main() {
  final off = novReport(dataset());
  final on = novReport(dataset(vat: true));

  group('VAT off', () {
    test('nothing changes', () {
      expect(off.pnl.vatOnSalesMinor, 0);
      expect(off.pnl.inputVatRecoverableMinor, 0);
      expect(off.pnl.netProfitBeforeTaxMinor, 8209118);
    });
  });

  group('VAT on', () {
    test('VAT in sales is taken out of profit', () {
      // 149,000 x 7.5 / 107.5 = 10,395.35
      expect(on.pnl.revenueMinor, off.pnl.revenueMinor);
      expect(on.pnl.vatOnSalesMinor, 1039535);
      expect(on.pnl.grossProfitMinor,
          off.pnl.grossProfitMinor - 1039535);
    });

    test('input VAT on direct and operating costs is added back', () {
      // 300 + 750. The voided 999 is left out.
      expect(on.pnl.inputVatRecoverableMinor, m(1050));
      expect(
          on.pnl.operatingProfitBeforeDepreciationMinor,
          off.pnl.operatingProfitBeforeDepreciationMinor -
              1039535 +
              m(1050));
    });

    test('net profit is the old profit less VAT owed', () {
      expect(on.pnl.netProfitBeforeTaxMinor,
          off.pnl.netProfitBeforeTaxMinor - 1039535 + m(1050));
      expect(on.summary.netProfitMinor, on.pnl.netProfitBeforeTaxMinor);
      expect(on.summary.grossProfitMinor, on.pnl.grossProfitMinor);
    });

    test('the VAT figure on the filing sheet is the same one', () {
      expect(on.filing.vatCollectedMinor, on.pnl.vatOnSalesMinor);
      expect(on.filing.vatPayableMinor, 1039535 - m(1050));
    });

    test('cash and receivables are untouched', () {
      expect(on.cashflow.netChangeMinor, off.cashflow.netChangeMinor);
      expect(on.cashflow.cashInMinor, off.cashflow.cashInMinor);
      expect(on.receivables.totalMinor, off.receivables.totalMinor);
      expect(on.sales.revenueMinor, off.sales.revenueMinor);
    });

    test('the workbook P&L has two more lines than with VAT off', () {
      int rows(ReportData report) => Excel.decodeBytes(
              ReportWorkbook.build(report, businessName: 'Shop'))
          .tables['P&L']!
          .maxRows;
      expect(rows(on), rows(off) + 2);
    });
  });
}
