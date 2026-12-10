import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:receipt_generator/features/finance/expense_repository.dart';
import 'package:receipt_generator/features/finance/finance_boxes.dart';
import 'package:receipt_generator/features/finance/models/expense.dart';
import 'package:receipt_generator/features/finance/models/expense_category.dart';
import 'package:receipt_generator/features/statement_import/import_ledger.dart';
import 'package:receipt_generator/features/statement_import/bank_profile.dart';
import 'package:receipt_generator/features/statement_import/statement_loader.dart';
import 'package:receipt_generator/features/statement_import/statement_parser.dart';
import 'dart:convert';
import 'dart:typed_data';

// Made-up rows in the PalmPay layout. No real statement data is used here.
const List<List<String>> _rows = [
  [
    'Transaction Date',
    'Transaction Detail',
    'Money In',
    'Money Out',
    'Transaction ID',
  ],
  ['11/29/2026 07:00:00 AM', 'Send to JANE DOE', '', '-5,000.00', 'T1'],
  ['11/29/2026 07:00:10 AM', 'Stamp Duty', '', '-50.00', 'T2'],
  ['11/29/2026 08:00:00 AM', 'Top up Airtime 08030000000', '', '-1,000.00', 'T3'],
  ['11/29/2026 09:00:00 AM', 'Auto deposit to Savings', '', '-500.00', 'T4'],
  ['11/29/2026 10:00:00 AM', 'Deposit from John', '2,000.00', '', 'T5'],
];

const String _account = 'profile:palmpay_xlsx:';

Uint8List _csv(List<List<String>> rows) {
  String cell(String c) => '"${c.replaceAll('"', '""')}"';
  final text = rows.map((r) => r.map(cell).join(',')).join('\n');
  return Uint8List.fromList(utf8.encode(text));
}

List<BankProfile> _profiles() => [
      for (final f in const ['palmpay_xlsx', 'providus_xlsx'])
        BankProfile.fromJsonString(
            File('assets/statement_profiles/$f.json').readAsStringSync()),
    ];

ParseResult _parse() => loadStatement(
      fileName: 'sample.csv',
      bytes: _csv(_rows),
      profiles: _profiles(),
    );


void main() {
  group('ExpenseRepository.addExpensesBatch', () {
    late Directory dir;
    final now = DateTime(2026, 11, 30, 12);

    setUp(() async {
      dir = Directory.systemTemp.createTempSync('i5_repo_');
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

    ExpenseDraft draft({
      String category = 'seed_op_misc',
      double amount = 100,
      DateTime? date,
      String? vendor,
    }) =>
        ExpenseDraft(
          date: date ?? DateTime(2026, 11, 29, 7, 30),
          categoryId: category,
          amount: amount,
          vendor: vendor,
          description: 'Bank import: test',
        );

    test('saves every draft as a manager expense with its category type',
        () async {
      final repo = ExpenseRepository.instance;
      expect(repo.isReady, isTrue);
      final result = await repo.addExpensesBatch(
        [
          draft(amount: 5000.004, vendor: 'JANE DOE'),
          draft(category: 'seed_np_drawings', amount: 250),
        ],
        paidFrom: 'Bank transfer',
        now: now,
      );
      expect(result.ok, isTrue);
      expect(result.ids.length, 2);
      expect(repo.box!.length, 2);

      final first = repo.box!.get(result.ids[0])!;
      expect(first.amount, 5000.0);
      expect(first.date, DateTime(2026, 11, 29));
      expect(first.categoryType, ExpenseCategory.groupOperating);
      expect(first.paidFrom, 'Bank transfer');
      expect(first.vendor, 'JANE DOE');
      expect(first.createdByRole, Expense.roleManager);

      final second = repo.box!.get(result.ids[1])!;
      expect(second.categoryType, ExpenseCategory.groupNotInPnl);
      expect(second.vendor, isNull);
    });

    test('ids are all different even when saved in the same instant',
        () async {
      final repo = ExpenseRepository.instance;
      final result = await repo.addExpensesBatch(
        [draft(), draft(), draft()],
        paidFrom: 'Cash',
        now: now,
      );
      expect(result.ok, isTrue);
      expect(result.ids.toSet().length, 3);
    });

    test('one bad draft means nothing is saved', () async {
      final repo = ExpenseRepository.instance;
      final result = await repo.addExpensesBatch(
        [draft(), draft(category: 'no_such_category', vendor: 'ACME')],
        paidFrom: 'Bank transfer',
        now: now,
      );
      expect(result.ok, isFalse);
      expect(result.error, contains('Nothing was posted'));
      expect(result.error, contains('ACME'));
      expect(repo.box!.length, 0);
    });

    test('future dates, zero amounts, no paid-from and no drafts are refused',
        () async {
      final repo = ExpenseRepository.instance;

      final future = await repo.addExpensesBatch(
        [draft(date: DateTime(2026, 12, 5))],
        paidFrom: 'Cash',
        now: now,
      );
      expect(future.ok, isFalse);

      final zero = await repo.addExpensesBatch(
        [draft(amount: 0)],
        paidFrom: 'Cash',
        now: now,
      );
      expect(zero.ok, isFalse);

      final noPaidFrom = await repo.addExpensesBatch(
        [draft()],
        paidFrom: '   ',
        now: now,
      );
      expect(noPaidFrom.error, 'Choose how it was paid.');

      final empty = await repo.addExpensesBatch(
        const [],
        paidFrom: 'Cash',
        now: now,
      );
      expect(empty.error, 'There is nothing to post.');

      expect(repo.box!.length, 0);
    });

    test('a posted row is found again through the real expense box, and voiding frees it',
        () async {
      final repo = ExpenseRepository.instance;
      final txn = _parse().transactions[0];
      final saved = await repo.addExpensesBatch(
        [draft(amount: 5000)],
        paidFrom: 'Bank transfer',
        now: now,
      );
      expect(saved.ok, isTrue);

      final ledger = ImportLedger();
      expect(ledger.isAvailable, isTrue);
      expect(await ledger.record(_account, [MapEntry(txn, saved.ids.single)]),
          isTrue);
      expect(ledger.postedIndexes(_account, [txn]), equals({0}));

      final error = await repo.voidExpense(
          repo.box!.get(saved.ids.single)!, 'Entered by mistake',
          now: now);
      expect(error, isNull);
      expect(ledger.postedIndexes(_account, [txn]), isEmpty);
    });
  });
}
