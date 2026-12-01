import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:receipt_generator/features/finance/expense_repository.dart';
import 'package:receipt_generator/features/finance/finance_boxes.dart';
import 'package:receipt_generator/features/finance/loan_repository.dart';
import 'package:receipt_generator/features/statement_import/bank_profile.dart';
import 'package:receipt_generator/features/statement_import/import_ledger.dart';
import 'package:receipt_generator/features/statement_import/import_review_controller.dart';
import 'package:receipt_generator/features/statement_import/import_rules_store.dart';
import 'package:receipt_generator/features/statement_import/models/parsed_txn.dart';
import 'package:receipt_generator/features/statement_import/rules/import_rules.dart';
import 'package:receipt_generator/features/statement_import/split_parts.dart';
import 'package:receipt_generator/features/statement_import/statement_parser.dart';

// Made-up rows. No real statement data is used here.
ParseResult _parsed() => ParseResult(
      profile: const BankProfile(
        id: 'made_up',
        schemaVersion: 1,
        detectHeaders: [],
        dateFormat: 'yyyy',
        columns: BankColumns(date: 'd', description: 'e'),
        amountSign: AmountSign.separateColumns,
        hasBalance: false,
      ),
      sheetName: 's',
      headerRow: 1,
      metadata: const StatementMetadata(),
      printed: const PrintedTotals(),
      issues: const [],
      transactions: [
        ParsedTxn(
          index: 0,
          sourceRow: 2,
          bankRef: 'T1',
          date: DateTime(2026, 11, 20),
          description: 'Send to LENDER ONE',
          counterparty: 'LENDER ONE',
          debit: 100000,
          credit: 0,
        ),
        ParsedTxn(
          index: 1,
          sourceRow: 3,
          bankRef: 'T2',
          date: DateTime(2026, 11, 21),
          description: 'Send to REPAIRER',
          counterparty: 'REPAIRER',
          debit: 60000,
          credit: 0,
        ),
      ],
    );

void main() {
  late Directory dir;
  final now = DateTime(2026, 11, 30, 12);

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('i6_loans_');
    Hive.init(dir.path);
    FinanceBoxes.registerAdapters();
    await FinanceBoxes.openAll();
  });

  tearDown(() async {
    await Hive.close();
    try {
      await dir.delete(recursive: true);
    } catch (_) {}
  });

  Future<String> addLoan({double principal = 500000}) async {
    final repo = LoanRepository.instance;
    final err = await repo.addLoan(
      lenderName: 'Lender One',
      lenderType: 'bank',
      dateReceived: DateTime(2026, 1, 1),
      principal: principal,
      receivedInto: 'Bank',
      now: now,
    );
    expect(err, isNull);
    return repo.loanBox!.keys.first as String;
  }

  group('LoanRepository.addRepaymentsBatch', () {
    test('saves principal and interest on one record per draft', () async {
      final id = await addLoan();
      final repo = LoanRepository.instance;
      final res = await repo.addRepaymentsBatch([
        RepaymentDraft(
          loanId: id,
          date: DateTime(2026, 11, 20),
          principalAmount: 90000,
          interestAmount: 10000,
          note: 'Bank import: test',
        ),
      ], paymentMethod: 'Bank transfer', now: now);
      expect(res.ok, isTrue);
      expect(res.ids.length, 1);
      final snap = repo.snapshots().first;
      expect(snap.outstandingMinor, 41000000);
      expect(snap.interestPaidMinor, 1000000);
    });

    test('principal is checked across the batch and nothing is saved',
        () async {
      final id = await addLoan();
      final repo = LoanRepository.instance;
      final res = await repo.addRepaymentsBatch([
        RepaymentDraft(
            loanId: id,
            date: DateTime(2026, 11, 20),
            principalAmount: 300000),
        RepaymentDraft(
            loanId: id,
            date: DateTime(2026, 11, 21),
            principalAmount: 250000),
      ], paymentMethod: 'Bank transfer', now: now);
      expect(res.ok, isFalse);
      expect(repo.transactionBox!.length, 0);
    });

    test('a date before the loan or in the future is refused', () async {
      final id = await addLoan();
      final repo = LoanRepository.instance;
      for (final date in [DateTime(2025, 12, 31), DateTime(2026, 12, 25)]) {
        final res = await repo.addRepaymentsBatch([
          RepaymentDraft(loanId: id, date: date, principalAmount: 10),
        ], paymentMethod: 'Bank transfer', now: now);
        expect(res.ok, isFalse);
      }
      expect(repo.transactionBox!.length, 0);
    });
  });

  test('ExpenseRepository.discardBatch removes what a batch just saved',
      () async {
    final repo = ExpenseRepository.instance;
    final saved = await repo.addExpensesBatch([
      ExpenseDraft(
          date: DateTime(2026, 11, 20),
          categoryId: 'seed_op_misc',
          amount: 100),
    ], paidFrom: 'Bank transfer', now: now);
    expect(saved.ok, isTrue);
    expect(await repo.discardBatch(saved.ids), isTrue);
    expect(repo.box!.length, 0);
  });

  group('posting a split statement', () {
    test('loan repayment and expense split, then reopen and undo', () async {
      final loanId = await addLoan();
      final rulesBox = await Hive.openBox<dynamic>('i6_rules');
      final ledgerBox = await Hive.openBox<dynamic>('i6_ledger');
      final ctl = ImportReviewController(
        store: ImportRulesStore(box: rulesBox),
        usableCategoryIds: () => {'seed_op_repairs', 'seed_op_misc'},
        ledger: ImportLedger(box: ledgerBox),
      );
      final p = _parsed();
      Future<void> open() => ctl.open(
            fileName: 'f.csv',
            parsed: p,
            accountKey: 'acct:1',
            role: AccountRole.business,
            saveRole: false,
          );

      await open();
      expect(ctl.loanChoices.single.id, loanId);
      ctl.setSplit(
        ctl.review.rows[0],
        RowSplit(
          parts: const [SplitPart.principal(9000000), SplitPart.interest(1000000)],
          loanId: loanId,
        ),
      );
      ctl.setSplit(
        ctl.review.rows[1],
        const RowSplit(parts: [
          SplitPart.expense('seed_op_repairs', 4500000),
          SplitPart.expense('seed_op_misc', 1500000),
        ]),
      );
      expect(ctl.canPost, isTrue);

      final result = await ctl.post(paidFrom: 'Bank transfer');
      expect(result.error, isNull);
      expect(result.expenseCount, 2);
      expect(result.repaymentCount, 1);

      // The loan went down by the principal and carries the interest.
      final snap = LoanRepository.instance.snapshots().first;
      expect(snap.outstandingMinor, 41000000);
      expect(snap.interestPaidMinor, 1000000);

      // No expense for the loan row; two expenses for the repairer.
      final expenses = ExpenseRepository.instance.box!.values.toList();
      expect(expenses.length, 2);
      expect(expenses.fold<double>(0, (s, e) => s + e.amount), 60000);
      expect({for (final e in expenses) e.date}, {DateTime(2026, 11, 21)});

      // Reopening shows both rows as already posted.
      await open();
      expect(ctl.review.rows.every((r) => r.alreadyPosted), isTrue);

      // Undoing the import voids everything and frees the rows.
      final undo = await ctl.undoBatch(ctl.batches.first.id);
      expect(undo.ok, isTrue);
      expect(undo.count, 2);
      expect(undo.repaymentCount, 1);
      expect(
          LoanRepository.instance.snapshots().first.outstandingMinor, 50000000);
      await open();
      expect(ctl.review.rows.any((r) => r.alreadyPosted), isFalse);
    });

    test('a loan problem stops the whole posting', () async {
      await addLoan(principal: 50000);
      final rulesBox = await Hive.openBox<dynamic>('i6_rules2');
      final ledgerBox = await Hive.openBox<dynamic>('i6_ledger2');
      final ctl = ImportReviewController(
        store: ImportRulesStore(box: rulesBox),
        usableCategoryIds: () => {'seed_op_repairs', 'seed_op_misc'},
        ledger: ImportLedger(box: ledgerBox),
      );
      await ctl.open(
        fileName: 'f.csv',
        parsed: _parsed(),
        accountKey: 'acct:1',
        role: AccountRole.business,
        saveRole: false,
      );
      // 90,000 of principal on a loan that only has 50,000 left.
      ctl.setSplit(
        ctl.review.rows[0],
        RowSplit(
          parts: const [SplitPart.principal(9000000), SplitPart.interest(1000000)],
          loanId: LoanRepository.instance.loanBox!.keys.first as String,
        ),
      );
      expect(ctl.canPost, isFalse);
      expect(ExpenseRepository.instance.box!.length, 0);
      expect(LoanRepository.instance.transactionBox!.length, 0);
    });
  });
}
