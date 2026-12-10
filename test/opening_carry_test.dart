import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_generator/features/finance/balance_sheet.dart';
import 'package:receipt_generator/features/finance/bank_ledger.dart';
import 'package:receipt_generator/features/finance/opening_balances.dart';
import 'package:receipt_generator/features/finance/opening_carry.dart';
import 'package:receipt_generator/features/finance/report_inputs.dart';

void main() {
  final date = DateTime(2026, 11, 1);

  // A balanced opening set: assets 400,000.00; payables and loans 100,000.00;
  // capital and retained earnings 300,000.00. Amounts are kobo.
  final full = OpeningBalances(date, {
    'cash': 10000000,
    'bank:b1': 5000000,
    'stock': 3000000,
    'fixed_assets': 20000000,
    'receivables': 2000000,
    'payables': 4000000,
    'loans': 6000000,
    'capital': 25000000,
    'retained': 5000000,
  });

  CarryInput input(OpeningBalances o,
          {int? floatNow = 0,
          int? floatBefore = 0,
          DateTime? salesFrom,
          List<BankReading> recs = const [],
          List<BankMove> moves = const [],
          ({DateTime date, int value})? count,
          int receivablesAtOpening = 0,
          int receivablesNow = 0,
          int fixedAtOpening = 0,
          int fixedNow = 0,
          int payablesAtOpening = 0,
          int payablesNow = 0,
          int loansAtOpening = 0,
          int loansNow = 0,
          int inKind = 0,
          int noCashAdds = 0,
          int prepaid = 0,
          int tax = 0}) =>
      CarryInput(
        opening: o,
        floatNow: floatNow,
        floatBeforeOpening: floatBefore,
        cashSalesFrom: salesFrom ?? date,
        bankNames: const {'b1': 'Providus', 'b2': 'PalmPay'},
        activeBanks: const {'b1'},
        bankMoves: moves,
        reconciliations: recs,
        latestCount: count,
        receivablesAtOpening: receivablesAtOpening,
        receivablesNow: receivablesNow,
        fixedAtOpening: fixedAtOpening,
        fixedNow: fixedNow,
        payablesAtOpening: payablesAtOpening,
        payablesNow: payablesNow,
        loansAtOpening: loansAtOpening,
        loansNow: loansNow,
        inKindSinceOpening: inKind,
        noCashAdditionsSinceOpening: noCashAdds,
        prepaymentsAtOpening: prepaid,
        taxPayableAtOpening: tax,
      );

  int total(Map<String, int> m) => BalanceSheet.total(m);
  final equity = {'Capital': 25000000, 'Retained': 5000000};

  test('confirmed opening balances alone give a balanced sheet', () {
    final c = carryForward(input(full));
    expect(BalanceSheet(c.assets, c.liabilities, equity).difference, 0);
    expect(total(c.assets), full.assets);
  });

  test('every opening asset and liability reaches the sheet', () {
    final c = carryForward(input(full));
    expect(c.assets['Cash'], 10000000);
    expect(c.assets['Bank: Providus'], 5000000);
    expect(c.assets['Stock (opening balance)'], 3000000);
    expect(c.assets['Receivables from before the app'], 2000000);
    expect(c.assets['Fixed assets not in the register'], 20000000);
    expect(c.liabilities['Payables from before the register'], 4000000);
    expect(c.liabilities['Loans not in the register'], 6000000);
  });

  group('cash', () {
    test('cash spent since opening comes off the opening cash', () {
      // The float went from 0 to -64,800.00: cash expenses with no top-ups.
      final c =
          carryForward(input(full, floatBefore: 0, floatNow: -6480000));
      expect(c.assets['Cash'], 10000000 - 6480000);
      expect(c.warnings.where((w) => w.contains('below nil')), isEmpty);
    });

    test('float movements before the opening date are not counted again', () {
      final c =
          carryForward(input(full, floatBefore: 700000, floatNow: 900000));
      expect(c.assets['Cash'], 10000000 + 200000);
    });

    test('an unreadable float falls back to the opening cash and warns', () {
      final c = carryForward(input(full, floatNow: null));
      expect(c.assets['Cash'], 10000000);
      expect(c.warnings.any((w) => w.contains('could not be read')), isTrue);
    });

    test('cash below nil is reported, not hidden', () {
      final c = carryForward(input(full, floatNow: -20000000));
      expect(c.assets['Cash'], -10000000);
      expect(c.warnings.any((w) => w.contains('below nil')), isTrue);
    });

    test('cash sales counted from after the opening date are reported', () {
      final c = carryForward(input(full, salesFrom: DateTime(2026, 11, 20)));
      expect(c.warnings.any((w) => w.contains('2026-11-20')), isTrue);
    });
  });

  group('banks', () {
    test('money in and out since opening moves the bank balance', () {
      final c = carryForward(input(full, moves: [
        BankMove(DateTime(2026, 10, 30), 'b1', 'Transfer', 999900),
        BankMove(DateTime(2026, 11, 3), 'b1', 'Transfer', 300000),
        BankMove(DateTime(2026, 11, 4), 'b1', 'Providus', -25000000),
      ]));
      // The move before the opening date is already in the opening balance.
      expect(c.assets['Bank: Providus'], 5000000 + 300000 - 25000000);
      expect(c.warnings.any((w) => w.contains('Providus is below nil')),
          isTrue);
    });

    test('a reconciliation that agrees gives no warning', () {
      final c = carryForward(input(full, moves: [
        BankMove(DateTime(2026, 11, 3), 'b1', 'Transfer', 300000),
        BankMove(DateTime(2026, 12, 3), 'b1', 'Transfer', 100000),
      ], recs: [
        BankReading('b1', DateTime(2026, 11, 30), 5300000),
      ]));
      expect(c.assets['Bank: Providus'], 5400000);
      expect(c.warnings.where((w) => w.contains('reconciliation')), isEmpty);
    });

    test('a reconciliation that disagrees is reported, not used', () {
      final c = carryForward(input(full,
          recs: [BankReading('b1', DateTime(2026, 11, 30), 5100000)]));
      expect(c.assets['Bank: Providus'], 5000000);
      expect(c.warnings.any((w) => w.contains('1,000.00 apart')), isTrue);
    });

    test('a reconciliation before the opening date is ignored', () {
      final c = carryForward(input(full,
          recs: [BankReading('b1', DateTime(2026, 10, 31), 9900000)]));
      expect(c.warnings.where((w) => w.contains('reconciliation')), isEmpty);
    });

    test('money with no bank chosen shows as its own line and warns', () {
      final c = carryForward(input(full, moves: [
        BankMove(DateTime(2026, 11, 3), '', 'POS', 450000),
        BankMove(DateTime(2026, 11, 4), '', 'POS', 50000),
      ]));
      expect(c.assets['Bank not chosen: POS'], 500000);
      expect(c.warnings.any((w) => w.contains('"POS"')), isTrue);
    });

    test('an inactive account with an opening balance still shows', () {
      final o = OpeningBalances(
          date, {'cash': 100, 'bank:b2': 500, 'capital': 600});
      final c = carryForward(input(o));
      expect(c.assets['Bank: PalmPay'], 500);
    });

    test('the sheet still balances once bank money moves', () {
      // A 2,500.00 advance to a director paid from the bank.
      final c = carryForward(input(full, moves: [
        BankMove(DateTime(2026, 11, 4), 'b1', 'b1', -250000),
      ]));
      final assets = {...c.assets, 'Due from directors': 250000};
      expect(BalanceSheet(assets, c.liabilities, equity).difference, 0);
    });
  });

  group('stock', () {
    test('a later count replaces opening stock', () {
      final c = carryForward(
          input(full, count: (date: DateTime(2026, 11, 30), value: 4500000)));
      expect(c.assets['Stock (count of 2026-11-30)'], 4500000);
      expect(c.assets.containsKey('Stock (opening balance)'), isFalse);
    });

    test('with no count the opening stock stands', () {
      final c = carryForward(input(full));
      expect(c.assets['Stock (opening balance)'], 3000000);
    });

    test('profit uses the opening stock as its starting count', () {
      final raw = ReportInput(stockCounts: [
        ReportStockCount(date: DateTime(2026, 10, 15), valueMinor: 1),
        ReportStockCount(date: DateTime(2026, 11, 30), valueMinor: 4500000),
      ]);
      final counts = withOpeningStock(raw, full).stockCounts;
      expect(counts.length, 2);
      expect(counts.first.date, DateTime(2026, 10, 31));
      expect(counts.first.valueMinor, 3000000);
      expect(counts.last.valueMinor, 4500000);
    });
  });

  group('registers', () {
    test('loans already in the register are not counted twice', () {
      final c = carryForward(
          input(full, loansAtOpening: 6000000, loansNow: 5000000));
      expect(c.liabilities['Loans'], 5000000);
      expect(c.liabilities.containsKey('Loans not in the register'), isFalse);
    });

    test('part in the register: the rest shows as its own line', () {
      final c = carryForward(
          input(full, loansAtOpening: 4000000, loansNow: 4000000));
      expect(c.liabilities['Loans'], 4000000);
      expect(c.liabilities['Loans not in the register'], 2000000);
      expect(
          c.warnings.any((w) => w.startsWith('20,000.00 of opening loans')),
          isTrue);
    });

    test('a register above the opening line warns that the sheet is out', () {
      final c = carryForward(
          input(full, loansAtOpening: 7000000, loansNow: 7000000));
      expect(c.liabilities['Loans'], 7000000);
      expect(c.liabilities.containsKey('Loans not in the register'), isFalse);
      expect(c.warnings.any((w) => w.contains('10,000.00 more')), isTrue);
    });

    test('assets recorded in the register are not counted twice', () {
      final c = carryForward(
          input(full, fixedAtOpening: 20000000, fixedNow: 19000000));
      expect(c.assets['Fixed assets'], 19000000);
      expect(c.assets.containsKey('Fixed assets not in the register'), isFalse);
    });

    test('receivables and payables follow the same rule', () {
      final c = carryForward(input(full,
          receivablesAtOpening: 500000,
          receivablesNow: 300000,
          payablesAtOpening: 4000000,
          payablesNow: 1000000));
      expect(c.assets['Receivables'], 300000);
      expect(c.assets['Receivables from before the app'], 1500000);
      expect(c.liabilities['Suppliers and accruals'], 1000000);
      expect(
          c.liabilities.containsKey('Payables from before the register'),
          isFalse);
    });
  });

  group('assets contributed in kind', () {
    test('an asset missing from the register shows as its own line', () {
      final c = carryForward(input(full, inKind: 300000000));
      expect(c.assets['Assets contributed in kind, not in the register'],
          300000000);
      expect(c.warnings.any((w) => w.contains('3,000,000.00')), isTrue);
    });

    test('once in the register it is not counted again', () {
      final c = carryForward(input(full,
          inKind: 300000000, noCashAdds: 300000000, fixedNow: 300000000));
      expect(c.assets['Fixed assets'], 300000000);
      expect(
          c.assets.containsKey('Assets contributed in kind, not in the register'),
          isFalse);
    });

    test('already-owned assets with no contribution are reported', () {
      final c = carryForward(input(full, noCashAdds: 100000));
      expect(c.warnings.any((w) => w.contains('more than the assets')),
          isTrue);
    });
  });

  test('register balances with no opening line are reported', () {
    final c = carryForward(input(full, prepaid: 50000, tax: 60000));
    expect(c.warnings.any((w) => w.startsWith('Prepayments of 500.00')),
        isTrue);
    expect(c.warnings.any((w) => w.startsWith('Tax payable of 600.00')),
        isTrue);
  });

  test('money is written with commas and two decimals', () {
    expect(carryMoney(0), '0.00');
    expect(carryMoney(5), '0.05');
    expect(carryMoney(123456789), '1,234,567.89');
    expect(carryMoney(-6480000), '-64,800.00');
  });
}
