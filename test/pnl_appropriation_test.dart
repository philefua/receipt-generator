import 'package:excel/excel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_generator/features/finance/models/finance_settings.dart';
import 'package:receipt_generator/features/finance/models/fund_entry.dart';
import 'package:receipt_generator/features/finance/report_adapter.dart';
import 'package:receipt_generator/features/finance/report_data.dart';
import 'package:receipt_generator/features/finance/report_engine.dart';
import 'package:receipt_generator/features/finance/report_period.dart';
import 'package:receipt_generator/features/finance/report_workbook.dart';
import 'package:receipt_generator/models/receipt.dart';

// A partnership's profit and loss ends with an appropriation of profit: what
// was shared with each partner in the period, and what is not yet shared. One
// sale of 100,000.00 in November 2026 is the whole profit (10,000,000 kobo).

FinanceSettings _settings() => FinanceSettings(
    paidFromOptions: List<String>.of(FinanceSettings.defaultPaidFrom));

Receipt _sale() => Receipt(
      receiptCode: 'R1',
      issuedAt: DateTime(2026, 11, 10, 10),
      items: [
        const ReceiptItem(
            productId: 'p',
            name: 'Banner',
            unitPrice: 100000,
            quantity: 1,
            lineTotal: 100000),
      ],
      subtotal: 100000,
      discountPercent: 0,
      discountAmount: 0,
      totalPayable: 100000,
      cashierName: 'Front Desk',
      customerName: 'Ada',
      customerWhatsapp: '08030000000',
      depositPaid: 100000,
      balanceOwed: 0,
    );

FundEntry _share(String id, String person, int amount, DateTime date,
        {bool loss = false, bool voided = false}) =>
    FundEntry(
      id: id,
      kind: loss ? FundKind.lossShare : FundKind.profitShare,
      date: date,
      createdAt: date,
      amountMinor: amount,
      personId: person,
      voidedAt: voided ? date : null,
      voidReason: voided ? 'test' : null,
    );

final _names = {'a': 'Ada', 'b': 'Bola'};
final _period =
    ReportPeriod.custom(DateTime(2026, 11, 1), DateTime(2026, 11, 30));

ReportData _report({
  required bool partnership,
  List<FundEntry> funds = const [],
}) =>
    ReportEngine.generate(
        ReportAdapter.build(
          financeSettings: _settings(),
          receipts: [_sale()],
          fundEntries: funds,
          partnership: partnership,
          partnerNames: _names,
        ),
        _period);

void main() {
  final shares = [
    _share('s1', 'a', 6000000, DateTime(2026, 11, 30)),
    _share('s2', 'b', 3000000, DateTime(2026, 11, 30)),
    // A loss share for Bola in the period reduces what she was given.
    _share('s3', 'b', 500000, DateTime(2026, 11, 15), loss: true),
    // Last year's share is outside the period.
    _share('s4', 'a', 4000000, DateTime(2025, 12, 31)),
    // A voided share is not counted.
    _share('s5', 'a', 900000, DateTime(2026, 11, 20), voided: true),
  ];

  group('appropriation of profit', () {
    test('lists what each partner was given in the period', () {
      final d = _report(partnership: true, funds: shares);
      expect(d.pnl.netProfitBeforeTaxMinor, 10000000);
      expect(d.pnl.showAppropriation, isTrue);
      expect([for (final a in d.pnl.appropriation) a.name], ['Ada', 'Bola']);
      expect(d.pnl.appropriation[0].amountMinor, 6000000);
      expect(d.pnl.appropriation[1].amountMinor, 2500000);
    });

    test('profit not yet shared is the net profit less what was shared', () {
      final d = _report(partnership: true, funds: shares);
      expect(d.pnl.sharedMinor, 8500000);
      expect(d.pnl.notYetSharedMinor, 1500000);
    });

    test('nothing shared yet: all of the profit is not yet shared', () {
      final d = _report(partnership: true);
      expect(d.pnl.showAppropriation, isTrue);
      expect(d.pnl.appropriation, isEmpty);
      expect(d.pnl.notYetSharedMinor, 10000000);
    });

    test('a period without the year end shares none', () {
      final d = ReportEngine.generate(
          ReportAdapter.build(
            financeSettings: _settings(),
            receipts: [_sale()],
            fundEntries: shares,
            partnership: true,
            partnerNames: _names,
          ),
          ReportPeriod.custom(DateTime(2026, 11, 1), DateTime(2026, 11, 14)));
      expect(d.pnl.appropriation, isEmpty);
    });

    test('a business that is not a partnership has no appropriation', () {
      final d = _report(partnership: false, funds: shares);
      expect(d.pnl.showAppropriation, isFalse);
      expect(d.pnl.appropriation, isEmpty);
      expect(d.pnl.netProfitBeforeTaxMinor, 10000000);
    });

    test('the profit itself is not changed by sharing it', () {
      final plain = _report(partnership: false);
      final shared = _report(partnership: true, funds: shares);
      expect(shared.pnl.netProfitBeforeTaxMinor,
          plain.pnl.netProfitBeforeTaxMinor);
      expect(shared.pnl.netProfitAfterTaxMinor,
          plain.pnl.netProfitAfterTaxMinor);
      expect(shared.summary.netProfitMinor, plain.summary.netProfitMinor);
    });
  });

  group('Excel export', () {
    int rows(ReportData report) => Excel.decodeBytes(
            ReportWorkbook.build(report, businessName: 'Shop'))
        .tables['P&L']!
        .maxRows;

    test('the P&L sheet gains a blank row, a heading, a line for each '
        'partner and the profit not yet shared', () {
      final plain = _report(partnership: false);
      final shared = _report(partnership: true, funds: shares);
      // blank + heading + 2 partners + not yet shared
      expect(rows(shared), rows(plain) + 5);
    });

    test('with nothing shared there is only the not yet shared line', () {
      final plain = _report(partnership: false);
      final none = _report(partnership: true);
      expect(rows(none), rows(plain) + 3);
    });
  });
}
