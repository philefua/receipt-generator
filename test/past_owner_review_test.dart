import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:receipt_generator/features/finance/accounts_repository.dart';
import 'package:receipt_generator/features/finance/business_profile_repository.dart';
import 'package:receipt_generator/features/finance/expense_repository.dart';
import 'package:receipt_generator/features/finance/finance_boxes.dart';
import 'package:receipt_generator/features/finance/funds_repository.dart';
import 'package:receipt_generator/features/finance/models/business_profile.dart';
import 'package:receipt_generator/features/finance/models/expense.dart';
import 'package:receipt_generator/features/finance/models/fund_account.dart';
import 'package:receipt_generator/features/finance/models/fund_entry.dart';
import 'package:receipt_generator/features/finance/models/owner_person.dart';
import 'package:receipt_generator/features/finance/owners_repository.dart';
import 'package:receipt_generator/features/statement_import/import_ledger.dart';
import 'package:receipt_generator/features/statement_import/past_owner_review.dart';

Expense expense(
  String id, {
  String category = 'seed_op_misc',
  String type = 'operating',
  String? vendor,
  String description = '',
  String paidFrom = 'Cash',
  double amount = 100,
  DateTime? date,
  bool voided = false,
}) =>
    Expense(
      id: id,
      date: date ?? DateTime(2026, 7, 10),
      createdAt: DateTime(2026, 7, 10, 9),
      amount: amount,
      categoryId: category,
      categoryType: type,
      paidFrom: paidFrom,
      description: description,
      vendor: vendor,
      createdByRole: Expense.roleManager,
      voidedAt: voided ? DateTime(2026, 7, 11) : null,
    );

void main() {
  group('candidates', () {
    final all = [
      expense('a', vendor: 'Ada Obi', description: 'transfer'),
      expense('b', vendor: 'Toner Hub'),
      expense('c', category: 'seed_np_drawings', type: 'non_pnl'),
      expense('d', category: 'seed_np_vat', type: 'non_pnl', description: 'VAT'),
      expense('e', category: 'seed_op_rent', type: 'operating', vendor: 'Ada'),
      expense('f', vendor: 'Ada', voided: true),
    ];

    test('only likely ones: a name match or owner drawings', () {
      final r = PastOwnerReview.candidates(expenses: all, names: ['Ada Obi']);
      expect(r.map((c) => c.expense.id).toSet(), {'a', 'c'});
      expect(r.every((c) => c.likely), isTrue);
    });

    test('a name matches whole words only', () {
      final r = PastOwnerReview.candidates(
          expenses: [expense('x', vendor: 'Adaobi Stores')], names: ['Ada']);
      expect(r, isEmpty);
    });

    test('show all lists Miscellaneous and Not in P&L, not other categories',
        () {
      final r = PastOwnerReview.candidates(
          expenses: all, names: ['Ada Obi'], onlyLikely: false);
      expect(r.map((c) => c.expense.id).toSet(), {'a', 'b', 'c', 'd'});
    });

    test('dismissed and voided expenses are left out', () {
      final r = PastOwnerReview.candidates(
          expenses: all, names: ['Ada Obi'], dismissed: {'a'});
      expect(r.map((c) => c.expense.id).toSet(), {'c'});
    });

    test('newest first', () {
      final r = PastOwnerReview.candidates(expenses: [
        expense('old', vendor: 'Ada', date: DateTime(2026, 6, 1)),
        expense('new', vendor: 'Ada', date: DateTime(2026, 8, 1)),
      ], names: ['Ada']);
      expect(r.map((c) => c.expense.id).toList(), ['new', 'old']);
    });
  });

  group('reclassify', () {
    late Directory dir;
    final clock = DateTime(2026, 12, 6, 10);
    final start = DateTime(2026, 7, 1);
    final profiles = BusinessProfileRepository.instance;
    final owners = OwnersRepository.instance;
    final funds = FundsRepository.instance;
    final expenses = ExpenseRepository.instance;
    late String ada;

    setUp(() async {
      dir = Directory.systemTemp.createTempSync('past_owner_review_');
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
      final r = await owners.addPerson(
        name: 'Ada',
        roles: [OwnerRole.director, OwnerRole.shareholder],
        now: clock,
      );
      expect(r.ok, isTrue, reason: r.error);
      ada = r.id!;
      expect(
          await owners.setHolding(ada,
              shares: 1000, nominalMinor: 100, date: start),
          isNull);
    });

    tearDown(() async {
      OwnersRepository.referenceCheck = (_) => false;
      AccountsRepository.referenceCheck = (_) => false;
      await Hive.close();
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });

    Future<Expense> saveExpense({double amount = 200}) async {
      expect(
          await expenses.addExpense(
            date: DateTime(2026, 7, 10),
            categoryId: 'seed_op_misc',
            amount: amount,
            paidFrom: 'Cash',
            vendor: 'Ada',
            role: Expense.roleManager,
            now: clock,
          ),
          isNull);
      return expenses.box!.values.single;
    }

    test('the expense is voided and an entry takes its place', () async {
      final e = await saveExpense();
      final r = await PastOwnerReview.reclassify(
        expense: e,
        kind: FundKind.dividend,
        personId: ada,
        accountId: FundAccount.cashId,
      );
      expect(r.ok, isTrue, reason: r.error);
      expect(e.isVoided, isTrue);
      expect(e.voidReason, contains('Dividend'));
      final entry = funds.byId(r.id!)!;
      expect(entry.kind, FundKind.dividend);
      expect(entry.amountMinor, 20000);
      expect(entry.date, DateTime(2026, 7, 10));
      expect(entry.personId, ada);
      expect(entry.accountId, FundAccount.cashId);
      expect(funds.all().where((f) => !f.isVoided), hasLength(1));
    });

    test('a refused entry leaves the expense alone', () async {
      final e = await saveExpense();
      final r = await PastOwnerReview.reclassify(
        expense: e,
        kind: FundKind.drawings, // not allowed for a limited company
        personId: ada,
        accountId: FundAccount.cashId,
      );
      expect(r.ok, isFalse);
      expect(e.isVoided, isFalse);
      expect(funds.all(), isEmpty);
    });

    test('the statement row now points at the new entry', () async {
      final e = await saveExpense();
      final box = Hive.box<dynamic>(FinanceBoxes.importLedgerBox);
      await box.put('fp:row1', e.id);
      await box.put('ref:row1', '${e.id},lt_other');
      final r = await PastOwnerReview.reclassify(
        expense: e,
        kind: FundKind.dividend,
        personId: ada,
        accountId: FundAccount.cashId,
      );
      expect(r.ok, isTrue, reason: r.error);
      expect(box.get('fp:row1'), r.id);
      expect(box.get('ref:row1'), '${r.id},lt_other');
    });

    test('dismissing is remembered and can be undone', () async {
      final ledger = ImportLedger();
      expect(ledger.dismissedReviews(), isEmpty);
      expect(await ledger.dismissReview('exp_1'), isTrue);
      expect(ledger.dismissedReviews(), {'exp_1'});
      expect(await ledger.clearReviewDismissals(), isTrue);
      expect(ledger.dismissedReviews(), isEmpty);
    });

    test('Cash is guessed from the paid-from text', () async {
      final e = await saveExpense();
      expect(PastOwnerReview.guessAccountId(e), FundAccount.cashId);
    });
  });
}
