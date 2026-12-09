import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:receipt_generator/features/finance/accounts_repository.dart';
import 'package:receipt_generator/features/finance/business_profile_repository.dart';
import 'package:receipt_generator/features/finance/finance_boxes.dart';
import 'package:receipt_generator/features/finance/fund_math.dart';
import 'package:receipt_generator/features/finance/funds_repository.dart';
import 'package:receipt_generator/features/finance/models/business_profile.dart';
import 'package:receipt_generator/features/finance/models/fund_entry.dart';
import 'package:receipt_generator/features/finance/models/owner_person.dart';
import 'package:receipt_generator/features/finance/owners_repository.dart';

/// Phase 6b-2: "Declare to all shareholders", one declared dividend split by
/// shares held on the date and saved as one entry per shareholder.
void main() {
  group('splitByShares', () {
    test('splits exactly by shares held', () {
      final parts = splitByShares(20000000, {'a': 700000, 'b': 300000});
      expect(parts, {'a': 14000000, 'b': 6000000});
    });

    test('leftover kobo go to the largest remainders and the total is kept',
        () {
      final parts = splitByShares(100, {'a': 1, 'b': 1, 'c': 1});
      expect(parts, {'a': 34, 'b': 33, 'c': 33});
      expect(parts.values.reduce((x, y) => x + y), 100);

      final uneven = splitByShares(1000, {'a': 1, 'b': 2, 'c': 4});
      // Exact parts 142.86, 285.71, 571.43.
      expect(uneven, {'a': 143, 'b': 286, 'c': 571});
      expect(uneven.values.reduce((x, y) => x + y), 1000);
    });

    test('people with no shares are left out; nothing to split gives empty',
        () {
      expect(splitByShares(500, {'a': 0, 'b': 5}), {'b': 500});
      expect(splitByShares(500, {'a': 0}), isEmpty);
      expect(splitByShares(0, {'a': 5}), isEmpty);
      expect(splitByShares(-10, {'a': 5}), isEmpty);
    });

    test('large figures do not overflow', () {
      final parts =
          splitByShares(1000000000000, {'a': 999999999999, 'b': 1});
      expect(parts.values.reduce((x, y) => x + y), 1000000000000);
      expect(parts['b'], 1);
    });
  });

  group('declareToAllShareholders', () {
    late Directory dir;
    final profiles = BusinessProfileRepository.instance;
    final owners = OwnersRepository.instance;
    final funds = FundsRepository.instance;
    final clock = DateTime(2026, 12, 6, 10);
    final start = DateTime(2026, 7, 1);
    final jul = DateTime(2026, 7, 10);

    Future<void> setType(String type) async {
      final err = await profiles.save(
        type: type,
        effectiveDate: start,
        yearEndDay: 31,
        yearEndMonth: 12,
        now: clock,
      );
      expect(err, isNull);
    }

    Future<String> addShareholder(String name, int shares) async {
      final r = await owners.addPerson(
        name: name,
        roles: [OwnerRole.director, OwnerRole.shareholder],
        now: clock,
      );
      expect(r.ok, isTrue, reason: r.error);
      final err = await owners.setHolding(r.id!,
          shares: shares, nominalMinor: 100, date: start);
      expect(err, isNull);
      return r.id!;
    }

    setUp(() async {
      dir = Directory.systemTemp.createTempSync('dividend_declare_all_test_');
      Hive.init(dir.path);
      FinanceBoxes.registerAdapters();
      await FinanceBoxes.openAll();
    });

    tearDown(() async {
      OwnersRepository.referenceCheck = (_) => false;
      AccountsRepository.referenceCheck = (_) => false;
      await Hive.close();
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });

    test('saves one declared dividend per shareholder, split by shares',
        () async {
      await setType(BusinessType.limited);
      final ada = await addShareholder('Ada', 700000);
      final bola = await addShareholder('Bola', 300000);
      // A director with no shares gets nothing.
      final r0 = await owners.addPerson(
          name: 'Chidi', roles: [OwnerRole.director], now: clock);
      expect(r0.ok, isTrue);

      final r = await funds.declareToAllShareholders(
          date: jul, amount: 200000, note: 'Interim', now: clock);
      expect(r.ok, isTrue, reason: r.error);
      expect(r.ids.length, 2);
      expect(r.partsMinor, {ada: 14000000, bola: 6000000});

      final saved = funds.all();
      expect(saved.length, 2);
      for (final e in saved) {
        expect(e.kind, FundKind.dividendDeclared);
        expect(e.accountId, isEmpty);
        expect(e.note, 'Interim');
        expect(e.date, jul);
      }
      expect(dividendPayableMinor(saved, ada), 14000000);
      expect(dividendPayableMinor(saved, bola), 6000000);
      expect(totalDividendPayableMinor(saved), 20000000);
    });

    test('the parts preview matches what is saved', () async {
      await setType(BusinessType.limited);
      final ada = await addShareholder('Ada', 1);
      final bola = await addShareholder('Bola', 2);
      final preview = funds.dividendPartsByShares(jul, 10);
      final r = await funds.declareToAllShareholders(
          date: jul, amount: 10, now: clock);
      expect(r.ok, isTrue, reason: r.error);
      expect(r.partsMinor, preview);
      expect(preview[ada]! + preview[bola]!, 1000);
    });

    test('refused with nothing saved when no one holds shares', () async {
      await setType(BusinessType.limited);
      final r = await funds.declareToAllShareholders(
          date: jul, amount: 1000, now: clock);
      expect(r.ok, isFalse);
      expect(r.error, contains('No one holds shares'));
      expect(funds.all(), isEmpty);
    });

    test('refused with nothing saved for a future date', () async {
      await setType(BusinessType.limited);
      await addShareholder('Ada', 700000);
      await addShareholder('Bola', 300000);
      final r = await funds.declareToAllShareholders(
          date: DateTime(2026, 12, 20), amount: 1000, now: clock);
      expect(r.ok, isFalse);
      expect(funds.all(), isEmpty);
    });

    test('refused for an amount of zero or too small to split', () async {
      await setType(BusinessType.limited);
      await addShareholder('Ada', 1);
      await addShareholder('Bola', 1);
      expect((await funds.declareToAllShareholders(
                  date: jul, amount: 0, now: clock))
              .ok,
          isFalse);
      final tiny = await funds.declareToAllShareholders(
          date: jul, amount: 0.01, now: clock);
      expect(tiny.ok, isFalse);
      expect(tiny.error, contains('too small'));
      expect(funds.all(), isEmpty);
    });

    test('refused for a sole proprietor', () async {
      await setType(BusinessType.sole);
      final r = await funds.declareToAllShareholders(
          date: jul, amount: 1000, now: clock);
      expect(r.ok, isFalse);
      expect(funds.all(), isEmpty);
    });

    test('each declared part can be paid and voided on its own', () async {
      await setType(BusinessType.limited);
      final ada = await addShareholder('Ada', 700000);
      await addShareholder('Bola', 300000);
      final r = await funds.declareToAllShareholders(
          date: jul, amount: 1000, now: clock);
      expect(r.ok, isTrue, reason: r.error);
      final adaEntry = funds.all().firstWhere((e) => e.personId == ada);
      expect(await funds.voidEntry(adaEntry.id, 'Wrong total', now: clock),
          isNull);
      expect(dividendPayableMinor(funds.all(), ada), 0);
      expect(totalDividendPayableMinor(funds.all()), 30000);
    });
  });
}
