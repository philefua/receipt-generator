import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:receipt_generator/features/finance/accounts_repository.dart';
import 'package:receipt_generator/features/finance/business_profile_repository.dart';
import 'package:receipt_generator/features/finance/finance_boxes.dart';
import 'package:receipt_generator/features/finance/fund_math.dart';
import 'package:receipt_generator/features/finance/funds_repository.dart';
import 'package:receipt_generator/features/finance/models/business_profile.dart';
import 'package:receipt_generator/features/finance/models/fund_account.dart';
import 'package:receipt_generator/features/finance/models/fund_entry.dart';
import 'package:receipt_generator/features/finance/models/owner_person.dart';
import 'package:receipt_generator/features/finance/owners_repository.dart';
import 'package:receipt_generator/features/finance/petty_cash_math.dart';
import 'package:receipt_generator/features/finance/petty_cash_repository.dart';
import 'package:receipt_generator/features/finance/report_engine.dart';
import 'package:receipt_generator/features/finance/report_inputs.dart';
import 'package:receipt_generator/features/finance/report_period.dart';

int mm(num naira) => (naira * 100).round();

FundEntry entry(
  String kind,
  num naira, {
  String account = FundAccount.cashId,
  DateTime? date,
  bool voided = false,
}) =>
    FundEntry(
      id: 'fnd_${kind}_$naira',
      kind: kind,
      date: date ?? DateTime(2026, 7, 10),
      createdAt: DateTime(2026, 12, 6),
      amountMinor: mm(naira),
      personId: 'p1',
      accountId: account,
      voidedAt: voided ? DateTime(2026, 12, 6) : null,
      voidReason: voided ? 'mistake' : null,
    );

void main() {
  group('which entries move the float', () {
    test('money in and out of Cash does; a bank account does not', () {
      expect(movesPettyCashFloat(entry(FundKind.shares, 1)), isTrue);
      expect(movesPettyCashFloat(entry(FundKind.dividend, 1)), isTrue);
      expect(movesPettyCashFloat(entry(FundKind.drawings, 1)), isTrue);
      expect(
          movesPettyCashFloat(
              entry(FundKind.shares, 1, account: 'acct_123')),
          isFalse);
    });

    test('loans and loan repayments never do: the Loans register moves them',
        () {
      expect(movesPettyCashFloat(entry(FundKind.directorLoan, 1)), isFalse);
      expect(movesPettyCashFloat(entry(FundKind.loanRepayment, 1)), isFalse);
    });

    test('a non-cash asset never does', () {
      final asset = FundEntry(
        id: 'fnd_asset',
        kind: FundKind.nonCashAsset,
        date: DateTime(2026, 7, 10),
        createdAt: DateTime(2026, 12, 6),
        amountMinor: mm(500),
        personId: 'p1',
        description: 'Printing machine',
      );
      expect(movesPettyCashFloat(asset), isFalse);
    });

    test('money in and money out are split, and a voided entry is flagged',
        () {
      final list = [
        entry(FundKind.shares, 500),
        entry(FundKind.ownerGrant, 100, voided: true),
        entry(FundKind.dividend, 200),
        entry(FundKind.advanceReturned, 50),
        entry(FundKind.directorAdvance, 80),
      ];
      final ins = fundFloatEntries(list, moneyIn: true);
      final outs = fundFloatEntries(list, moneyIn: false);
      expect(ins.map((x) => x.amountMinor), [mm(500), mm(100), mm(50)]);
      expect(ins.map((x) => x.voided), [false, true, false]);
      expect(outs.map((x) => x.amountMinor), [mm(200), mm(80)]);
    });
  });

  test('the report Summary float counts the same movements', () {
    final list = [
      entry(FundKind.shares, 500),
      entry(FundKind.dividend, 200, date: DateTime(2026, 7, 12)),
      entry(FundKind.shares, 300, account: 'acct_123'),
      entry(FundKind.ownerGrant, 999, voided: true),
      entry(FundKind.directorLoan, 400),
    ];
    final input = ReportInput(
      pettyCash: [
        ReportPettyCashTopUp(date: DateTime(2026, 7, 1), amountMinor: mm(1000)),
      ],
      pettyCashAutoFrom: DateTime(2026, 7, 1),
      fundCashIn: fundFloatEntries(list, moneyIn: true),
      fundCashOut: fundFloatEntries(list, moneyIn: false),
    );
    final rep = ReportEngine.generate(
        input, ReportPeriod.custom(DateTime(2026, 7, 1), DateTime(2026, 7, 31)));
    // 1,000 + 500 - 200. Bank, voided and the loan are not counted here.
    expect(rep.summary.pettyCashBalanceMinor, mm(1300));
  });

  group('the float on this device', () {
    late Directory dir;
    final profiles = BusinessProfileRepository.instance;
    final owners = OwnersRepository.instance;
    final accounts = AccountsRepository.instance;
    final funds = FundsRepository.instance;
    final petty = PettyCashRepository.instance;
    final clock = DateTime(2026, 12, 6, 10);
    final start = DateTime(2026, 7, 1);
    final jul = DateTime(2026, 7, 10);

    late String person;

    Future<FundSaveResult> add(
      String kind,
      double amount, {
      DateTime? date,
      String account = FundAccount.cashId,
    }) =>
        funds.add(
          FundDraft(
            kind: kind,
            date: date ?? jul,
            amount: amount,
            personId: person,
            accountId: account,
          ),
          now: clock,
        );

    setUp(() async {
      dir = Directory.systemTemp.createTempSync('funds_petty_cash_float_');
      Hive.init(dir.path);
      FinanceBoxes.registerAdapters();
      await FinanceBoxes.openAll();
      final err = await profiles.save(
        type: BusinessType.limited,
        effectiveDate: start,
        yearEndDay: 31,
        yearEndMonth: 12,
        now: clock,
      );
      expect(err, isNull);
      final r = await owners.addPerson(
        name: 'Ada',
        roles: [OwnerRole.director, OwnerRole.shareholder],
        now: clock,
      );
      expect(r.ok, isTrue, reason: r.error);
      person = r.id!;
      expect(
          await owners.setHolding(person,
              shares: 1000, nominalMinor: 100, date: start),
          isNull);
      expect(
          await petty.addTopUp(
              date: start,
              amount: 1000,
              source: PettyCashSource.other,
              now: clock),
          isNull);
    });

    tearDown(() async {
      OwnersRepository.referenceCheck = (_) => false;
      AccountsRepository.referenceCheck = (_) => false;
      await Hive.close();
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });

    test('a cash contribution moves the float once', () async {
      expect(petty.balanceMinor(), mm(1000));
      final r = await add(FundKind.shares, 500);
      expect(r.ok, isTrue, reason: r.error);
      expect(petty.balanceMinor(), mm(1500));
    });

    test('a cash payment takes money out of the float', () async {
      final r = await add(FundKind.dividend, 200);
      expect(r.ok, isTrue, reason: r.error);
      expect(petty.balanceMinor(), mm(800));
    });

    test('an entry on a bank account leaves the float alone', () async {
      final bank = await accounts.addBank(name: 'GTBank', now: clock);
      expect(bank.ok, isTrue, reason: bank.error);
      final r = await add(FundKind.shares, 300, account: bank.id!);
      expect(r.ok, isTrue, reason: r.error);
      expect(petty.balanceMinor(), mm(1000));
    });

    test('voiding the entry puts the float back', () async {
      final r = await add(FundKind.shares, 500);
      expect(petty.balanceMinor(), mm(1500));
      final err = await funds.voidEntry(r.id!, 'Entered by mistake', now: clock);
      expect(err, isNull);
      expect(petty.balanceMinor(), mm(1000));
    });

    test('an entry dated before petty cash started does not count', () async {
      final r = await add(FundKind.shares, 700, date: DateTime(2026, 6, 15));
      expect(r.ok, isTrue, reason: r.error);
      expect(petty.balanceMinor(), mm(1000));
    });

    test('the balance as of a day counts entries up to that day', () async {
      await add(FundKind.shares, 500, date: DateTime(2026, 7, 10));
      await add(FundKind.dividend, 200, date: DateTime(2026, 7, 20));
      expect(petty.balanceMinor(asOf: DateTime(2026, 7, 15)), mm(1500));
      expect(petty.balanceMinor(asOf: DateTime(2026, 7, 20)), mm(1300));
    });
  });
}
