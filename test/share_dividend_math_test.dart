import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_generator/features/finance/fund_math.dart';
import 'package:receipt_generator/features/finance/models/business_profile.dart';
import 'package:receipt_generator/features/finance/models/fund_account.dart';
import 'package:receipt_generator/features/finance/models/fund_entry.dart';

void main() {
  var n = 0;
  FundEntry mk(
    String kind,
    int minor,
    DateTime date, {
    String person = 'p1',
    String account = FundAccount.cashId,
    int shareCount = 0,
    int nominal = 0,
    bool voided = false,
  }) {
    n++;
    final e = FundEntry(
      id: 'fnd_$n',
      kind: kind,
      date: date,
      createdAt: DateTime(2026, 1, 1, 0, 0, n),
      amountMinor: minor,
      personId: person,
      accountId: FundKind.needsAccount(kind) ? account : '',
      shareCount: shareCount,
      nominalMinor: nominal,
    );
    return voided ? e.voided(DateTime(2026, 12, 1), 'test') : e;
  }

  final jul = DateTime(2026, 7, 1);
  final aug = DateTime(2026, 8, 1);
  final sep = DateTime(2026, 9, 1);

  group('deposits for shares and allotments', () {
    test('deposit balance is deposits minus allotments, per person', () {
      final list = [
        mk(FundKind.depositForShares, 500000, jul),
        mk(FundKind.allotDeposit, 200000, aug, shareCount: 1000, nominal: 100),
        mk(FundKind.depositForShares, 9000, jul, person: 'p2'),
      ];
      expect(depositBalanceMinor(list, 'p1'), 300000);
      expect(depositBalanceMinor(list, 'p2'), 9000);
      expect(depositBalanceMinor(list, 'p1', asOf: jul), 500000);
      expect(totalDepositsHeldMinor(list), 309000);
      expect(totalAllottedMinor(list), 200000);
    });

    test('an allotment before the deposit, or too large, is negative', () {
      expect(
          firstNegativeDepositDate([
            mk(FundKind.allotDeposit, 100, jul, shareCount: 1, nominal: 100),
            mk(FundKind.depositForShares, 5000, aug),
          ], 'p1'),
          jul);
      expect(
          firstNegativeDepositDate([
            mk(FundKind.depositForShares, 5000, jul),
            mk(FundKind.allotDeposit, 5001, aug, shareCount: 1, nominal: 100),
          ], 'p1'),
          aug);
      expect(
          firstNegativeDepositDate([
            mk(FundKind.depositForShares, 5000, jul),
            mk(FundKind.allotDeposit, 5000, aug, shareCount: 1, nominal: 100),
          ], 'p1'),
          isNull);
    });

    test('on one day the deposit is applied before the allotment', () {
      final list = [
        mk(FundKind.allotDeposit, 1000, jul, shareCount: 1, nominal: 100),
        mk(FundKind.depositForShares, 1000, jul),
      ];
      expect(firstNegativeDepositDate(list, 'p1'), isNull);
    });

    test('one person\'s deposit never covers another person\'s allotment', () {
      final list = [
        mk(FundKind.depositForShares, 100000, jul, person: 'p2'),
        mk(FundKind.allotDeposit, 1000, aug,
            person: 'p1', shareCount: 1, nominal: 100),
      ];
      expect(firstNegativeDepositDate(list, 'p1'), aug);
      expect(firstNegativeDepositDate(list, 'p2'), isNull);
    });

    test('voided entries do not count', () {
      final list = [
        mk(FundKind.depositForShares, 5000, jul),
        mk(FundKind.allotDeposit, 9000, aug,
            shareCount: 1, nominal: 100, voided: true),
      ];
      expect(depositBalanceMinor(list, 'p1'), 5000);
      expect(firstNegativeDepositDate(list, 'p1'), isNull);
    });
  });

  group('share capital and premium', () {
    test('shares x nominal value is capital and the rest is premium', () {
      final e = mk(FundKind.allotDeposit, 500000, aug,
          shareCount: 3000, nominal: 100);
      expect(shareCapitalPartMinor(e), 300000);
      expect(sharePremiumPartMinor(e), 200000);
    });

    test('allotting at exactly the nominal value has no premium', () {
      final e = mk(FundKind.allotDeposit, 100000, aug,
          shareCount: 1000, nominal: 100);
      expect(shareCapitalPartMinor(e), 100000);
      expect(sharePremiumPartMinor(e), 0);
    });

    test('money for shares with no share count is all capital', () {
      final e = mk(FundKind.shares, 250000, jul);
      expect(shareCapitalPartMinor(e), 250000);
      expect(sharePremiumPartMinor(e), 0);
    });

    test('money for shares that names its shares splits the same way', () {
      final e = mk(FundKind.shares, 250000, jul, shareCount: 1000, nominal: 100);
      expect(shareCapitalPartMinor(e), 100000);
      expect(sharePremiumPartMinor(e), 150000);
    });

    test('capital can never come out above the amount, even for bad data', () {
      final e = mk(FundKind.allotDeposit, 5000, aug,
          shareCount: 1000, nominal: 100);
      expect(shareCapitalPartMinor(e), 5000);
      expect(sharePremiumPartMinor(e), 0);
    });

    test('totals add money for shares and allotments, not deposits', () {
      final list = [
        mk(FundKind.shares, 100000, jul),
        mk(FundKind.shares, 300000, jul, shareCount: 1000, nominal: 100),
        mk(FundKind.depositForShares, 500000, jul),
        mk(FundKind.allotDeposit, 500000, aug, shareCount: 3000, nominal: 100),
        mk(FundKind.allotDeposit, 7000, sep,
            shareCount: 10, nominal: 100, voided: true),
      ];
      expect(shareCapitalAddedMinor(list), 100000 + 100000 + 300000);
      expect(sharePremiumAddedMinor(list), 0 + 200000 + 200000);
      expect(shareCapitalAddedMinor(list, asOf: jul), 200000);
    });
  });

  group('declared dividends', () {
    test('payable is declared minus paid, per person', () {
      final list = [
        mk(FundKind.dividendDeclared, 80000, jul),
        mk(FundKind.dividendPaid, 30000, aug),
        mk(FundKind.dividendDeclared, 5000, jul, person: 'p2'),
      ];
      expect(dividendPayableMinor(list, 'p1'), 50000);
      expect(dividendPayableMinor(list, 'p2'), 5000);
      expect(dividendPayableMinor(list, 'p1', asOf: jul), 80000);
      expect(totalDividendPayableMinor(list), 55000);
    });

    test('a payment before the declaration, or too large, is negative', () {
      expect(
          firstNegativeDividendPayableDate([
            mk(FundKind.dividendPaid, 100, jul),
            mk(FundKind.dividendDeclared, 5000, aug),
          ], 'p1'),
          jul);
      expect(
          firstNegativeDividendPayableDate([
            mk(FundKind.dividendDeclared, 5000, jul),
            mk(FundKind.dividendPaid, 5001, aug),
          ], 'p1'),
          aug);
      expect(
          firstNegativeDividendPayableDate([
            mk(FundKind.dividendDeclared, 5000, jul),
            mk(FundKind.dividendPaid, 5000, aug),
          ], 'p1'),
          isNull);
    });

    test('the old one-step dividend never offsets a declared dividend', () {
      final list = [
        mk(FundKind.dividendDeclared, 5000, jul),
        mk(FundKind.dividend, 5000, aug),
      ];
      expect(dividendPayableMinor(list, 'p1'), 5000);
      expect(
          firstNegativeDividendPayableDate([
            mk(FundKind.dividend, 100, jul),
            mk(FundKind.dividendDeclared, 5000, aug),
          ], 'p1'),
          isNull);
    });
  });

  group('person summary', () {
    test('carries deposits, allotments and declared dividends', () {
      final list = [
        mk(FundKind.depositForShares, 500000, jul),
        mk(FundKind.allotDeposit, 300000, aug, shareCount: 2000, nominal: 100),
        mk(FundKind.dividendDeclared, 40000, sep),
        mk(FundKind.dividendPaid, 15000, sep),
        mk(FundKind.shares, 1000, jul, person: 'p2'),
      ];
      final s = summarisePerson(list, 'p1');
      expect(s.depositsMinor, 500000);
      expect(s.allottedMinor, 300000);
      expect(s.depositBalanceMinor, 200000);
      expect(s.allottedCapitalMinor, 200000);
      expect(s.allottedPremiumMinor, 100000);
      expect(s.dividendsDeclaredMinor, 40000);
      expect(s.dividendsPaidMinor, 15000);
      expect(s.dividendPayableMinor, 25000);
      expect(s.dividendsMinor, 0);
      expect(s.sharesPaidMinor, 0);
      expect(s.isEmpty, isFalse);
    });

    test('a person with only a declared dividend is not empty', () {
      final s = summarisePerson([mk(FundKind.dividendDeclared, 1, jul)], 'p1');
      expect(s.isEmpty, isFalse);
    });
  });

  group('kinds', () {
    test('every new kind has a label, help and the right money direction', () {
      for (final k in FundKind.shareDividendKinds) {
        expect(FundKind.isValid(k), isTrue);
        expect(FundKind.label(k), isNot(k));
        expect(FundKind.help(k), isNotEmpty);
        expect(FundKind.isMoneyIn(k) && FundKind.isMoneyOut(k), isFalse);
        expect(FundKind.needsPerson(k), isTrue);
      }
      expect(FundKind.isMoneyIn(FundKind.depositForShares), isTrue);
      expect(FundKind.isMoneyOut(FundKind.dividendPaid), isTrue);
      expect(FundKind.isMoneyIn(FundKind.allotDeposit), isFalse);
      expect(FundKind.isMoneyOut(FundKind.allotDeposit), isFalse);
      expect(FundKind.isMoneyIn(FundKind.dividendDeclared), isFalse);
      expect(FundKind.isMoneyOut(FundKind.dividendDeclared), isFalse);
    });

    test('only an allotment and a declared dividend have no account', () {
      expect(FundKind.needsAccount(FundKind.depositForShares), isTrue);
      expect(FundKind.needsAccount(FundKind.dividendPaid), isTrue);
      expect(FundKind.needsAccount(FundKind.allotDeposit), isFalse);
      expect(FundKind.needsAccount(FundKind.dividendDeclared), isFalse);
    });

    test('share counts apply to money for shares and allotments only', () {
      expect(FundKind.usesShareCount(FundKind.shares), isTrue);
      expect(FundKind.usesShareCount(FundKind.allotDeposit), isTrue);
      expect(FundKind.usesShareCount(FundKind.depositForShares), isFalse);
      expect(FundKind.usesShareCount(FundKind.dividend), isFalse);
    });

    test('the four kinds are limited-company only, and the old lists stay', () {
      for (final t in [BusinessType.sole, BusinessType.partnership]) {
        for (final k in FundKind.shareDividendKinds) {
          expect(FundKind.acceptedFor(t).contains(k), isFalse);
        }
        expect(FundKind.acceptedFor(t), FundKind.allowedFor(t));
      }
      final ltd = FundKind.acceptedFor(BusinessType.limited);
      expect(ltd.toSet().length, ltd.length);
      for (final k in FundKind.shareDividendKinds) {
        expect(ltd.contains(k), isTrue);
      }
      for (final k in FundKind.allowedFor(BusinessType.limited)) {
        expect(ltd.contains(k), isTrue);
      }
      for (final k in FundKind.shareDividendKinds) {
        expect(FundKind.allowedFor(BusinessType.limited).contains(k), isFalse);
      }
      expect(FundKind.acceptedFor(BusinessType.unset), isEmpty);
    });
  });

  group('account movement and petty cash', () {
    test('a deposit and a paid dividend move money; an allotment does not', () {
      final list = [
        mk(FundKind.depositForShares, 500000, jul),
        mk(FundKind.allotDeposit, 500000, aug, shareCount: 5000, nominal: 100),
        mk(FundKind.dividendDeclared, 40000, aug),
        mk(FundKind.dividendPaid, 15000, sep),
      ];
      expect(accountMovementMinor(list, FundAccount.cashId), 485000);
      expect(accountMovementMinor(list, FundAccount.cashId, asOf: aug), 500000);
    });

    test('cash deposits and paid dividends move the petty cash float', () {
      expect(movesPettyCashFloat(mk(FundKind.depositForShares, 1, jul)), isTrue);
      expect(movesPettyCashFloat(mk(FundKind.dividendPaid, 1, jul)), isTrue);
      expect(
          movesPettyCashFloat(
              mk(FundKind.depositForShares, 1, jul, account: 'acct_1')),
          isFalse);
      expect(
          movesPettyCashFloat(
              mk(FundKind.allotDeposit, 1, jul, shareCount: 1, nominal: 1)),
          isFalse);
      expect(movesPettyCashFloat(mk(FundKind.dividendDeclared, 1, jul)), isFalse);
    });
  });

  group('storage text', () {
    test('an allotment keeps its share count and nominal value', () {
      final e = mk(FundKind.allotDeposit, 500000, aug,
          shareCount: 3000, nominal: 100);
      final back = FundEntry.tryParse(e.toJsonString())!;
      expect(back.kind, FundKind.allotDeposit);
      expect(back.shareCount, 3000);
      expect(back.nominalMinor, 100);
      expect(back.accountId, '');
    });

    test('voiding keeps the share count and nominal value', () {
      final e = mk(FundKind.allotDeposit, 500000, aug,
          shareCount: 3000, nominal: 100, voided: true);
      final back = FundEntry.tryParse(e.toJsonString())!;
      expect(back.isVoided, isTrue);
      expect(back.shareCount, 3000);
      expect(back.nominalMinor, 100);
    });

    test('an old entry with no share count reads back with zero', () {
      final old = mk(FundKind.shares, 1000, jul);
      final text = old.toJsonString();
      expect(text.contains('shareCount'), isFalse);
      expect(text.contains('nominalMinor'), isFalse);
      final back = FundEntry.tryParse(text)!;
      expect(back.shareCount, 0);
      expect(back.nominalMinor, 0);
    });

    test('a damaged share count is read as zero, not thrown', () {
      final back = FundEntry.tryParse(
          '{"id":"x","kind":"shares","date":"2026-07-01","createdAt":"2026-07-01T00:00:00","amountMinor":5,"shareCount":"many","nominalMinor":-3}')!;
      expect(back.shareCount, 0);
      expect(back.nominalMinor, 0);
    });

    test('the new kinds survive a round trip', () {
      for (final k in FundKind.shareDividendKinds) {
        final e = mk(k, 777, jul,
            shareCount: k == FundKind.allotDeposit ? 1 : 0,
            nominal: k == FundKind.allotDeposit ? 100 : 0);
        expect(FundEntry.tryParse(e.toJsonString())!.kind, k);
      }
    });
  });
}
