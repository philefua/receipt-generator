import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_generator/features/finance/models/petty_cash_out.dart';
import 'package:receipt_generator/features/finance/petty_cash_math.dart';
import 'package:receipt_generator/features/finance/report_data.dart';
import 'package:receipt_generator/features/finance/report_engine.dart';
import 'package:receipt_generator/features/finance/report_inputs.dart';
import 'package:receipt_generator/features/finance/report_period.dart';

ReportInput input(List<ReportPettyCashOut> outs) => ReportInput(
      receipts: [
        ReportReceipt(
            code: 'S1',
            issuedAt: DateTime(2026, 11, 10),
            totalMinor: 1000000,
            depositMinor: 1000000,
            paymentMethod: 'Cash'),
        ReportReceipt(
            code: 'S2',
            issuedAt: DateTime(2026, 11, 11),
            totalMinor: 500000,
            depositMinor: 500000,
            paymentMethod: 'Bank transfer'),
      ],
      expenses: [
        ReportExpense(
            id: 'e1',
            date: DateTime(2026, 11, 12),
            categoryId: 'x',
            categoryName: 'Fuel',
            group: 'operating',
            amountMinor: 100000,
            paidFrom: 'Cash'),
      ],
      pettyCashOuts: outs,
    );

MethodCash method(CashflowSection c, String name) =>
    c.byMethod.firstWhere((m) => m.method == name);

void main() {
  final period =
      ReportPeriod.custom(DateTime(2026, 11, 1), DateTime(2026, 11, 30));
  final base = ReportEngine.generate(input(const []), period).cashflow;

  ReportPettyCashOut banked({bool voided = false, String to = 'Bank transfer', DateTime? on}) =>
      ReportPettyCashOut(
        date: on ?? DateTime(2026, 11, 15),
        amountMinor: 700000,
        banked: true,
        toMethod: to,
        voided: voided,
      );

  group('banked cash is a transfer between methods', () {
    test('totals do not move, Cash goes down and Bank goes up', () {
      final c = ReportEngine.generate(input([banked()]), period).cashflow;
      expect(c.netChangeMinor, base.netChangeMinor);
      expect(c.closingBalanceMinor, base.closingBalanceMinor);
      expect(c.cashInMinor, base.cashInMinor);
      expect(c.cashOutMinor, base.cashOutMinor);
      expect(method(c, 'Cash').netMinor, 200000);
      expect(method(c, 'Bank transfer').netMinor, 1200000);
      expect(c.byMethod.fold<int>(0, (a, m) => a + m.netMinor),
          c.netChangeMinor);
    });

    test('voided, non-banked and out-of-period entries are ignored', () {
      for (final o in [
        banked(voided: true),
        const ReportPettyCashOut(date: _d, amountMinor: 700000),
        banked(on: DateTime(2026, 12, 2)),
      ]) {
        final c = ReportEngine.generate(input([o]), period).cashflow;
        expect(method(c, 'Cash').netMinor, 900000);
      }
    });

    test('no destination shows on the Not recorded line', () {
      final c = ReportEngine.generate(input([banked(to: '')]), period).cashflow;
      expect(method(c, 'Not recorded').transferInMinor, 700000);
      expect(c.netChangeMinor, base.netChangeMinor);
    });
  });

  test('cash-out model keeps toMethod and fromImport', () {
    final o = PettyCashCashOut(
      id: 'po_1',
      date: DateTime(2026, 11, 20),
      createdAt: DateTime(2026, 11, 20, 9),
      amountMinor: 250000,
      reason: CashOutReason.banked,
      toMethod: 'Bank transfer',
      fromImport: true,
    );
    final back = PettyCashCashOut.tryParse(o.toJsonString())!;
    expect(back.toMethod, 'Bank transfer');
    expect(back.fromImport, isTrue);
    final voided = PettyCashCashOut.tryParse(
        o.voided(DateTime(2026, 11, 21), 'x').toJsonString())!;
    expect(voided.toMethod, 'Bank transfer');
  });
}

final DateTime _d = DateTime(2026, 11, 15);
