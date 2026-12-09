import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_generator/features/finance/balance_sheet.dart';
import 'package:receipt_generator/features/finance/models/fund_entry.dart';
import 'package:receipt_generator/features/finance/share_dividend_lines.dart';
import 'package:receipt_generator/features/finance/statements.dart';

// Money is kobo: N1,000,000 is 100,000,000.
const naira = 100;

FundEntry entry(String id, String kind, DateTime date, int amount,
        {String person = 'p1',
        String account = 'cash',
        int shares = 0,
        int nominal = 0,
        bool voided = false}) =>
    FundEntry(
      id: id,
      kind: kind,
      date: date,
      createdAt: date,
      amountMinor: amount,
      personId: person,
      accountId: account,
      shareCount: shares,
      nominalMinor: nominal,
      voidedAt: voided ? date : null,
      voidReason: voided ? 'test' : null,
    );

void main() {
  final start = DateTime(2026, 1, 1);
  final today = DateTime(2026, 12, 9);

  // The worked example from the plan: deposit N1,000,000, allot 100,000
  // shares at N1 nominal, declare N200,000, pay N150,000.
  final worked = [
    entry('d', FundKind.depositForShares, DateTime(2026, 3, 1),
        1000000 * naira),
    entry('a', FundKind.allotDeposit, DateTime(2026, 3, 2), 1000000 * naira,
        shares: 100000, nominal: 1 * naira),
    entry('dd', FundKind.dividendDeclared, DateTime(2026, 6, 1),
        200000 * naira),
    entry('dp', FundKind.dividendPaid, DateTime(2026, 6, 5), 150000 * naira),
  ];

  test('worked example: capital, premium and dividend payable', () {
    final l = shareDividendLines(worked, start, today);
    expect(l.depositsHeldMinor, 0);
    expect(l.capitalAddedMinor, 100000 * naira);
    expect(l.premiumAddedMinor, 900000 * naira);
    expect(l.dividendsDeclaredMinor, 200000 * naira);
    expect(l.dividendPayableMinor, 50000 * naira);
  });

  test('worked example balances', () {
    final l = shareDividendLines(worked, start, today);
    // Cash: +deposit -dividend paid. Nothing else moves cash or profit.
    const cash = 1000000 * naira - 150000 * naira;
    final sheet = BalanceSheet({
      'Cash': cash
    }, {
      'Dividend payable': l.dividendPayableMinor,
    }, {
      'Share capital': l.capitalAddedMinor,
      'Share premium': l.premiumAddedMinor,
      'Deposit for shares': l.depositsHeldMinor,
      'Less drawings and dividends': -l.dividendsDeclaredMinor,
    });
    expect(sheet.difference, 0);
  });

  test('a deposit not yet allotted is held, and still balances', () {
    final only = [worked.first];
    final l = shareDividendLines(only, start, today);
    expect(l.depositsHeldMinor, 1000000 * naira);
    expect(l.capitalAddedMinor, 0);
    final sheet = BalanceSheet({'Cash': 1000000 * naira}, {},
        {'Deposit for shares': l.depositsHeldMinor});
    expect(sheet.difference, 0);
  });

  test('money paid for shares with no share count is all capital', () {
    final l = shareDividendLines(
        [entry('s', FundKind.shares, DateTime(2026, 2, 1), 500 * naira)],
        start,
        today);
    expect(l.capitalAddedMinor, 500 * naira);
    expect(l.premiumAddedMinor, 0);
  });

  test('money paid for shares with a share count splits into premium', () {
    final l = shareDividendLines([
      entry('s', FundKind.shares, DateTime(2026, 2, 1), 1000 * naira,
          shares: 100, nominal: 2 * naira)
    ], start, today);
    expect(l.capitalAddedMinor, 200 * naira);
    expect(l.premiumAddedMinor, 800 * naira);
  });

  test('voiding reverses every effect', () {
    final voidedAll = [
      for (final e in worked)
        entry(e.id, e.kind, e.date, e.amountMinor,
            shares: e.shareCount, nominal: e.nominalMinor, voided: true)
    ];
    final l = shareDividendLines(voidedAll, start, today);
    expect(l.isEmpty, isTrue);
    expect(l.capitalAddedMinor, 0);
  });

  test('entries outside the window are left out', () {
    final l = shareDividendLines(worked, DateTime(2026, 4, 1), today);
    expect(l.capitalAddedMinor, 0);
    expect(l.dividendsDeclaredMinor, 200000 * naira);
    final upTo = shareDividendLines(worked, start, DateTime(2026, 3, 1));
    expect(upTo.depositsHeldMinor, 1000000 * naira);
    expect(upTo.capitalAddedMinor, 0);
  });

  test('cash flow: deposit is a financing inflow, dividend paid an outflow',
      () {
    final totals = <String, int>{
      FundKind.depositForShares: 1000000 * naira,
      FundKind.dividendPaid: 150000 * naira,
    };
    final flow = cashFlow(
      operating: 0,
      investing: 0,
      financing: 0,
      fund: (k) => totals[k] ?? 0,
      cashAtOpening: 0,
      cashToday: 850000 * naira,
    );
    expect(flow['Financing activities'], 850000 * naira);
    expect(flow['Net change in cash'], 850000 * naira);
    expect(flow['Not explained by the records'], 0);
  });

  test('cash flow: allotment and declared dividend are not cash', () {
    final totals = <String, int>{
      FundKind.allotDeposit: 1000000 * naira,
      FundKind.dividendDeclared: 200000 * naira,
    };
    final flow = cashFlow(
      operating: 0,
      investing: 0,
      financing: 0,
      fund: (k) => totals[k] ?? 0,
    );
    expect(flow['Net change in cash'], 0);
  });

  test('old entries give the same cash flow as before', () {
    final totals = <String, int>{
      FundKind.shares: 300 * naira,
      FundKind.dividend: 100 * naira,
    };
    final flow = cashFlow(
        operating: 50 * naira,
        investing: 0,
        financing: 0,
        fund: (k) => totals[k] ?? 0);
    expect(flow['Financing activities'], 200 * naira);
    expect(flow['Net change in cash'], 250 * naira);
  });

  group('dividend over retained earnings', () {
    String money(int m) => '${m ~/ 100}';
    test('warns when retained earnings go below nil', () {
      final w = dividendOverRetainedWarning(
          retainedAfterMinor: -50000 * naira,
          dividendsMinor: 200000 * naira,
          money: money);
      expect(w, isNotNull);
      expect(w, contains('50000'));
    });
    test('quiet when retained earnings stay at or above nil', () {
      expect(
          dividendOverRetainedWarning(
              retainedAfterMinor: 0,
              dividendsMinor: 200000 * naira,
              money: money),
          isNull);
    });
    test('quiet when no dividend was taken, even if retained is negative', () {
      expect(
          dividendOverRetainedWarning(
              retainedAfterMinor: -100 * naira,
              dividendsMinor: 0,
              money: money),
          isNull);
    });
  });

  group('people register checks', () {
    String money(int m) => '${m ~/ 100}';
    test('capital agrees with the register: no warning', () {
      expect(
          shareCapitalRegisterWarning(
              booksMinor: 100000 * naira,
              registerMinor: 100000 * naira,
              money: money),
          isNull);
    });
    test('an allotment the register does not show gives a warning', () {
      final w = shareCapitalRegisterWarning(
          booksMinor: 100000 * naira, registerMinor: 0, money: money);
      expect(w, contains('100000'));
      expect(w, contains('people register'));
    });
    test('money for shares from a non-shareholder warns once per person', () {
      final entries = [
        entry('a', FundKind.depositForShares, DateTime(2026, 3, 1), 100),
        entry('b', FundKind.allotDeposit, DateTime(2026, 3, 2), 100,
            shares: 1, nominal: 100),
        entry('c', FundKind.shares, DateTime(2026, 3, 3), 100, person: 'p2'),
        entry('d', FundKind.dividendPaid, DateTime(2026, 3, 4), 50,
            person: 'p3'),
        entry('e', FundKind.shares, DateTime(2026, 3, 5), 100,
            person: 'p4', voided: true),
      ];
      final w = shareholderRegisterWarnings(entries,
          isShareholder: (id) => id == 'p2',
          nameOf: (id) => 'Person $id');
      expect(w, hasLength(1));
      expect(w.single, contains('Person p1'));
    });
  });
}
