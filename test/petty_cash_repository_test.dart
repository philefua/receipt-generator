import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:receipt_generator/features/finance/backup_service.dart';
import 'package:receipt_generator/features/finance/expense_repository.dart';
import 'package:receipt_generator/features/finance/finance_boxes.dart';
import 'package:receipt_generator/features/finance/finance_repository.dart';
import 'package:receipt_generator/features/finance/models/expense.dart';
import 'package:receipt_generator/features/finance/petty_cash_math.dart';
import 'package:receipt_generator/features/finance/petty_cash_repository.dart';

void main() {
  late Directory dir;
  final repo = PettyCashRepository.instance;
  final expenses = ExpenseRepository.instance;
  final clock = DateTime(2026, 11, 22, 10);

  Future<String?> topUp({
    double amount = 1000,
    String source = PettyCashSource.cashSales,
    DateTime? date,
    String note = '',
  }) =>
      repo.addTopUp(
        date: date ?? DateTime(2026, 11, 22),
        amount: amount,
        source: source,
        note: note,
        now: clock,
      );

  Future<String?> spend({
    double amount = 100,
    String paidFrom = 'Cash',
    String role = Expense.roleManager,
    DateTime? date,
  }) =>
      expenses.addExpense(
        date: date ?? DateTime(2026, 11, 22),
        categoryId: 'seed_op_rent',
        amount: amount,
        paidFrom: paidFrom,
        role: role,
        now: clock,
      );

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('petty_cash_test_');
    Hive.init(dir.path);
    FinanceBoxes.registerAdapters();
    await FinanceBoxes.openAll();
  });

  tearDown(() async {
    await Hive.close();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  test('the box is opened and goes into every backup', () {
    expect(FinanceBoxes.allBoxNames, contains(FinanceBoxes.pettyCashBox));
    expect(BackupService.allBoxNames, contains(FinanceBoxes.pettyCashBox));
    expect(BackupService.labelFor(FinanceBoxes.pettyCashBox),
        isNot(FinanceBoxes.pettyCashBox));
    expect(FinanceBoxes.failures, isEmpty);
    expect(repo.isReady, isTrue);
  });

  test('a saved top-up keeps every field after close and reopen', () async {
    expect(
        await topUp(
            amount: 2500.456,
            source: PettyCashSource.bankWithdrawal,
            date: DateTime(2026, 11, 20, 15, 45),
            note: '  ATM  '),
        isNull);

    await Hive.close();
    FinanceBoxes.registerAdapters();
    await FinanceBoxes.openAll();

    final t = repo.all().single;
    expect(t.id, startsWith(PettyCashRepository.idPrefix));
    expect(t.date, DateTime(2026, 11, 20)); // date only
    expect(t.amountMinor, 250046); // rounded to 2 places
    expect(t.source, PettyCashSource.bankWithdrawal);
    expect(t.note, 'ATM');
    expect(t.isVoided, isFalse);
  });

  test('the rules are enforced', () async {
    expect(await topUp(amount: 0), isNotNull);
    expect(await topUp(amount: -5), isNotNull);
    expect(await topUp(amount: 0.001), isNotNull);
    expect(await topUp(amount: double.nan), isNotNull);
    expect(await topUp(source: 'gift'), isNotNull);
    expect(await topUp(date: DateTime(2026, 11, 23)), isNotNull); // future
    expect(await topUp(note: List.filled(201, 'a').join()), isNotNull);
    expect(repo.box!.isEmpty, isTrue);
  });

  test('a batch is all or none', () async {
    final r = await repo.addTopUpsBatch([
      TopUpDraft(
          date: DateTime(2026, 11, 20),
          amount: 100,
          source: PettyCashSource.bankWithdrawal),
      TopUpDraft(
          date: DateTime(2026, 11, 21),
          amount: 0,
          source: PettyCashSource.bankWithdrawal),
    ], now: clock);
    expect(r.ok, isFalse);
    expect(r.error, startsWith('Nothing was posted.'));
    expect(repo.box!.isEmpty, isTrue);

    final ok = await repo.addTopUpsBatch([
      TopUpDraft(
          date: DateTime(2026, 11, 20),
          amount: 100,
          source: PettyCashSource.bankWithdrawal,
          fromImport: true),
      TopUpDraft(
          date: DateTime(2026, 11, 20),
          amount: 200,
          source: PettyCashSource.bankWithdrawal,
          fromImport: true),
    ], now: clock);
    expect(ok.ok, isTrue);
    expect(ok.ids.toSet().length, 2); // same instant, still two ids
    expect(repo.all().every((t) => t.fromImport), isTrue);
  });

  test('voiding needs a reason, keeps the record and is final', () async {
    await topUp(amount: 500);
    final id = repo.all().single.id;

    expect(await repo.voidTopUp(id, '   '), 'Enter a reason for voiding.');
    expect(await repo.voidTopUp('pc_missing', 'x'), isNotNull);
    expect(await repo.voidTopUp(id, 'Counted twice', now: clock), isNull);
    expect(await repo.voidTopUp(id, 'Again'), isNotNull);

    final t = repo.all().single; // still there
    expect(t.isVoided, isTrue);
    expect(t.voidReason, 'Counted twice');
    expect(repo.isLive(id), isFalse);
  });

  test('the float is top-ups minus every Cash expense, whoever logged it',
      () async {
    expect(repo.hasStarted, isFalse);
    await topUp(amount: 1000);
    await topUp(amount: 500, source: PettyCashSource.other);
    expect(await spend(amount: 200), isNull); // manager, Cash
    expect(await spend(amount: 50, role: Expense.roleCashier), isNull); // cashier
    expect(await spend(amount: 400, paidFrom: 'Bank transfer'), isNull);
    expect(await spend(amount: 30, paidFrom: 'POS'), isNull);

    expect(repo.hasStarted, isTrue);
    expect(repo.balanceMinor(), 125000); // 1500 - 200 - 50
  });

  test('a voided expense or voided top-up leaves the float', () async {
    await topUp(amount: 1000);
    await spend(amount: 300);
    expect(repo.balanceMinor(), 70000);

    final e = expenses.box!.values.single;
    await expenses.voidExpense(e, 'Wrong shop');
    expect(repo.balanceMinor(), 100000);

    await repo.voidTopUp(repo.all().single.id, 'Wrong day');
    expect(repo.balanceMinor(), 0);
    expect(repo.hasStarted, isFalse);
  });

  test('the float can go negative and nothing blocks the expense', () async {
    await topUp(amount: 100);
    expect(await spend(amount: 250), isNull);
    expect(repo.balanceMinor(), -15000);
    expect(expenses.box!.length, 1);
  });

  test('the balance can be read as at an earlier day', () async {
    await topUp(amount: 1000, date: DateTime(2026, 11, 1));
    await spend(amount: 100, date: DateTime(2026, 11, 5));
    await topUp(amount: 500, date: DateTime(2026, 11, 10));
    expect(repo.balanceMinor(asOf: DateTime(2026, 11, 4)), 100000);
    expect(repo.balanceMinor(asOf: DateTime(2026, 11, 5)), 90000);
    expect(repo.balanceMinor(asOf: DateTime(2026, 11, 10)), 140000);
  });

  test('discardBatch removes an unfinished posting', () async {
    final r = await repo.addTopUpsBatch([
      TopUpDraft(
          date: DateTime(2026, 11, 20),
          amount: 100,
          source: PettyCashSource.bankWithdrawal),
    ], now: clock);
    expect(await repo.discardBatch(r.ids), isTrue);
    expect(repo.box!.isEmpty, isTrue);
  });

  test('Cash cannot be removed from the paid-from list', () async {
    final msg = await FinanceRepository.instance.removePaidFrom('Cash');
    expect(msg, isNotNull);
    expect(
        FinanceRepository.instance.settings.paidFromOptions, contains('Cash'));
    expect(await FinanceRepository.instance.removePaidFrom('POS'), isNull);
  });
}
