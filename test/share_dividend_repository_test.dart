import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:receipt_generator/features/finance/accounts_repository.dart';
import 'package:receipt_generator/features/finance/business_profile_repository.dart';
import 'package:receipt_generator/features/finance/finance_boxes.dart';
import 'package:receipt_generator/features/finance/funds_repository.dart';
import 'package:receipt_generator/features/finance/models/business_profile.dart';
import 'package:receipt_generator/features/finance/models/fund_account.dart';
import 'package:receipt_generator/features/finance/models/fund_entry.dart';
import 'package:receipt_generator/features/finance/models/owner_person.dart';
import 'package:receipt_generator/features/finance/owners_repository.dart';

void main() {
  late Directory dir;
  final profiles = BusinessProfileRepository.instance;
  final owners = OwnersRepository.instance;
  final funds = FundsRepository.instance;
  final clock = DateTime(2026, 12, 6, 10);
  final start = DateTime(2026, 7, 1);
  final jul = DateTime(2026, 7, 10);
  final aug = DateTime(2026, 8, 10);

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

  Future<String> addDirectorOnly(String name) async {
    final r = await owners.addPerson(
        name: name, roles: [OwnerRole.director], now: clock);
    expect(r.ok, isTrue, reason: r.error);
    return r.id!;
  }

  FundDraft draft(
    String kind,
    double amount, {
    DateTime? date,
    String person = '',
    String account = FundAccount.cashId,
    int shares = 0,
    int nominal = 0,
  }) =>
      FundDraft(
        kind: kind,
        date: date ?? jul,
        amount: amount,
        personId: person,
        accountId: FundKind.needsAccount(kind) ? account : '',
        shareCount: shares,
        nominalMinor: nominal,
      );

  Future<FundSaveResult> add(
    String kind,
    double amount, {
    DateTime? date,
    String person = '',
    String account = FundAccount.cashId,
    int shares = 0,
    int nominal = 0,
  }) =>
      funds.add(
        draft(kind, amount,
            date: date,
            person: person,
            account: account,
            shares: shares,
            nominal: nominal),
        now: clock,
      );

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('share_dividend_repository_test_');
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

  group('not for a sole proprietor or a partnership', () {
    test('the four kinds are refused', () async {
      await setType(BusinessType.sole);
      final r = await owners.addPerson(name: 'Tunde', now: clock);
      final tunde = r.id!;
      for (final k in FundKind.shareDividendKinds) {
        final res = await add(k, 100,
            person: tunde,
            shares: k == FundKind.allotDeposit ? 10 : 0,
            nominal: k == FundKind.allotDeposit ? 100 : 0);
        expect(res.ok, isFalse, reason: k);
      }
      expect(funds.all(), isEmpty);
    });
  });

  group('deposits for shares and allotments', () {
    late String ada;
    late String bola;

    setUp(() async {
      await setType(BusinessType.limited);
      ada = await addShareholder('Ada', 1000);
      bola = await addDirectorOnly('Bola');
    });

    test('a deposit is money in, held for the person, with an account', () async {
      final r = await add(FundKind.depositForShares, 5000, person: ada);
      expect(r.ok, isTrue, reason: r.error);
      final e = funds.byId(r.id!)!;
      expect(e.kind, FundKind.depositForShares);
      expect(e.amountMinor, 500000);
      expect(e.accountId, FundAccount.cashId);
      expect(e.shareCount, 0);
      expect(funds.summaryOf(ada, asOf: aug).depositBalanceMinor, 500000);
    });

    test('a deposit needs a shareholder and an account', () async {
      expect((await add(FundKind.depositForShares, 100, person: bola)).ok,
          isFalse);
      expect((await add(FundKind.depositForShares, 100)).ok, isFalse);
      expect(
          (await add(FundKind.depositForShares, 100, person: ada, account: ''))
              .ok,
          isFalse);
      expect(funds.all(), isEmpty);
    });

    test('a deposit cannot carry a share count', () async {
      final r = await add(FundKind.depositForShares, 5000,
          person: ada, shares: 10, nominal: 100);
      expect(r.ok, isFalse);
    });

    test('an allotment splits into capital and premium and moves no money',
        () async {
      await add(FundKind.depositForShares, 5000, person: ada);
      final r = await add(FundKind.allotDeposit, 5000,
          person: ada, date: aug, shares: 3000, nominal: 100);
      expect(r.ok, isTrue, reason: r.error);
      expect(r.warning, isNotNull);
      final e = funds.byId(r.id!)!;
      expect(e.accountId, '');
      expect(e.shareCount, 3000);
      expect(e.nominalMinor, 100);
      final s = funds.summaryOf(ada, asOf: aug);
      expect(s.depositBalanceMinor, 0);
      expect(s.allottedCapitalMinor, 300000);
      expect(s.allottedPremiumMinor, 200000);
    });

    test('an allotment needs the share count and the nominal value', () async {
      await add(FundKind.depositForShares, 5000, person: ada);
      expect((await add(FundKind.allotDeposit, 1000, person: ada, date: aug))
          .ok, isFalse);
      expect(
          (await add(FundKind.allotDeposit, 1000,
                  person: ada, date: aug, shares: 10))
              .ok,
          isFalse);
      expect(
          (await add(FundKind.allotDeposit, 1000,
                  person: ada, date: aug, nominal: 100))
              .ok,
          isFalse);
    });

    test('share capital cannot be more than the amount allotted', () async {
      await add(FundKind.depositForShares, 5000, person: ada);
      final tooMany = await add(FundKind.allotDeposit, 5000,
          person: ada, date: aug, shares: 5001, nominal: 100);
      expect(tooMany.ok, isFalse);
      final exact = await add(FundKind.allotDeposit, 5000,
          person: ada, date: aug, shares: 5000, nominal: 100);
      expect(exact.ok, isTrue, reason: exact.error);
      expect(funds.summaryOf(ada, asOf: aug).allottedPremiumMinor, 0);
    });

    test('an allotment cannot be more than what was deposited', () async {
      await add(FundKind.depositForShares, 1000, person: ada);
      expect(
          (await add(FundKind.allotDeposit, 1000.01,
                  person: ada, date: aug, shares: 10, nominal: 100))
              .ok,
          isFalse);
      expect(
          (await add(FundKind.allotDeposit, 600,
                  person: ada, date: aug, shares: 10, nominal: 100))
              .ok,
          isTrue);
      expect(
          (await add(FundKind.allotDeposit, 400.01,
                  person: ada, date: aug, shares: 10, nominal: 100))
              .ok,
          isFalse);
      expect(
          (await add(FundKind.allotDeposit, 400,
                  person: ada, date: aug, shares: 10, nominal: 100))
              .ok,
          isTrue);
      expect(funds.summaryOf(ada, asOf: aug).depositBalanceMinor, 0);
    });

    test('an allotment dated before the deposit is refused', () async {
      await add(FundKind.depositForShares, 1000, person: ada, date: aug);
      final r = await add(FundKind.allotDeposit, 100,
          person: ada, date: jul, shares: 1, nominal: 100);
      expect(r.ok, isFalse);
    });

    test('one person\'s deposit does not cover another\'s allotment', () async {
      final cele = await addShareholder('Cele', 500);
      await add(FundKind.depositForShares, 1000, person: ada);
      final r = await add(FundKind.allotDeposit, 100,
          person: cele, date: aug, shares: 1, nominal: 100);
      expect(r.ok, isFalse);
    });

    test('an allotment goes to a shareholder', () async {
      final r = await add(FundKind.allotDeposit, 100,
          person: bola, date: aug, shares: 1, nominal: 100);
      expect(r.ok, isFalse);
    });

    test('a deposit cannot be voided while an allotment depends on it',
        () async {
      final dep = await add(FundKind.depositForShares, 1000, person: ada);
      final allot = await add(FundKind.allotDeposit, 400,
          person: ada, date: aug, shares: 4, nominal: 100);
      expect(await funds.voidEntry(dep.id!, 'wrong', now: clock), isNotNull);
      expect(funds.byId(dep.id!)!.isVoided, isFalse);
      expect(await funds.voidEntry(allot.id!, 'wrong', now: clock), isNull);
      expect(await funds.voidEntry(dep.id!, 'wrong', now: clock), isNull);
      expect(funds.summaryOf(ada, asOf: aug).depositBalanceMinor, 0);
    });

    test('money for shares can name its shares, and splits the same way',
        () async {
      final r = await add(FundKind.shares, 2500,
          person: ada, shares: 1000, nominal: 100);
      expect(r.ok, isTrue, reason: r.error);
      final e = funds.byId(r.id!)!;
      expect(e.shareCount, 1000);
      expect(e.nominalMinor, 100);
      expect(
          (await add(FundKind.shares, 100, person: ada, shares: 10)).ok, isFalse);
    });

    test('a share count on any other kind is refused', () async {
      final r = await add(FundKind.directorLoan, 100,
          person: ada, shares: 10, nominal: 100);
      expect(r.ok, isFalse);
    });

    test('money for shares warns only when capital goes over the register',
        () async {
      // The register holds 1000 shares at 100 minor: capital of 100000 minor.
      final within = await add(FundKind.shares, 5000,
          person: ada, shares: 1000, nominal: 100);
      expect(within.ok, isTrue, reason: within.error);
      expect(within.warning, isNull);
      final over = await add(FundKind.shares, 5000, person: ada);
      expect(over.ok, isTrue, reason: over.error);
      expect(over.warning, isNotNull);
    });

    test('checkBatch stops two allotments that together go over a deposit',
        () async {
      await add(FundKind.depositForShares, 1000, person: ada);
      final bad = funds.checkBatch([
        draft(FundKind.allotDeposit, 600,
            person: ada, date: aug, shares: 10, nominal: 100),
        draft(FundKind.allotDeposit, 600,
            person: ada, date: aug, shares: 10, nominal: 100),
      ], now: clock);
      expect(bad, isNotNull);
      expect(bad!.index, 1);
      final good = funds.checkBatch([
        draft(FundKind.allotDeposit, 600,
            person: ada, date: aug, shares: 10, nominal: 100),
        draft(FundKind.allotDeposit, 400,
            person: ada, date: aug, shares: 10, nominal: 100),
      ], now: clock);
      expect(good, isNull);
    });
  });

  group('declared dividends and payments', () {
    late String ada;
    late String bola;

    setUp(() async {
      await setType(BusinessType.limited);
      ada = await addShareholder('Ada', 1000);
      bola = await addDirectorOnly('Bola');
    });

    test('a declared dividend moves no money and has no account', () async {
      final r = await add(FundKind.dividendDeclared, 800, person: ada);
      expect(r.ok, isTrue, reason: r.error);
      final e = funds.byId(r.id!)!;
      expect(e.accountId, '');
      expect(e.amountMinor, 80000);
      expect(funds.summaryOf(ada, asOf: aug).dividendPayableMinor, 80000);
      final withAccount = await funds.add(
        FundDraft(
          kind: FundKind.dividendDeclared,
          date: jul,
          amount: 100,
          personId: ada,
          accountId: FundAccount.cashId,
        ),
        now: clock,
      );
      expect(withAccount.ok, isFalse);
    });

    test('a dividend is declared for a shareholder who holds shares that day',
        () async {
      expect((await add(FundKind.dividendDeclared, 100, person: bola)).ok,
          isFalse);
      expect(
          (await add(FundKind.dividendDeclared, 100,
                  person: ada, date: DateTime(2026, 6, 1)))
              .ok,
          isFalse);
      expect((await add(FundKind.dividendDeclared, 100)).ok, isFalse);
    });

    test('a payment needs an account and a shareholder', () async {
      await add(FundKind.dividendDeclared, 800, person: ada);
      expect(
          (await add(FundKind.dividendPaid, 100,
                  person: ada, date: aug, account: ''))
              .ok,
          isFalse);
      expect((await add(FundKind.dividendPaid, 100, person: bola, date: aug)).ok,
          isFalse);
      final ok = await add(FundKind.dividendPaid, 100, person: ada, date: aug);
      expect(ok.ok, isTrue, reason: ok.error);
      expect(funds.byId(ok.id!)!.accountId, FundAccount.cashId);
    });

    test('a payment cannot be more than what is declared and unpaid', () async {
      await add(FundKind.dividendDeclared, 1000, person: ada);
      expect(
          (await add(FundKind.dividendPaid, 1000.01, person: ada, date: aug))
              .ok,
          isFalse);
      expect((await add(FundKind.dividendPaid, 600, person: ada, date: aug)).ok,
          isTrue);
      expect(
          (await add(FundKind.dividendPaid, 400.01, person: ada, date: aug))
              .ok,
          isFalse);
      expect((await add(FundKind.dividendPaid, 400, person: ada, date: aug)).ok,
          isTrue);
      expect(funds.summaryOf(ada, asOf: aug).dividendPayableMinor, 0);
    });

    test('a payment dated before the declaration is refused', () async {
      await add(FundKind.dividendDeclared, 1000, person: ada, date: aug);
      final r = await add(FundKind.dividendPaid, 100, person: ada, date: jul);
      expect(r.ok, isFalse);
    });

    test('the old one-step dividend does not count as a payment', () async {
      await add(FundKind.dividend, 1000, person: ada);
      final r = await add(FundKind.dividendPaid, 100, person: ada, date: aug);
      expect(r.ok, isFalse);
    });

    test('a declared dividend cannot be voided while a payment depends on it',
        () async {
      final dec = await add(FundKind.dividendDeclared, 1000, person: ada);
      final pay = await add(FundKind.dividendPaid, 400, person: ada, date: aug);
      expect(await funds.voidEntry(dec.id!, 'wrong', now: clock), isNotNull);
      expect(funds.byId(dec.id!)!.isVoided, isFalse);
      expect(await funds.voidEntry(pay.id!, 'wrong', now: clock), isNull);
      expect(await funds.voidEntry(dec.id!, 'wrong', now: clock), isNull);
      expect(funds.summaryOf(ada, asOf: aug).dividendPayableMinor, 0);
    });

    test('checkBatch stops two payments that together go over the declaration',
        () async {
      await add(FundKind.dividendDeclared, 1000, person: ada);
      final bad = funds.checkBatch([
        draft(FundKind.dividendPaid, 600, person: ada, date: aug),
        draft(FundKind.dividendPaid, 600, person: ada, date: aug),
      ], now: clock);
      expect(bad, isNotNull);
      expect(bad!.index, 1);
    });
  });

  group('what the entries do to the existing screens', () {
    test('the old one-step kinds and lists are unchanged', () async {
      await setType(BusinessType.limited);
      final ada = await addShareholder('Ada', 1000);
      expect((await add(FundKind.dividend, 100, person: ada)).ok, isTrue);
      expect((await add(FundKind.shares, 100, person: ada)).ok, isTrue);
      for (final k in FundKind.shareDividendKinds) {
        expect(FundKind.allowedFor(BusinessType.limited).contains(k), isFalse);
      }
    });
  });
}
