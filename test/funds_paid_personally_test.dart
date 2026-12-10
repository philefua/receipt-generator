import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:receipt_generator/features/finance/accrual_report.dart';
import 'package:receipt_generator/features/finance/business_profile_repository.dart';
import 'package:receipt_generator/features/finance/finance_boxes.dart';
import 'package:receipt_generator/features/finance/fund_math.dart';
import 'package:receipt_generator/features/finance/funds_repository.dart';
import 'package:receipt_generator/features/finance/models/business_profile.dart';
import 'package:receipt_generator/features/finance/models/fund_account.dart';
import 'package:receipt_generator/features/finance/models/fund_entry.dart';
import 'package:receipt_generator/features/finance/owners_repository.dart';
import 'package:receipt_generator/features/finance/statements.dart';

void main() {
  late Directory dir;
  final funds = FundsRepository.instance;
  final owners = OwnersRepository.instance;
  final clock = DateTime(2026, 12, 6, 10);
  final jul = DateTime(2026, 7, 10);
  final aug = DateTime(2026, 8, 10);
  final originalLookup = FundsRepository.categoryExists;
  late String tunde;

  Future<FundSaveResult> paid(
    double amount, {
    String category = 'ink',
    String? treatment = FundKind.treatmentLoan,
    DateTime? date,
    String account = '',
  }) =>
      funds.add(
        FundDraft(
          kind: FundKind.paidForBusiness,
          date: date ?? jul,
          amount: amount,
          personId: tunde,
          accountId: account,
          categoryId: category,
          treatment: treatment ?? '',
        ),
        now: clock,
      );

  Future<FundSaveResult> repay(double amount, {DateTime? date}) => funds.add(
        FundDraft(
          kind: FundKind.expenseRepaid,
          date: date ?? aug,
          amount: amount,
          personId: tunde,
          accountId: FundAccount.cashId,
        ),
        now: clock,
      );

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('funds_paid_personally_');
    Hive.init(dir.path);
    FinanceBoxes.registerAdapters();
    await FinanceBoxes.openAll();
    FundsRepository.categoryExists = (id) => id == 'ink';
    final err = await BusinessProfileRepository.instance.save(
      type: BusinessType.sole,
      effectiveDate: DateTime(2026, 7, 1),
      yearEndDay: 31,
      yearEndMonth: 12,
      now: clock,
    );
    expect(err, isNull);
    final r = await owners.addPerson(name: 'Tunde', now: clock);
    expect(r.ok, isTrue, reason: r.error);
    tunde = r.id!;
  });

  tearDown(() async {
    FundsRepository.categoryExists = originalLookup;
    await Hive.close();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  group('kinds', () {
    test('an expense paid by a person moves no money and has no account', () {
      expect(FundKind.isMoneyIn(FundKind.paidForBusiness), isFalse);
      expect(FundKind.isMoneyOut(FundKind.paidForBusiness), isFalse);
      expect(FundKind.needsAccount(FundKind.paidForBusiness), isFalse);
      expect(FundKind.needsExpense(FundKind.paidForBusiness), isTrue);
    });

    test('paying a person back is money out of an account', () {
      expect(FundKind.isMoneyOut(FundKind.expenseRepaid), isTrue);
      expect(FundKind.needsAccount(FundKind.expenseRepaid), isTrue);
    });

    test('every business type offers both', () {
      for (final t in [
        BusinessType.sole,
        BusinessType.partnership,
        BusinessType.limited,
      ]) {
        expect(FundKind.allowedFor(t),
            containsAll([FundKind.paidForBusiness, FundKind.expenseRepaid]));
        expect(FundKind.label(FundKind.paidForBusiness, t), isNotEmpty);
      }
    });

    test('the expense and treatment survive a round trip', () {
      final e = FundEntry(
        id: 'f1',
        kind: FundKind.paidForBusiness,
        date: jul,
        createdAt: clock,
        amountMinor: 250000,
        personId: 'p',
        categoryId: 'ink',
        treatment: FundKind.treatmentCapital,
      );
      final back = FundEntry.tryParse(e.toJsonString())!;
      expect(back.categoryId, 'ink');
      expect(back.treatment, FundKind.treatmentCapital);
      final voided = FundEntry.tryParse(e.voided(clock, 'x').toJsonString())!;
      expect(voided.categoryId, 'ink');
      expect(voided.treatment, FundKind.treatmentCapital);
    });
  });

  group('saving', () {
    test('an expense paid by a person is saved with its expense and treatment',
        () async {
      final r = await paid(2500);
      expect(r.ok, isTrue, reason: r.error);
      final e = funds.byId(r.id!)!;
      expect(e.categoryId, 'ink');
      expect(e.treatment, FundKind.treatmentLoan);
      expect(e.accountId, '');
      expect(funds.summaryOf(tunde).expenseBalanceMinor, 250000);
    });

    test('it needs an expense, a treatment and a known category', () async {
      expect((await paid(100, category: '')).ok, isFalse);
      expect((await paid(100, treatment: null)).ok, isFalse);
      expect((await paid(100, category: 'rent')).ok, isFalse);
      expect(funds.all(), isEmpty);
    });

    test('it takes no account', () async {
      expect((await paid(100, account: FundAccount.cashId)).ok, isFalse);
    });

    test('a repayment cannot be more than what is owed', () async {
      expect((await paid(1000)).ok, isTrue);
      expect((await repay(1000.01)).ok, isFalse);
      expect((await repay(400)).ok, isTrue);
      expect((await repay(600)).ok, isTrue);
      expect((await repay(0.01)).ok, isFalse);
      expect(funds.summaryOf(tunde).expenseBalanceMinor, 0);
    });

    test('an expense taken as capital is never owed back', () async {
      expect((await paid(1000, treatment: FundKind.treatmentCapital)).ok, isTrue);
      expect((await repay(100)).ok, isFalse);
      final s = funds.summaryOf(tunde);
      expect(s.expensesCapitalMinor, 100000);
      expect(s.expenseBalanceMinor, 0);
    });

    test('the expense cannot be voided while a repayment depends on it',
        () async {
      final a = await paid(1000);
      final b = await repay(500);
      expect(await funds.voidEntry(a.id!, 'wrong'), isNotNull);
      expect(await funds.voidEntry(b.id!, 'wrong'), isNull);
      expect(await funds.voidEntry(a.id!, 'wrong'), isNull);
    });
  });

  group('figures', () {
    FundEntry e(String kind, int minor, DateTime d,
            {String treatment = '', bool voided = false}) =>
        FundEntry(
          id: '$kind$minor${d.day}',
          kind: kind,
          date: d,
          createdAt: clock,
          amountMinor: minor,
          personId: 'p',
          accountId: kind == FundKind.expenseRepaid ? 'cash' : '',
          categoryId: kind == FundKind.paidForBusiness ? 'ink' : '',
          treatment: treatment,
          voidedAt: voided ? clock : null,
          voidReason: voided ? 'x' : null,
        );

    test('the amount owed is loans taken less repayments, capital left out',
        () {
      final list = [
        e(FundKind.paidForBusiness, 1000, jul,
            treatment: FundKind.treatmentLoan),
        e(FundKind.paidForBusiness, 500, jul,
            treatment: FundKind.treatmentCapital),
        e(FundKind.paidForBusiness, 300, jul,
            treatment: FundKind.treatmentLoan, voided: true),
        e(FundKind.expenseRepaid, 400, aug),
      ];
      expect(expenseOwedMinor(list), 600);
      expect(expenseOwedMinor(list, asOf: jul), 1000);
      expect(expensePaidMinor(list, FundKind.treatmentCapital), 500);
    });

    test('the expense is a cost with no business cash', () {
      final lines = accrualEntries(
        const [],
        const [],
        categories: {'ink': (name: 'Ink', group: 'direct')},
        account: (_) => 'Bank',
        today: DateTime(2026, 12, 8),
        personalExpenses: [
          e(FundKind.paidForBusiness, 250000, jul,
              treatment: FundKind.treatmentLoan),
          e(FundKind.paidForBusiness, 999, jul,
              treatment: FundKind.treatmentLoan, voided: true),
        ],
      );
      final l = lines.single;
      expect(l.nonCash, isTrue);
      expect(l.cashOnly, isFalse);
      expect(l.amountMinor, 250000);
      expect(l.categoryName, 'Ink');
      expect(l.group, 'direct');
    });

    test('paying a person back is financing out, the expense is not cash', () {
      final flow = cashFlow(
        operating: -1000,
        investing: 0,
        financing: 0,
        fund: (kind) =>
            {FundKind.expenseRepaid: 400, FundKind.paidForBusiness: 1000}[kind] ??
            0,
      );
      expect(flow['Operating activities'], -1000);
      expect(flow['Financing activities'], -400);
      expect(flow['Net change in cash'], -1400);
    });

    test('a partner\'s capital includes expenses they paid as capital', () {
      final m = partnerEquity([
        FundEntry(
          id: 'a',
          kind: FundKind.paidForBusiness,
          date: jul,
          createdAt: clock,
          amountMinor: 700,
          personId: 'p',
          categoryId: 'ink',
          treatment: FundKind.treatmentCapital,
        ),
        FundEntry(
          id: 'b',
          kind: FundKind.paidForBusiness,
          date: jul,
          createdAt: clock,
          amountMinor: 300,
          personId: 'p',
          categoryId: 'ink',
          treatment: FundKind.treatmentLoan,
        ),
      ], 'p', 0, DateTime(2026, 7, 1), DateTime(2026, 12, 8));
      expect(m['Money and assets put in'], 700);
    });
  });
}
