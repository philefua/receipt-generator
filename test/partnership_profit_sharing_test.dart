import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_generator/features/finance/balance_sheet.dart';
import 'package:receipt_generator/features/finance/fund_math.dart';
import 'package:receipt_generator/features/finance/models/business_profile.dart';
import 'package:receipt_generator/features/finance/models/fund_entry.dart';
import 'package:receipt_generator/features/finance/profit_sharing.dart';
import 'package:receipt_generator/features/finance/statements.dart';

// Money is kobo: N1,000 is 100,000.
const naira = 100;

FundEntry share(String id, String person, int amount, DateTime date,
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

void main() {
  group('year ends', () {
    test('one a year between two dates, oldest first', () {
      final ends = yearEndsBetween(
          day: 31,
          month: 12,
          from: DateTime(2025, 3, 10),
          to: DateTime(2027, 6, 1));
      expect(ends, [DateTime(2025, 12, 31), DateTime(2026, 12, 31)]);
    });

    test('a year end before the opening date or after today is left out', () {
      final ends = yearEndsBetween(
          day: 30,
          month: 6,
          from: DateTime(2026, 7, 1),
          to: DateTime(2026, 12, 10));
      expect(ends, isEmpty);
    });

    test('the opening day and today themselves count', () {
      final ends = yearEndsBetween(
          day: 31,
          month: 3,
          from: DateTime(2026, 3, 31),
          to: DateTime(2027, 3, 31));
      expect(ends, [DateTime(2026, 3, 31), DateTime(2027, 3, 31)]);
    });

    test('day 31 in a short month is the last day of that month', () {
      final ends = yearEndsBetween(
          day: 31,
          month: 2,
          from: DateTime(2024, 1, 1),
          to: DateTime(2025, 12, 31));
      expect(ends, [DateTime(2024, 2, 29), DateTime(2025, 2, 28)]);
    });

    test('an unset or bad year end gives nothing', () {
      expect(
          yearEndsBetween(
              day: 0,
              month: 0,
              from: DateTime(2026, 1, 1),
              to: DateTime(2026, 12, 31)),
          isEmpty);
    });
  });

  group('profit share rules', () {
    test('shares totalling 100% are fine', () {
      expect(profitShareProblem({'a': 6000, 'b': 4000}), isNull);
      expect(profitShareProblem({'a': 3334, 'b': 3333, 'c': 3333}), isNull);
    });
    test('no shares, or shares not totalling 100%, are refused', () {
      expect(profitShareProblem({}), contains('No partner'));
      expect(profitShareProblem({'a': 6000, 'b': 3000}),
          contains('total 90%'));
      expect(profitShareProblem({'a': 6000, 'b': 4050}),
          contains('total 100.50%'));
    });
  });

  group('splitting a profit', () {
    int sum(List<ProfitShareLine> l) => l.fold(0, (t, x) => t + x.amountMinor);

    test('60/40 of N1,000,000', () {
      final l = planProfitShares(1000000 * naira, {'a': 6000, 'b': 4000});
      expect(l.map((x) => x.amountMinor), [600000 * naira, 400000 * naira]);
    });

    test('the parts always add up to the whole', () {
      final l = planProfitShares(1000, {'a': 3333, 'b': 3333, 'c': 3334});
      expect(sum(l), 1000);
      // 333 + 333 + 333 = 999: the extra kobo goes to the largest share.
      expect(l.map((x) => x.amountMinor), [333, 333, 334]);
    });

    test('the leftover goes to the first of equal largest shares', () {
      final l = planProfitShares(100, {'a': 5000, 'b': 5000});
      expect(l.map((x) => x.amountMinor), [50, 50]);
      final odd = planProfitShares(101, {'a': 5000, 'b': 5000});
      expect(odd.map((x) => x.amountMinor), [51, 50]);
    });

    test('a loss is split the same way and stays negative', () {
      final l = planProfitShares(-1001, {'a': 6000, 'b': 4000});
      expect(sum(l), -1001);
      expect(l.every((x) => x.amountMinor < 0), isTrue);
      expect(l.map((x) => x.amountMinor), [-601, -400]);
    });
  });

  group('the kinds', () {
    test('are valid, move no money and are never typed in', () {
      for (final k in FundKind.profitShareKinds) {
        expect(FundKind.isValid(k), isTrue);
        expect(FundKind.isMoneyIn(k), isFalse);
        expect(FundKind.isMoneyOut(k), isFalse);
        expect(FundKind.needsAccount(k), isFalse);
        expect(FundKind.isProfitShare(k), isTrue);
        for (final t in BusinessType.choices) {
          expect(FundKind.allowedFor(t), isNot(contains(k)));
          expect(FundKind.acceptedFor(t), isNot(contains(k)));
        }
      }
      expect(FundKind.label(FundKind.profitShare), 'Share of profit');
      expect(FundKind.label(FundKind.lossShare), 'Share of loss');
    });

    test('an entry survives a save and a read', () {
      final e = share('s1', 'a', 600000 * naira, DateTime(2026, 12, 31));
      final back = FundEntry.tryParse(e.toJsonString())!;
      expect(back.kind, FundKind.profitShare);
      expect(back.personId, 'a');
      expect(back.amountMinor, 600000 * naira);
      expect(back.accountId, '');
    });
  });

  group("a partner's current account", () {
    final yearEnd = DateTime(2026, 12, 31);
    final from = DateTime(2026, 1, 1);
    final to = DateTime(2027, 1, 15);
    final entries = [
      share('s1', 'a', 600000 * naira, yearEnd),
      share('s2', 'b', 400000 * naira, yearEnd),
    ];

    test('profit shared is added, loss shared is taken off', () {
      expect(partnerProfitShareMinor(entries, 'a', from, to), 600000 * naira);
      final withLoss = [
        ...entries,
        share('s3', 'a', 50000 * naira, DateTime(2027, 12, 31), loss: true),
      ];
      expect(partnerProfitShareMinor(withLoss, 'a', from, DateTime(2028, 1, 1)),
          550000 * naira);
    });

    test('voided shares and shares outside the dates are left out', () {
      final mixed = [
        share('s1', 'a', 600000 * naira, yearEnd, voided: true),
        share('s2', 'a', 100 * naira, DateTime(2025, 12, 31)),
      ];
      expect(partnerProfitShareMinor(mixed, 'a', from, to), 0);
      expect(partnerProfitShareMinor(entries, 'a', from, DateTime(2026, 12, 30)),
          0);
    });

    test('the partner block shows the share and adds it to today', () {
      final block = partnerEquity(entries, 'a', 200000 * naira, from, to);
      expect(block['Share of profit (or loss)'], 600000 * naira);
      expect(block['Today'], 800000 * naira);
    });

    test('a partner with no share reads exactly as before', () {
      final block = partnerEquity(const [], 'a', 200000 * naira, from, to);
      expect(block.containsKey('Share of profit (or loss)'), isFalse);
      expect(block.keys, ['At start', 'Money and assets put in', 'Drawings', 'Today']);
      expect(block['Today'], 200000 * naira);
    });
  });

  test('sharing moves profit into current accounts and still balances', () {
    const profit = 1000000 * naira;
    const sheet = BalanceSheet({
      'Cash': profit,
    }, {}, {
      'Profit since start': profit,
      'Current account: Ada': 600000 * naira,
      'Current account: Bayo': 400000 * naira,
      'Less profit shared with partners': -profit,
    });
    expect(sheet.difference, 0);
    expect(BalanceSheet.total(sheet.equity), profit);
  });
}
