import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_generator/features/finance/models/petty_cash_topup.dart';
import 'package:receipt_generator/features/finance/petty_cash_math.dart';

FloatEntry e(DateTime d, int minor, {bool voided = false}) =>
    FloatEntry(date: d, amountMinor: minor, voided: voided);

void main() {
  group('which expenses draw on the float', () {
    test('only the option called Cash, ignoring case and spaces', () {
      expect(drawsOnPettyCash('Cash'), isTrue);
      expect(drawsOnPettyCash('  cash '), isTrue);
      expect(drawsOnPettyCash('CASH'), isTrue);
      expect(drawsOnPettyCash('Bank transfer'), isFalse);
      expect(drawsOnPettyCash('POS'), isFalse);
      expect(drawsOnPettyCash('Cash sales'), isFalse);
      expect(drawsOnPettyCash(''), isFalse);
    });
  });

  group('float balance', () {
    test('top-ups minus cash expenses', () {
      final b = floatBalanceMinor(
        topUps: [e(DateTime(2026, 11, 1), 50000), e(DateTime(2026, 11, 5), 20000)],
        cashExpenses: [e(DateTime(2026, 11, 2), 12500)],
      );
      expect(b, 57500);
    });

    test('voided top-ups and voided expenses are left out', () {
      final b = floatBalanceMinor(
        topUps: [
          e(DateTime(2026, 11, 1), 50000),
          e(DateTime(2026, 11, 2), 99999, voided: true),
        ],
        cashExpenses: [
          e(DateTime(2026, 11, 3), 10000),
          e(DateTime(2026, 11, 4), 77777, voided: true),
        ],
      );
      expect(b, 40000);
    });

    test('it can go negative', () {
      final b = floatBalanceMinor(
        topUps: [e(DateTime(2026, 11, 1), 10000)],
        cashExpenses: [e(DateTime(2026, 11, 2), 15000)],
      );
      expect(b, -5000);
    });

    test('asOf counts the whole last day and nothing after it', () {
      final topUps = [
        e(DateTime(2026, 11, 10, 23, 59), 30000),
        e(DateTime(2026, 11, 11), 40000),
      ];
      final spend = [
        e(DateTime(2026, 11, 10), 5000),
        e(DateTime(2026, 11, 12), 9000),
      ];
      expect(
        floatBalanceMinor(
            topUps: topUps, cashExpenses: spend, asOf: DateTime(2026, 11, 10)),
        25000,
      );
      expect(
        floatBalanceMinor(topUps: topUps, cashExpenses: spend),
        56000,
      );
    });

    test('petty cash starts with the first top-up that is not voided', () {
      expect(pettyCashStarted(const []), isFalse);
      expect(
          pettyCashStarted([e(DateTime(2026, 11, 1), 100, voided: true)]),
          isFalse);
      expect(pettyCashStarted([e(DateTime(2026, 11, 1), 100)]), isTrue);
    });
  });

  group('top-up record', () {
    final t = PettyCashTopUp(
      id: 'pc_1',
      date: DateTime(2026, 11, 20),
      createdAt: DateTime(2026, 11, 20, 9, 30),
      amountMinor: 1234567,
      source: PettyCashSource.bankWithdrawal,
      note: 'ATM',
      fromImport: true,
    );

    test('keeps every field through its JSON text', () {
      final back = PettyCashTopUp.tryParse(t.toJsonString())!;
      expect(back.id, 'pc_1');
      expect(back.date, DateTime(2026, 11, 20));
      expect(back.amountMinor, 1234567);
      expect(back.amount, 12345.67);
      expect(back.source, PettyCashSource.bankWithdrawal);
      expect(back.note, 'ATM');
      expect(back.fromImport, isTrue);
      expect(back.isVoided, isFalse);
    });

    test('voiding keeps the record and adds the reason', () {
      final v = t.voided(DateTime(2026, 11, 21), 'Entered twice');
      final back = PettyCashTopUp.tryParse(v.toJsonString())!;
      expect(back.isVoided, isTrue);
      expect(back.voidReason, 'Entered twice');
      expect(back.amountMinor, t.amountMinor);
    });

    test('damaged text is skipped, not thrown', () {
      expect(PettyCashTopUp.tryParse(null), isNull);
      expect(PettyCashTopUp.tryParse('not json'), isNull);
      expect(PettyCashTopUp.tryParse('[]'), isNull);
      expect(PettyCashTopUp.tryParse('{"id":"x"}'), isNull);
      expect(
          PettyCashTopUp.tryParse(
              '{"id":"x","date":"2026-11-01","createdAt":"2026-11-01T10:00:00","amountMinor":0,"source":"other"}'),
          isNull);
    });
  });
}
