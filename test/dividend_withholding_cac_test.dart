import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_generator/features/finance/balance_sheet.dart';
import 'package:receipt_generator/features/finance/dividend_withholding.dart';
import 'package:receipt_generator/features/finance/fund_math.dart';
import 'package:receipt_generator/features/finance/funds_repository.dart';
import 'package:receipt_generator/features/finance/models/cac_filing.dart';
import 'package:receipt_generator/features/finance/models/fund_entry.dart';
import 'package:receipt_generator/features/finance/share_dividend_lines.dart';
import 'package:receipt_generator/features/finance/statements.dart';
import 'package:receipt_generator/features/finance/tax_payables.dart';

// Money is kobo: N1,000 is 100,000.
const naira = 100;

FundEntry entry(String id, String kind, DateTime date, int amount,
        {int withheld = 0, String person = 'p1', bool voided = false}) =>
    FundEntry(
      id: id,
      kind: kind,
      date: date,
      createdAt: date,
      amountMinor: amount,
      personId: person,
      accountId: 'cash',
      withheldMinor: withheld,
      taxEntryId: withheld > 0 ? '${FundEntry.taxIdPrefix}$id' : '',
      voidedAt: voided ? date : null,
      voidReason: voided ? 'test' : null,
    );

void main() {
  final declaredOn = DateTime(2026, 6, 1);
  final paidOn = DateTime(2026, 6, 5);
  final start = DateTime(2026, 1, 1);
  final today = DateTime(2026, 12, 9);

  // N200,000 declared. Paid: N135,000 cash and N15,000 tax withheld, which
  // settles N150,000 of the dividend.
  final entries = [
    entry('dd', FundKind.dividendDeclared, declaredOn, 200000 * naira),
    entry('dp', FundKind.dividendPaid, paidOn, 135000 * naira,
        withheld: 15000 * naira),
  ];

  group('dividend paid with tax withheld', () {
    test('gross is cash paid plus tax withheld', () {
      expect(entries.last.grossMinor, 150000 * naira);
      expect(entries.first.grossMinor, 200000 * naira);
    });

    test('payable is reduced by the gross amount', () {
      expect(totalDividendPayableMinor(entries), 50000 * naira);
      expect(dividendPayableMinor(entries, 'p1'), 50000 * naira);
      expect(summarisePerson(entries, 'p1').dividendPayableMinor,
          50000 * naira);
    });

    test('the cash paid is the entry amount, so cash paths are unchanged', () {
      expect(FundKind.isMoneyOut(FundKind.dividendPaid), isTrue);
      expect(accountMovementMinor(entries, 'cash'), -135000 * naira);
    });

    test('a payment cannot settle more than is declared, counting the tax',
        () {
      // N135,000 cash + N15,000 tax would be fine; with N70,000 tax it is not.
      final over = [
        entries.first,
        entry('dp2', FundKind.dividendPaid, paidOn, 135000 * naira,
            withheld: 70000 * naira),
      ];
      expect(firstNegativeDividendPayableDate(over, 'p1'), paidOn);
      expect(firstNegativeDividendPayableDate(entries, 'p1'), isNull);
    });

    test('tax withheld is totalled, voided payments left out', () {
      expect(totalWithheldMinor(entries), 15000 * naira);
      final voided = [
        entries.first,
        entry('dp', FundKind.dividendPaid, paidOn, 135000 * naira,
            withheld: 15000 * naira, voided: true),
      ];
      expect(totalWithheldMinor(voided), 0);
      expect(totalDividendPayableMinor(voided), 200000 * naira);
    });

    test('the balance sheet still balances', () {
      final l = shareDividendLines(entries, start, today);
      expect(l.dividendPayableMinor, 50000 * naira);
      // Cash is down by the cash paid. The tax withheld is owed as WHT.
      final sheet = BalanceSheet({
        'Cash': -135000 * naira
      }, {
        'Dividend payable': l.dividendPayableMinor,
        'WHT payable': totalWithheldMinor(entries),
      }, {
        'Less drawings and dividends': -l.dividendsDeclaredMinor,
      });
      expect(sheet.difference, 0);
    });

    test('cash flow takes the cash paid, not the gross', () {
      final totals = <String, int>{FundKind.dividendPaid: 135000 * naira};
      final flow = cashFlow(
          operating: 0,
          investing: 0,
          financing: 0,
          fund: (k) => totals[k] ?? 0);
      expect(flow['Financing activities'], -135000 * naira);
    });

    test('an entry without withholding is exactly as before', () {
      final plain = entry('x', FundKind.dividendPaid, paidOn, 100 * naira);
      expect(plain.withheldMinor, 0);
      expect(plain.grossMinor, 100 * naira);
      expect(plain.toJsonString(), isNot(contains('withheldMinor')));
      expect(plain.toJsonString(), isNot(contains('taxEntryId')));
    });
  });

  group('saved form', () {
    test('withholding survives a save, a read and a void', () {
      final back = FundEntry.tryParse(entries.last.toJsonString())!;
      expect(back.withheldMinor, 15000 * naira);
      expect(back.taxEntryId, 'fundwht_dp');
      expect(back.amountMinor, 135000 * naira);
      final voided =
          FundEntry.tryParse(back.voided(today, 'wrong person').toJsonString())!;
      expect(voided.isVoided, isTrue);
      expect(voided.withheldMinor, 15000 * naira);
      expect(voided.taxEntryId, 'fundwht_dp');
    });

    test('an older record with no withholding reads as before', () {
      const old = '{"id":"fnd_1","kind":"dividend_paid","date":"2026-06-05",'
          '"createdAt":"2026-06-05T00:00:00.000","amountMinor":100000}';
      final e = FundEntry.tryParse(old)!;
      expect(e.withheldMinor, 0);
      expect(e.taxEntryId, '');
      expect(e.grossMinor, 100000);
    });
  });

  group('the WHT charge in Tax payables', () {
    test('has the entry link as its id and the tax withheld as its amount',
        () {
      final charge = withholdingChargeFor(entries.last, 'Ada');
      expect(charge.id, 'fundwht_dp');
      expect(charge.tax, 'WHT');
      expect(charge.remittance, isFalse);
      expect(charge.amount, 15000 * naira);
      expect(charge.date, paidOn);
      expect(charge.note, contains('Ada'));
      expect(isDividendWithholding(charge), isTrue);
    });

    test('is owed until remitted, and voiding it clears it', () {
      final charge = withholdingChargeFor(entries.last, 'Ada');
      final remit = TaxEntry(
          id: 'r1',
          tax: 'WHT',
          remittance: true,
          date: DateTime(2026, 7, 1),
          amount: 5000 * naira);
      expect(TaxEntry.payable([charge], 'WHT', today), 15000 * naira);
      expect(TaxEntry.payable([charge, remit], 'WHT', today), 10000 * naira);
      final voided = charge.voided('Dividend payment voided: test');
      expect(TaxEntry.payable([voided], 'WHT', today), 0);
    });

    test('an ordinary WHT charge is not a dividend withholding', () {
      final other = TaxEntry(
          id: 'tax_1',
          tax: 'WHT',
          remittance: false,
          date: paidOn,
          amount: 100);
      expect(isDividendWithholding(other), isFalse);
    });
  });

  group('draft checks', () {
    FundDraft draft({double withheld = 0, String kind = FundKind.dividendPaid}) =>
        FundDraft(
          kind: kind,
          date: DateTime(2026, 6, 5),
          amount: 150000,
          personId: 'p1',
          accountId: 'cash',
          withheld: withheld,
        );
    final now = DateTime(2026, 12, 9);

    test('no withholding is fine', () {
      expect(FundsRepository.problemWith(draft(), now), isNull);
    });
    test('withholding below the dividend is fine', () {
      expect(FundsRepository.problemWith(draft(withheld: 15000), now), isNull);
    });
    test('negative tax is refused', () {
      expect(FundsRepository.problemWith(draft(withheld: -1), now),
          contains('negative'));
    });
    test('tax equal to or above the dividend is refused', () {
      expect(FundsRepository.problemWith(draft(withheld: 150000), now),
          contains('less than'));
      expect(FundsRepository.problemWith(draft(withheld: 200000), now),
          contains('less than'));
    });
    test('tax on any other kind is refused', () {
      expect(
          FundsRepository.problemWith(
              draft(withheld: 100, kind: FundKind.dividendDeclared), now),
          contains('only on a dividend payment'));
      expect(
          FundsRepository.problemWith(
              draft(withheld: 100, kind: FundKind.dividend), now),
          contains('only on a dividend payment'));
    });
  });

  group('CAC filing record', () {
    final recorded = DateTime(2026, 12, 9, 10, 30);

    test('is read back with the allotment and the date', () {
      final text = CacFiling.encode(
          allotmentId: 'fnd_77',
          filedOn: DateTime(2026, 12, 1, 15, 0),
          recordedAt: recorded);
      final f = CacFiling.tryParse(text)!;
      expect(f.allotmentId, 'fnd_77');
      expect(f.filedOn, DateTime(2026, 12, 1));
      expect(CacFiling.keyFor('fnd_77'), 'cac_fnd_77');
    });

    test('is never mistaken for a fund entry', () {
      final text = CacFiling.encode(
          allotmentId: 'fnd_77', filedOn: DateTime(2026, 12, 1), recordedAt: recorded);
      expect(FundEntry.tryParse(text), isNull);
    });

    test('a fund entry or damaged text is never a filing', () {
      expect(CacFiling.tryParse(entries.first.toJsonString()), isNull);
      expect(CacFiling.tryParse('not json'), isNull);
      expect(CacFiling.tryParse(null), isNull);
      expect(CacFiling.tryParse('{"record":"cac_filing"}'), isNull);
    });
  });
}
