import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:receipt_generator/features/finance/accounts_repository.dart';
import 'package:receipt_generator/features/finance/business_profile_repository.dart';
import 'package:receipt_generator/features/finance/cama_rules.dart';
import 'package:receipt_generator/features/finance/finance_boxes.dart';
import 'package:receipt_generator/features/finance/funds_repository.dart';
import 'package:receipt_generator/features/finance/models/business_profile.dart';
import 'package:receipt_generator/features/finance/models/fund_entry.dart';
import 'package:receipt_generator/features/finance/models/owner_person.dart';
import 'package:receipt_generator/features/finance/owners_repository.dart';

void main() {
  late Directory dir;
  final profiles = BusinessProfileRepository.instance;
  final owners = OwnersRepository.instance;
  final accounts = AccountsRepository.instance;
  final funds = FundsRepository.instance;
  final clock = DateTime(2026, 12, 6, 10);
  final jul = DateTime(2026, 7, 10);
  final aug = DateTime(2026, 8, 10);
  final originalCategoryExists = FundsRepository.categoryExists;

  late String ada;
  late String bank;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('funds_6d_');
    Hive.init(dir.path);
    FinanceBoxes.registerAdapters();
    await FinanceBoxes.openAll();
    FundsRepository.categoryExists = (_) => true;
    expect(
        await profiles.save(
          type: BusinessType.limited,
          effectiveDate: DateTime(2026, 7, 1),
          yearEndDay: 31,
          yearEndMonth: 12,
          now: clock,
        ),
        isNull);
    final a = await owners.addPerson(
        name: 'Ada',
        roles: [OwnerRole.director, OwnerRole.shareholder],
        now: clock);
    expect(a.ok, isTrue, reason: a.error);
    ada = a.id!;
    final b = await accounts.addBank(name: 'Providus', now: clock);
    expect(b.ok, isTrue, reason: b.error);
    bank = b.id!;
  });

  tearDown(() async {
    FundsRepository.categoryExists = originalCategoryExists;
    OwnersRepository.referenceCheck = (_) => false;
    AccountsRepository.referenceCheck = (_) => false;
    await Hive.close();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  FundDraft draft(String kind, double amount,
          {DateTime? date, String category = '', String treatment = ''}) =>
      FundDraft(
        kind: kind,
        date: date ?? aug,
        amount: amount,
        personId: ada,
        // An expense a person paid moves no business account.
        accountId: kind == FundKind.paidForBusiness ? '' : bank,
        categoryId: category,
        treatment: treatment,
      );

  group('CAMA warning on entry', () {
    test('an advance to a director saves and carries the warning', () async {
      final r = await funds.add(draft(FundKind.directorAdvance, 100),
          now: clock);
      expect(r.ok, isTrue, reason: r.error);
      expect(r.warning, camaAdvanceEntryWarning);
    });

    test('an advance returned carries no CAMA warning', () async {
      await funds.add(draft(FundKind.directorAdvance, 100, date: jul),
          now: clock);
      final r =
          await funds.add(draft(FundKind.advanceReturned, 40), now: clock);
      expect(r.ok, isTrue, reason: r.error);
      expect(r.warning, isNull);
    });
  });

  group('checkBatch with a repayment of expenses a person paid', () {
    Future<void> paid(double amount) async {
      final r = await funds.add(
          draft(FundKind.paidForBusiness, amount,
              date: jul,
              category: 'cat',
              treatment: FundKind.treatmentLoan),
          now: clock);
      expect(r.ok, isTrue, reason: r.error);
    }

    test('two repayments that together are more than is owed are refused',
        () async {
      await paid(100);
      final r = funds.checkBatch([
        draft(FundKind.expenseRepaid, 60),
        draft(FundKind.expenseRepaid, 60),
      ], now: clock);
      expect(r, isNotNull);
      expect(r!.index, 1);
      expect(r.message, contains('does not owe Ada'));
    });

    test('repayments within what is owed are accepted, and nothing is saved',
        () async {
      await paid(100);
      final before = funds.all().length;
      final r = funds.checkBatch([
        draft(FundKind.expenseRepaid, 60),
        draft(FundKind.expenseRepaid, 40),
      ], now: clock);
      expect(r, isNull);
      expect(funds.all().length, before);
    });
  });
}
