import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:receipt_generator/features/finance/accounts_repository.dart';
import 'package:receipt_generator/features/finance/business_profile_repository.dart';
import 'package:receipt_generator/features/finance/finance_boxes.dart';
import 'package:receipt_generator/features/finance/funds_repository.dart';
import 'package:receipt_generator/features/finance/loan_repository.dart';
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
  final loans = LoanRepository.instance;
  final clock = DateTime(2026, 12, 6, 10);
  final start = DateTime(2026, 7, 1);
  final jul = DateTime(2026, 7, 10);
  final aug = DateTime(2026, 8, 10);

  late String ada;
  late String bank;

  FundDraft repay(double amount, {String loanId = ''}) => FundDraft(
        kind: FundKind.loanRepayment,
        date: aug,
        amount: amount,
        personId: ada,
        accountId: bank,
        loanId: loanId,
      );

  Future<void> loan(double amount) async {
    final r = await funds.add(
      FundDraft(
        kind: FundKind.directorLoan,
        date: jul,
        amount: amount,
        personId: ada,
        accountId: bank,
      ),
      now: clock,
    );
    expect(r.ok, isTrue, reason: r.error);
  }

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('funds_check_batch_');
    Hive.init(dir.path);
    FinanceBoxes.registerAdapters();
    await FinanceBoxes.openAll();
    expect(
        await profiles.save(
          type: BusinessType.limited,
          effectiveDate: start,
          yearEndDay: 31,
          yearEndMonth: 12,
          now: clock,
        ),
        isNull);
    final a = await owners.addPerson(
        name: 'Ada', roles: [OwnerRole.director], now: clock);
    expect(a.ok, isTrue, reason: a.error);
    ada = a.id!;
    final b = await accounts.addBank(name: 'Providus', now: clock);
    expect(b.ok, isTrue, reason: b.error);
    bank = b.id!;
  });

  tearDown(() async {
    OwnersRepository.referenceCheck = (_) => false;
    AccountsRepository.referenceCheck = (_) => false;
    await Hive.close();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  group('FundsRepository.checkBatch', () {
    test('accepts drafts that can be saved, and saves nothing', () async {
      await loan(500);
      final before = funds.all().length;
      final r = funds.checkBatch([
        FundDraft(
          kind: FundKind.directorAdvance,
          date: aug,
          amount: 100,
          personId: ada,
          accountId: bank,
        ),
        repay(200),
      ], now: clock);
      expect(r, isNull);
      expect(funds.all().length, before);
      expect(loans.snapshots().single.outstandingMinor, 50000);
    });

    test('two repayments that together are more than is owed are refused',
        () async {
      await loan(500);
      final r = funds.checkBatch([repay(300), repay(300)], now: clock);
      expect(r, isNotNull);
      expect(r!.index, 1);
      expect(r.message, contains('more than is still owed'));
    });

    test('a repayment must say which loan when there are several', () async {
      await loan(500);
      await loan(300);
      final r = funds.checkBatch([repay(100)], now: clock);
      expect(r!.index, 0);
      expect(r.message, contains('Choose which loan'));

      final id = loans.snapshots().first.loan.id;
      expect(funds.checkBatch([repay(100, loanId: id)], now: clock), isNull);
    });

    test('a draft that fails on its own is named by its position', () async {
      final r = funds.checkBatch([
        FundDraft(
          kind: FundKind.directorAdvance,
          date: aug,
          amount: 100,
          personId: ada,
          accountId: bank,
        ),
        FundDraft(
          kind: FundKind.directorAdvance,
          date: aug,
          amount: 100,
          personId: ada,
          accountId: 'acct_nope',
        ),
      ], now: clock);
      expect(r!.index, 1);
      expect(r.message, contains('account'));
    });

    test('a dividend goes only to a shareholder', () async {
      final r = funds.checkBatch([
        FundDraft(
          kind: FundKind.dividend,
          date: aug,
          amount: 100,
          personId: ada,
          accountId: bank,
        ),
      ], now: clock);
      expect(r!.index, 0);
      expect(r.message, contains('not a shareholder'));
    });
  });

  group('FundsRepository.discardEntries', () {
    test('removes the entry and the loan repayment it made, as if never saved',
        () async {
      await loan(500);
      final saved = await funds.add(
        FundDraft(
          kind: FundKind.loanRepayment,
          date: aug,
          amount: 200,
          personId: ada,
          accountId: bank,
        ),
        now: clock,
      );
      expect(saved.ok, isTrue, reason: saved.error);
      expect(loans.snapshots().single.outstandingMinor, 30000);

      expect(await funds.discardEntries([saved.id!]), isTrue);
      expect(funds.byId(saved.id!), isNull);
      expect(loans.snapshots().single.outstandingMinor, 50000);
    });
  });
}
