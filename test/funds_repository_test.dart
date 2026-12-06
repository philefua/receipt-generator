import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:receipt_generator/features/finance/accounts_repository.dart';
import 'package:receipt_generator/features/finance/backup_service.dart';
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
  final accounts = AccountsRepository.instance;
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

  Future<FundSaveResult> add(
    String kind,
    double amount, {
    DateTime? date,
    String person = '',
    String account = FundAccount.cashId,
    String source = '',
    String description = '',
  }) =>
      funds.add(
        FundDraft(
          kind: kind,
          date: date ?? jul,
          amount: amount,
          personId: person,
          accountId: kind == FundKind.nonCashAsset ? '' : account,
          sourceName: source,
          description: description,
        ),
        now: clock,
      );

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('funds_repository_test_');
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

  test('the funds box is in every box list, so backup includes it', () {
    expect(FinanceBoxes.allBoxNames, contains(FinanceBoxes.fundsBox));
    expect(BackupService.allBoxNames, contains(FinanceBoxes.fundsBox));
    expect(BackupService.labelFor(FinanceBoxes.fundsBox),
        'Director/Shareholder funds');
    expect(FinanceBoxes.allBoxNames.toSet().length,
        FinanceBoxes.allBoxNames.length);
  });

  group('business types', () {
    test('refused until a business type is saved', () async {
      final r = await add(FundKind.directorLoan, 100, person: 'x');
      expect(r.ok, isFalse);
      expect(funds.all(), isEmpty);
    });

    test('a sole proprietor records capital, drawings, loans and repayments',
        () async {
      await setType(BusinessType.sole);
      final r = await owners.addPerson(name: 'Tunde', now: clock);
      expect(r.ok, isTrue, reason: r.error);
      final tunde = r.id!;
      expect((await add(FundKind.capital, 5000, person: tunde)).ok, isTrue);
      expect((await add(FundKind.drawings, 800, person: tunde, date: aug)).ok,
          isTrue);
      expect((await add(FundKind.directorLoan, 1000, person: tunde)).ok, isTrue);
      expect(
          (await add(FundKind.loanRepayment, 1000.01, person: tunde, date: aug))
              .ok,
          isFalse);
      expect(
          (await add(FundKind.loanRepayment, 1000, person: tunde, date: aug)).ok,
          isTrue);
      expect(
          (await add(FundKind.nonCashAsset, 20000,
                  person: tunde, description: 'Laptop'))
              .ok,
          isTrue);
      final s = funds.summaryOf(tunde, asOf: aug);
      expect(s.capitalMinor, 500000);
      expect(s.drawingsMinor, 80000);
      expect(s.loanBalanceMinor, 0);
    });

    test('shares, dividends and director advances are refused for a sole proprietor',
        () async {
      await setType(BusinessType.sole);
      final r = await owners.addPerson(name: 'Tunde', now: clock);
      final tunde = r.id!;
      expect((await add(FundKind.shares, 100, person: tunde)).ok, isFalse);
      expect((await add(FundKind.dividend, 100, person: tunde)).ok, isFalse);
      expect((await add(FundKind.directorAdvance, 100, person: tunde)).ok,
          isFalse);
      expect((await add(FundKind.advanceReturned, 100, person: tunde)).ok,
          isFalse);
      expect(funds.all(), isEmpty);
    });

    test('a partnership records capital and drawings per partner', () async {
      await setType(BusinessType.partnership);
      final a = await owners.addPerson(name: 'Amaka', now: clock);
      final b = await owners.addPerson(name: 'Biodun', now: clock);
      expect(a.ok && b.ok, isTrue);
      expect((await add(FundKind.capital, 3000, person: a.id!)).ok, isTrue);
      expect((await add(FundKind.capital, 2000, person: b.id!)).ok, isTrue);
      expect((await add(FundKind.drawings, 500, person: b.id!, date: aug)).ok,
          isTrue);
      expect(funds.summaryOf(a.id!, asOf: aug).capitalMinor, 300000);
      expect(funds.summaryOf(b.id!, asOf: aug).drawingsMinor, 50000);
      expect((await add(FundKind.dividend, 100, person: a.id!)).ok, isFalse);
    });

    test('capital and drawings are refused for a limited company', () async {
      await setType(BusinessType.limited);
      final ada = await addShareholder('Ada', 1000);
      expect((await add(FundKind.capital, 100, person: ada)).ok, isFalse);
      expect((await add(FundKind.drawings, 100, person: ada)).ok, isFalse);
    });
  });

  group('limited company entries', () {
    late String ada;
    late String bola;

    setUp(() async {
      await setType(BusinessType.limited);
      ada = await addShareholder('Ada', 1000);
      bola = await addDirectorOnly('Bola');
    });

    test('a loan is saved in minor units with its account and person', () async {
      final r = await add(FundKind.directorLoan, 1500.50, person: ada);
      expect(r.ok, isTrue, reason: r.error);
      final e = funds.byId(r.id!)!;
      expect(e.amountMinor, 150050);
      expect(e.personId, ada);
      expect(e.accountId, FundAccount.cashId);
      expect(e.date, jul);
    });

    test('amount, date, person and account are checked', () async {
      expect((await add(FundKind.directorLoan, 0, person: ada)).ok, isFalse);
      expect((await add(FundKind.directorLoan, -5, person: ada)).ok, isFalse);
      expect((await add(FundKind.directorLoan, double.nan, person: ada)).ok,
          isFalse);
      expect(
          (await add(FundKind.directorLoan, 100,
                  person: ada, date: DateTime(2026, 12, 7)))
              .ok,
          isFalse);
      expect((await add(FundKind.directorLoan, 100)).ok, isFalse);
      expect((await add(FundKind.directorLoan, 100, person: 'own_nobody')).ok,
          isFalse);
      expect(
          (await add(FundKind.directorLoan, 100, person: ada, account: '')).ok,
          isFalse);
      expect(
          (await add(FundKind.directorLoan, 100,
                  person: ada, account: 'acct_missing'))
              .ok,
          isFalse);
      expect(funds.all(), isEmpty);
    });

    test('an inactive bank account or inactive person is refused', () async {
      final bank = await accounts.addBank(name: 'GTBank', now: clock);
      expect(
          (await add(FundKind.directorLoan, 100, person: ada, account: bank.id!))
              .ok,
          isTrue);
      expect(await accounts.setActive(bank.id!, false), isNull);
      expect(
          (await add(FundKind.directorLoan, 100, person: ada, account: bank.id!))
              .ok,
          isFalse);
      expect(await owners.setActive(bola, false), isNull);
      expect((await add(FundKind.directorLoan, 100, person: bola)).ok, isFalse);
    });

    test('a repayment cannot be more than what is owed', () async {
      await add(FundKind.directorLoan, 1000, person: ada);
      expect((await add(FundKind.loanRepayment, 1000.01, person: ada, date: aug))
          .ok, isFalse);
      expect(
          (await add(FundKind.loanRepayment, 600, person: ada, date: aug)).ok,
          isTrue);
      expect(
          (await add(FundKind.loanRepayment, 400.01, person: ada, date: aug))
              .ok,
          isFalse);
      expect(
          (await add(FundKind.loanRepayment, 400, person: ada, date: aug)).ok,
          isTrue);
      expect(funds.loanBalanceMinorOf(ada), 0);
    });

    test('a repayment dated before the loan is refused', () async {
      await add(FundKind.directorLoan, 1000, person: ada, date: aug);
      final r = await add(FundKind.loanRepayment, 100, person: ada, date: jul);
      expect(r.ok, isFalse);
    });

    test('one person\'s loan does not cover another\'s repayment', () async {
      await add(FundKind.directorLoan, 1000, person: ada);
      final r = await add(FundKind.loanRepayment, 100, person: bola, date: aug);
      expect(r.ok, isFalse);
    });

    test('a loan cannot be voided while a repayment depends on it', () async {
      final loan = await add(FundKind.directorLoan, 1000, person: ada);
      final pay =
          await add(FundKind.loanRepayment, 400, person: ada, date: aug);
      expect(await funds.voidEntry(loan.id!, 'wrong', now: clock), isNotNull);
      expect(funds.byId(loan.id!)!.isVoided, isFalse);
      expect(await funds.voidEntry(pay.id!, 'wrong', now: clock), isNull);
      expect(await funds.voidEntry(loan.id!, 'wrong', now: clock), isNull);
      expect(funds.loanBalanceMinorOf(ada), 0);
    });

    test('voiding needs a reason, works once, and keeps the entry', () async {
      final r = await add(FundKind.ownerGrant, 500, person: ada);
      expect(await funds.voidEntry(r.id!, '   ', now: clock), isNotNull);
      expect(await funds.voidEntry(r.id!, 'typed twice', now: clock), isNull);
      final e = funds.byId(r.id!)!;
      expect(e.isVoided, isTrue);
      expect(e.voidReason, 'typed twice');
      expect(await funds.voidEntry(r.id!, 'again', now: clock), isNotNull);
      expect(funds.all(), hasLength(1));
      expect(await funds.voidEntry('fnd_missing', 'x', now: clock), isNotNull);
    });

    test('a dividend needs a shareholder who holds shares that day', () async {
      expect((await add(FundKind.dividend, 100, person: ada)).ok, isTrue);
      expect((await add(FundKind.dividend, 100, person: bola)).ok, isFalse);
      expect(
          (await add(FundKind.dividend, 100,
                  person: ada, date: DateTime(2026, 6, 1)))
              .ok,
          isFalse);
    });

    test('money for shares goes to a shareholder and warns over capital',
        () async {
      expect((await add(FundKind.shares, 100, person: bola)).ok, isFalse);
      final ok = await add(FundKind.shares, 1000, person: ada);
      expect(ok.ok, isTrue);
      // 1,000 shares at nominal 1.00 = capital of 1,000.00
      expect(ok.warning, isNull);
      final over = await add(FundKind.shares, 0.01, person: ada);
      expect(over.ok, isTrue);
      expect(over.warning, isNotNull);
    });

    test('an advance returned cannot be more than the advance outstanding',
        () async {
      final adv = await add(FundKind.directorAdvance, 1000, person: bola);
      expect(adv.ok, isTrue);
      expect(
          (await add(FundKind.advanceReturned, 1000.01, person: bola, date: aug))
              .ok,
          isFalse);
      expect(
          (await add(FundKind.advanceReturned, 400, person: bola, date: aug)).ok,
          isTrue);
      expect(
          (await add(FundKind.advanceReturned, 600.01, person: bola, date: aug))
              .ok,
          isFalse);
      expect(
          (await add(FundKind.advanceReturned, 600, person: bola, date: aug)).ok,
          isTrue);
      final s = funds.summaryOf(bola, asOf: aug);
      expect(s.advanceBalanceMinor, 0);
      // A return dated before the advance is refused.
      expect(
          (await add(FundKind.advanceReturned, 100,
                  person: bola, date: DateTime(2026, 6, 1)))
              .ok,
          isFalse);
    });

    test('an advance cannot be voided while a return depends on it', () async {
      final adv = await add(FundKind.directorAdvance, 1000, person: bola);
      final back =
          await add(FundKind.advanceReturned, 300, person: bola, date: aug);
      expect(await funds.voidEntry(adv.id!, 'wrong', now: clock), isNotNull);
      expect(await funds.voidEntry(back.id!, 'wrong', now: clock), isNull);
      expect(await funds.voidEntry(adv.id!, 'wrong', now: clock), isNull);
    });

    test('an advance returned must come from a director', () async {
      final chidi = await owners.addPerson(
          name: 'Chidi', roles: [OwnerRole.shareholder], now: clock);
      expect(
          (await add(FundKind.advanceReturned, 100, person: chidi.id!)).ok,
          isFalse);
    });

    test('an advance goes to a director', () async {
      expect((await add(FundKind.directorAdvance, 100, person: bola)).ok, isTrue);
      final onlyShareholder = await owners.addPerson(
          name: 'Chidi', roles: [OwnerRole.shareholder], now: clock);
      expect(
          (await add(FundKind.directorAdvance, 100,
                  person: onlyShareholder.id!))
              .ok,
          isFalse);
    });

    test('an outside grant needs a name, no person, and an account', () async {
      expect((await add(FundKind.outsideGrant, 100)).ok, isFalse);
      expect((await add(FundKind.outsideGrant, 100, source: 'Donor')).ok, isTrue);
      expect(
          (await add(FundKind.outsideGrant, 100, source: 'Donor', person: ada))
              .ok,
          isFalse);
      expect(
          (await add(FundKind.outsideGrant, 100, source: 'Donor', account: ''))
              .ok,
          isFalse);
    });

    test('money not yet decided can have no person', () async {
      expect((await add(FundKind.undecided, 100)).ok, isTrue);
      expect((await add(FundKind.undecided, 100, person: ada)).ok, isTrue);
    });

    test('a non-cash asset has a description and no account', () async {
      expect((await add(FundKind.nonCashAsset, 50000, person: ada)).ok, isFalse);
      final r = await add(FundKind.nonCashAsset, 50000,
          person: ada, description: 'Printing machine');
      expect(r.ok, isTrue, reason: r.error);
      expect(funds.byId(r.id!)!.accountId, '');
      final bad = await funds.add(
        FundDraft(
          kind: FundKind.nonCashAsset,
          date: jul,
          amount: 100,
          personId: ada,
          accountId: FundAccount.cashId,
          description: 'Desk',
        ),
        now: clock,
      );
      expect(bad.ok, isFalse);
    });

    test('a person or account used by an entry can no longer be deleted',
        () async {
      final bank = await accounts.addBank(name: 'Zenith', now: clock);
      expect(await owners.deletePerson(bola), isNull);
      final other = await addDirectorOnly('Dayo');
      await add(FundKind.directorLoan, 100, person: other, account: bank.id!);
      expect(await owners.deletePerson(other), isNotNull);
      expect(await accounts.deleteBank(bank.id!), isNotNull);
      expect(owners.byId(other), isNotNull);
      expect(accounts.byId(bank.id!), isNotNull);
    });

    test('a voided entry still counts as using the person', () async {
      final other = await addDirectorOnly('Efe');
      final r = await add(FundKind.directorLoan, 100, person: other);
      await funds.voidEntry(r.id!, 'mistake', now: clock);
      expect(funds.usesPerson(other), isTrue);
      expect(await owners.deletePerson(other), isNotNull);
    });

    test('a damaged record is skipped and does not stop the list', () async {
      await add(FundKind.ownerGrant, 100, person: ada);
      await Hive.box<dynamic>(FinanceBoxes.fundsBox).put('fnd_bad', 'garbage');
      expect(funds.all(), hasLength(1));
    });

    test('entries come back oldest first', () async {
      final a = await add(FundKind.ownerGrant, 100, person: ada, date: aug);
      final b = await add(FundKind.ownerGrant, 100, person: ada, date: jul);
      expect([for (final e in funds.all()) e.id], [b.id, a.id]);
    });
  });
}
