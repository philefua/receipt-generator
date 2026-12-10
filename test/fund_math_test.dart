import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_generator/features/finance/fund_math.dart';
import 'package:receipt_generator/features/finance/models/business_profile.dart';
import 'package:receipt_generator/features/finance/models/fund_entry.dart';

void main() {
  var n = 0;
  FundEntry mk(
    String kind,
    int minor,
    DateTime date, {
    String person = 'p1',
    String account = 'cash',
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
      accountId: kind == FundKind.nonCashAsset ? '' : account,
    );
    return voided ? e.voided(DateTime(2026, 12, 1), 'test') : e;
  }

  final jul = DateTime(2026, 7, 1);
  final aug = DateTime(2026, 8, 1);
  final sep = DateTime(2026, 9, 1);

  group('loan balance', () {
    test('loans minus repayments, per person', () {
      final list = [
        mk(FundKind.directorLoan, 100000, jul),
        mk(FundKind.loanRepayment, 30000, aug),
        mk(FundKind.directorLoan, 5000, jul, person: 'p2'),
      ];
      expect(loanBalanceMinor(list, 'p1'), 70000);
      expect(loanBalanceMinor(list, 'p2'), 5000);
      expect(totalLoanOwedMinor(list), 75000);
    });

    test('as of a day counts that day and nothing later', () {
      final list = [
        mk(FundKind.directorLoan, 100000, jul),
        mk(FundKind.loanRepayment, 30000, aug),
      ];
      expect(loanBalanceMinor(list, 'p1', asOf: jul), 100000);
      expect(loanBalanceMinor(list, 'p1', asOf: aug), 70000);
      expect(loanBalanceMinor(list, 'p1', asOf: DateTime(2026, 6, 30)), 0);
    });

    test('voided entries do not count', () {
      final list = [
        mk(FundKind.directorLoan, 100000, jul),
        mk(FundKind.loanRepayment, 30000, aug, voided: true),
      ];
      expect(loanBalanceMinor(list, 'p1'), 100000);
      expect(totalLoanOwedMinor(list), 100000);
    });
  });

  group('first negative loan date', () {
    test('null when repayments never exceed loans', () {
      final list = [
        mk(FundKind.directorLoan, 100000, jul),
        mk(FundKind.loanRepayment, 100000, aug),
      ];
      expect(firstNegativeLoanDate(list, 'p1'), isNull);
    });

    test('a repayment before the loan is dated is negative on its date', () {
      final list = [
        mk(FundKind.loanRepayment, 1000, jul),
        mk(FundKind.directorLoan, 100000, aug),
      ];
      expect(firstNegativeLoanDate(list, 'p1'), jul);
    });

    test('on one day the loan is applied before the repayment', () {
      final list = [
        mk(FundKind.loanRepayment, 1000, jul),
        mk(FundKind.directorLoan, 1000, jul),
      ];
      expect(firstNegativeLoanDate(list, 'p1'), isNull);
    });

    test('one person\'s loan never covers another person\'s repayment', () {
      final list = [
        mk(FundKind.directorLoan, 100000, jul, person: 'p2'),
        mk(FundKind.loanRepayment, 1000, aug, person: 'p1'),
      ];
      expect(firstNegativeLoanDate(list, 'p1'), aug);
      expect(firstNegativeLoanDate(list, 'p2'), isNull);
    });

    test('voided repayment is ignored', () {
      final list = [
        mk(FundKind.directorLoan, 1000, jul),
        mk(FundKind.loanRepayment, 5000, aug, voided: true),
      ];
      expect(firstNegativeLoanDate(list, 'p1'), isNull);
    });
  });

  group('advances to directors', () {
    test('balance is advances minus advances returned', () {
      final list = [
        mk(FundKind.directorAdvance, 50000, jul),
        mk(FundKind.advanceReturned, 20000, aug),
        mk(FundKind.directorAdvance, 7000, jul, person: 'p2'),
      ];
      expect(advanceBalanceMinor(list, 'p1'), 30000);
      expect(advanceBalanceMinor(list, 'p2'), 7000);
      expect(advanceBalanceMinor(list, 'p1', asOf: jul), 50000);
      expect(totalAdvanceOutstandingMinor(list), 37000);
    });

    test('a return before the advance, or too large, is negative', () {
      expect(
          firstNegativeAdvanceDate([
            mk(FundKind.advanceReturned, 100, jul),
            mk(FundKind.directorAdvance, 5000, aug),
          ], 'p1'),
          jul);
      expect(
          firstNegativeAdvanceDate([
            mk(FundKind.directorAdvance, 5000, jul),
            mk(FundKind.advanceReturned, 5001, aug),
          ], 'p1'),
          aug);
      expect(
          firstNegativeAdvanceDate([
            mk(FundKind.directorAdvance, 5000, jul),
            mk(FundKind.advanceReturned, 5000, aug),
          ], 'p1'),
          isNull);
    });

    test('loans and advances never offset each other', () {
      final list = [
        mk(FundKind.directorLoan, 100000, jul),
        mk(FundKind.advanceReturned, 100, aug),
      ];
      expect(firstNegativeAdvanceDate(list, 'p1'), aug);
      expect(firstNegativeLoanDate(list, 'p1'), isNull);
    });

    test('a voided return is ignored', () {
      final list = [
        mk(FundKind.directorAdvance, 5000, jul),
        mk(FundKind.advanceReturned, 9000, aug, voided: true),
      ];
      expect(advanceBalanceMinor(list, 'p1'), 5000);
      expect(firstNegativeAdvanceDate(list, 'p1'), isNull);
    });
  });

  group('account movement', () {
    test('money in minus money out; non-cash assets never count', () {
      final list = [
        mk(FundKind.directorLoan, 100000, jul),
        mk(FundKind.shares, 50000, jul),
        mk(FundKind.loanRepayment, 20000, aug),
        mk(FundKind.dividend, 10000, aug),
        mk(FundKind.capital, 5000, aug),
        mk(FundKind.drawings, 2000, aug),
        mk(FundKind.nonCashAsset, 900000, aug),
        mk(FundKind.directorLoan, 7000, jul, account: 'acct_1'),
      ];
      expect(accountMovementMinor(list, 'cash'), 123000);
      expect(accountMovementMinor(list, 'acct_1'), 7000);
      expect(accountMovementMinor(list, 'cash', asOf: jul), 150000);
    });
  });

  group('person summary', () {
    test('adds up each kind for one person', () {
      final list = [
        mk(FundKind.directorLoan, 100000, jul),
        mk(FundKind.loanRepayment, 40000, aug),
        mk(FundKind.shares, 25000, jul),
        mk(FundKind.ownerGrant, 3000, jul),
        mk(FundKind.dividend, 2000, sep),
        mk(FundKind.directorAdvance, 1500, sep),
        mk(FundKind.advanceReturned, 500, sep),
        mk(FundKind.capital, 60000, jul),
        mk(FundKind.drawings, 4000, aug),
        mk(FundKind.nonCashAsset, 800000, aug),
        mk(FundKind.directorLoan, 9999, jul, person: 'p2'),
      ];
      final s = summarisePerson(list, 'p1');
      expect(s.loansMinor, 100000);
      expect(s.repaidMinor, 40000);
      expect(s.loanBalanceMinor, 60000);
      expect(s.sharesPaidMinor, 25000);
      expect(s.ownerGrantsMinor, 3000);
      expect(s.dividendsMinor, 2000);
      expect(s.advancesMinor, 1500);
      expect(s.advancesReturnedMinor, 500);
      expect(s.advanceBalanceMinor, 1000);
      expect(s.capitalMinor, 60000);
      expect(s.drawingsMinor, 4000);
      expect(s.nonCashMinor, 800000);
      expect(s.isEmpty, isFalse);
      expect(summarisePerson(list, 'nobody').isEmpty, isTrue);
    });

    test('as of a day leaves later entries out', () {
      final list = [
        mk(FundKind.dividend, 2000, sep),
        mk(FundKind.shares, 25000, jul),
      ];
      final s = summarisePerson(list, 'p1', asOf: aug);
      expect(s.dividendsMinor, 0);
      expect(s.sharesPaidMinor, 25000);
    });
  });

  group('shares over capital warning', () {
    test('only warns when more was paid than the capital', () {
      expect(sharesOverCapitalWarning(paidMinor: 100, capitalMinor: 100), isNull);
      expect(sharesOverCapitalWarning(paidMinor: 99, capitalMinor: 100), isNull);
      expect(sharesOverCapitalWarning(paidMinor: 101, capitalMinor: 100), isNotNull);
    });
  });

  group('kinds', () {
    test('every kind has a label, help and exactly one money direction or none', () {
      for (final k in FundKind.all) {
        expect(FundKind.label(k), isNot(k));
        expect(FundKind.help(k), isNotEmpty);
        expect(FundKind.isMoneyIn(k) && FundKind.isMoneyOut(k), isFalse);
      }
      expect(FundKind.isMoneyIn(FundKind.nonCashAsset), isFalse);
      expect(FundKind.isMoneyOut(FundKind.nonCashAsset), isFalse);
      expect(FundKind.needsAccount(FundKind.nonCashAsset), isFalse);
    });

    test('each business type offers only valid kinds, with no repeats', () {
      for (final t in [
        BusinessType.limited,
        BusinessType.sole,
        BusinessType.partnership,
      ]) {
        final kinds = FundKind.allowedFor(t);
        expect(kinds, isNotEmpty);
        expect(kinds.toSet().length, kinds.length);
        for (final k in kinds) {
          expect(FundKind.isValid(k), isTrue);
          expect(FundKind.label(k, t), isNotEmpty);
        }
      }
      expect(FundKind.allowedFor(BusinessType.unset), isEmpty);
    });

    test('shares, dividends and director advances are limited-company only', () {
      for (final t in [BusinessType.sole, BusinessType.partnership]) {
        final kinds = FundKind.allowedFor(t);
        expect(kinds, isNot(contains(FundKind.shares)));
        expect(kinds, isNot(contains(FundKind.dividend)));
        expect(kinds, isNot(contains(FundKind.directorAdvance)));
        expect(kinds, isNot(contains(FundKind.advanceReturned)));
        expect(kinds, containsAll([FundKind.capital, FundKind.drawings]));
      }
      final ltd = FundKind.allowedFor(BusinessType.limited);
      expect(ltd, isNot(contains(FundKind.capital)));
      expect(ltd, isNot(contains(FundKind.drawings)));
    });

    test('the loan label follows the business type', () {
      expect(FundKind.label(FundKind.directorLoan, BusinessType.sole),
          'Loan from the owner');
      expect(FundKind.label(FundKind.directorLoan, BusinessType.partnership),
          'Loan from a partner');
      expect(FundKind.label(FundKind.directorLoan, BusinessType.limited),
          'Loan from a director or shareholder');
    });
  });

  group('storage text', () {
    test('an entry survives a round trip', () {
      final e = mk(FundKind.nonCashAsset, 123456, jul);
      final back = FundEntry.tryParse(e.toJsonString())!;
      expect(back.kind, FundKind.nonCashAsset);
      expect(back.amountMinor, 123456);
      expect(back.date, jul);
      expect(back.accountId, '');
      expect(back.isVoided, isFalse);
    });

    test('a voided entry keeps its reason', () {
      final e = mk(FundKind.shares, 500, jul, voided: true);
      final back = FundEntry.tryParse(e.toJsonString())!;
      expect(back.isVoided, isTrue);
      expect(back.voidReason, 'test');
    });

    test('damaged records are skipped, not thrown', () {
      expect(FundEntry.tryParse(null), isNull);
      expect(FundEntry.tryParse('not json'), isNull);
      expect(FundEntry.tryParse('{"id":"x"}'), isNull);
      expect(
          FundEntry.tryParse(
              '{"id":"x","kind":"nope","date":"2026-07-01","createdAt":"2026-07-01T00:00:00","amountMinor":5}'),
          isNull);
      expect(
          FundEntry.tryParse(
              '{"id":"x","kind":"shares","date":"2026-07-01","createdAt":"2026-07-01T00:00:00","amountMinor":0}'),
          isNull);
    });
  });
}
