import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:receipt_generator/features/finance/accounts_repository.dart';
import 'package:receipt_generator/features/finance/business_profile_repository.dart';
import 'package:receipt_generator/features/finance/finance_boxes.dart';
import 'package:receipt_generator/features/finance/fund_math.dart';
import 'package:receipt_generator/features/finance/funds_repository.dart';
import 'package:receipt_generator/features/finance/loan_repository.dart';
import 'package:receipt_generator/features/finance/models/business_profile.dart';
import 'package:receipt_generator/features/finance/models/fund_account.dart';
import 'package:receipt_generator/features/finance/models/fund_entry.dart';
import 'package:receipt_generator/features/finance/models/loan.dart';
import 'package:receipt_generator/features/finance/models/owner_person.dart';
import 'package:receipt_generator/features/finance/owners_repository.dart';
import 'package:receipt_generator/features/finance/petty_cash_repository.dart';
import 'package:receipt_generator/features/finance/petty_cash_math.dart';

int mm(num naira) => (naira * 100).round();

void main() {
  late Directory dir;
  final profiles = BusinessProfileRepository.instance;
  final owners = OwnersRepository.instance;
  final accounts = AccountsRepository.instance;
  final funds = FundsRepository.instance;
  final loans = LoanRepository.instance;
  final petty = PettyCashRepository.instance;
  final clock = DateTime(2026, 12, 6, 10);
  final start = DateTime(2026, 7, 1);
  final jul = DateTime(2026, 7, 10);
  final aug = DateTime(2026, 8, 10);
  final sep = DateTime(2026, 9, 10);

  late String ada;
  late String bola;

  Future<FundSaveResult> loan(
    double amount, {
    String? person,
    DateTime? date,
    String account = FundAccount.cashId,
    String note = '',
  }) =>
      funds.add(
        FundDraft(
          kind: FundKind.directorLoan,
          date: date ?? jul,
          amount: amount,
          personId: person ?? ada,
          accountId: account,
          note: note,
        ),
        now: clock,
      );

  Future<FundSaveResult> repay(
    double amount, {
    String? person,
    DateTime? date,
    String account = FundAccount.cashId,
    String loanId = '',
  }) =>
      funds.add(
        FundDraft(
          kind: FundKind.loanRepayment,
          date: date ?? aug,
          amount: amount,
          personId: person ?? ada,
          accountId: account,
          loanId: loanId,
        ),
        now: clock,
      );

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('funds_loans_register_');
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
    final b = await owners.addPerson(
        name: 'Bola', roles: [OwnerRole.director], now: clock);
    expect(b.ok, isTrue, reason: b.error);
    bola = b.id!;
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

  group('a loan from a person', () {
    test('creates one loan in the Loans register and links to it', () async {
      final r = await loan(500, note: 'Start-up money');
      expect(r.ok, isTrue, reason: r.error);
      final e = funds.byId(r.id!)!;
      expect(e.loanId, isNotEmpty);
      expect(e.loanTxnId, isEmpty);

      final snaps = loans.snapshots();
      expect(snaps, hasLength(1));
      final l = snaps.single.loan;
      expect(l.id, e.loanId);
      expect(l.lenderName, 'Ada');
      expect(l.lenderType, Loan.ownerLenderType);
      expect(l.isOwnerLoan, isTrue);
      expect(l.principal, 500);
      expect(l.dateReceived, jul);
      expect(l.isOpeningBalance, isFalse);
      expect(l.receivedInto, pettyCashPaidFrom);
      expect(l.notes, contains('Start-up money'));
      expect(snaps.single.outstandingMinor, mm(500));
    });

    test('into a bank account is recorded under the bank account name',
        () async {
      final bank = await accounts.addBank(name: 'GTBank', now: clock);
      expect(bank.ok, isTrue, reason: bank.error);
      final r = await loan(300, account: bank.id!);
      expect(r.ok, isTrue, reason: r.error);
      expect(loans.snapshots().single.loan.receivedInto, 'GTBank');
    });

    test('moves the float once, through the register', () async {
      expect(petty.balanceMinor(), mm(1000));
      final r = await loan(500);
      expect(r.ok, isTrue, reason: r.error);
      expect(petty.balanceMinor(), mm(1500));
    });

    test('into a bank account leaves the float alone', () async {
      final bank = await accounts.addBank(name: 'GTBank', now: clock);
      await loan(500, account: bank.id!);
      expect(petty.balanceMinor(), mm(1000));
    });

    test('the Add Loan form cannot choose Owner as a lender type', () {
      expect(Loan.lenderTypes, isNot(contains(Loan.ownerLenderType)));
      expect(Loan.allLenderTypes, contains(Loan.ownerLenderType));
    });

    test('a refused entry leaves nothing behind in either list', () async {
      final r = await loan(0);
      expect(r.ok, isFalse);
      expect(funds.all(), isEmpty);
      expect(loans.snapshots(), isEmpty);
    });

    test('is counted in the loans total of the register', () async {
      await loan(500);
      await loan(250, person: bola, date: aug);
      expect(loans.totals().outstandingMinor, mm(750));
      expect(loans.totals().activeCount, 2);
    });
  });

  group('a repayment to a person', () {
    test('creates a principal-only repayment on that loan', () async {
      final l = await loan(500);
      final r = await repay(200);
      expect(r.ok, isTrue, reason: r.error);
      final e = funds.byId(r.id!)!;
      expect(e.loanId, funds.byId(l.id!)!.loanId);
      expect(e.loanTxnId, isNotEmpty);

      final reps = loans.repayments(e.loanId);
      expect(reps, hasLength(1));
      expect(reps.single.id, e.loanTxnId);
      expect(reps.single.principalAmount, 200);
      expect(reps.single.interestAmount, 0);
      expect(reps.single.paymentMethod, pettyCashPaidFrom);
      expect(reps.single.date, aug);
      expect(loans.snapshots().single.outstandingMinor, mm(300));
    });

    test('the owner balance and the register balance agree', () async {
      await loan(500);
      await repay(125.5);
      expect(funds.loanBalanceMinorOf(ada), mm(374.5));
      expect(loans.totals().outstandingMinor, mm(374.5));
    });

    test('paid in Cash takes the money out of the float once', () async {
      await loan(500);
      expect(petty.balanceMinor(), mm(1500));
      await repay(200);
      expect(petty.balanceMinor(), mm(1300));
    });

    test('paid from a bank account leaves the float alone', () async {
      final bank = await accounts.addBank(name: 'GTBank', now: clock);
      await loan(500);
      await repay(200, account: bank.id!);
      expect(petty.balanceMinor(), mm(1500));
      expect(loans.repayments(loans.snapshots().single.loan.id).single
          .paymentMethod, 'GTBank');
    });

    test('cannot be more than is owed, and nothing is saved when refused',
        () async {
      await loan(500);
      final r = await repay(500.01);
      expect(r.ok, isFalse);
      expect(funds.all(), hasLength(1));
      expect(loans.repayments(loans.snapshots().single.loan.id), isEmpty);
    });

    test('cannot be dated before the loan', () async {
      await loan(500, date: aug);
      final r = await repay(100, date: jul);
      expect(r.ok, isFalse);
      expect(funds.all(), hasLength(1));
    });

    test('one person\'s repayment cannot use another person\'s loan', () async {
      final l = await loan(500);
      final loanId = funds.byId(l.id!)!.loanId;
      final r = await repay(100, person: bola, loanId: loanId);
      expect(r.ok, isFalse);
      expect(loans.repayments(loanId), isEmpty);
    });

    test('with two loans, a repayment must say which one', () async {
      final first = await loan(500, date: jul);
      final second = await loan(300, date: aug);
      final firstId = funds.byId(first.id!)!.loanId;
      final secondId = funds.byId(second.id!)!.loanId;

      final unclear = await repay(100, date: sep);
      expect(unclear.ok, isFalse);
      expect(loans.repayments(firstId), isEmpty);
      expect(loans.repayments(secondId), isEmpty);

      final r = await repay(100, date: sep, loanId: secondId);
      expect(r.ok, isTrue, reason: r.error);
      expect(loans.repayments(secondId), hasLength(1));
      expect(loans.repayments(firstId), isEmpty);
    });

    test('with two loans, it cannot exceed the one chosen', () async {
      final first = await loan(500, date: jul);
      await loan(300, date: aug);
      final firstId = funds.byId(first.id!)!.loanId;
      // Ada is owed 800 in all, but this loan only 500.
      final r = await repay(600, date: sep, loanId: firstId);
      expect(r.ok, isFalse);
      expect(loans.repayments(firstId), isEmpty);
    });

    test('a loan that is fully repaid is no longer offered', () async {
      final l = await loan(500);
      final loanId = funds.byId(l.id!)!.loanId;
      expect(funds.ownerLoansFor(ada).map((s) => s.loan.id), [loanId]);
      expect((await repay(500)).ok, isTrue);
      expect(funds.ownerLoansFor(ada), isEmpty);
    });

    test('ownerLoansFor lists only that person\'s loans, oldest first',
        () async {
      final a1 = await loan(500, date: aug);
      final a2 = await loan(100, date: jul);
      await loan(900, person: bola);
      final ids = funds.ownerLoansFor(ada).map((s) => s.loan.id).toList();
      expect(ids, [
        funds.byId(a2.id!)!.loanId,
        funds.byId(a1.id!)!.loanId,
      ]);
    });
  });

  group('voiding', () {
    test('voiding a repayment voids it in the register and restores the float',
        () async {
      final l = await loan(500);
      final loanId = funds.byId(l.id!)!.loanId;
      final r = await repay(200);
      expect(petty.balanceMinor(), mm(1300));

      expect(await funds.voidEntry(r.id!, 'Typed twice', now: clock), isNull);
      final t = loans.repayments(loanId).single;
      expect(t.voidedAt, isNotNull);
      expect(t.voidReason, contains('Typed twice'));
      expect(loans.snapshots().single.outstandingMinor, mm(500));
      expect(funds.loanBalanceMinorOf(ada), mm(500));
      expect(petty.balanceMinor(), mm(1500));
    });

    test('voiding a loan voids it in the register and restores the float',
        () async {
      final l = await loan(500);
      expect(petty.balanceMinor(), mm(1500));
      expect(await funds.voidEntry(l.id!, 'Wrong person', now: clock), isNull);
      final snap = loans.snapshots().single;
      expect(snap.isVoided, isTrue);
      expect(snap.loan.voidReason, contains('Wrong person'));
      expect(loans.totals().outstandingMinor, 0);
      expect(petty.balanceMinor(), mm(1000));
    });

    test('a loan cannot be voided while a repayment depends on it, in either '
        'list', () async {
      final l = await loan(500);
      final loanId = funds.byId(l.id!)!.loanId;
      final r = await repay(200);
      expect(await funds.voidEntry(l.id!, 'x', now: clock), isNotNull);
      expect(funds.byId(l.id!)!.isVoided, isFalse);
      expect(loans.snapshots().single.isVoided, isFalse);

      expect(await funds.voidEntry(r.id!, 'x', now: clock), isNull);
      expect(await funds.voidEntry(l.id!, 'x', now: clock), isNull);
      expect(loans.snapshots().single.loan.id, loanId);
      expect(loans.snapshots().single.isVoided, isTrue);
    });

    test('a refused void changes nothing in the register', () async {
      final l = await loan(500);
      await repay(200);
      final before = loans.snapshots().single.outstandingMinor;
      expect(await funds.voidEntry(l.id!, '   ', now: clock), isNotNull);
      expect(loans.snapshots().single.outstandingMinor, before);
      expect(loans.snapshots().single.isVoided, isFalse);
    });
  });

  group('entries saved before the link', () {
    Future<void> putLegacy(FundEntry e) async {
      await Hive.box<dynamic>(FinanceBoxes.fundsBox)
          .put(e.id, e.toJsonString());
    }

    FundEntry legacy(String id, String kind, int minor, DateTime date) =>
        FundEntry(
          id: id,
          kind: kind,
          date: date,
          createdAt: clock,
          amountMinor: minor,
          personId: ada,
          accountId: FundAccount.cashId,
        );

    test('read back with no loan links', () async {
      await putLegacy(legacy('fnd_old1', FundKind.directorLoan, mm(400), jul));
      final e = funds.byId('fnd_old1')!;
      expect(e.loanId, isEmpty);
      expect(e.loanTxnId, isEmpty);
      expect(e.isLinkedToLoans, isFalse);
    });

    test('a loan and repayment round trip through storage with their links',
        () async {
      final l = await loan(500);
      final r = await repay(100);
      final back = FundEntry.tryParse(funds.byId(l.id!)!.toJsonString())!;
      expect(back.loanId, funds.byId(l.id!)!.loanId);
      final backRepay = FundEntry.tryParse(funds.byId(r.id!)!.toJsonString())!;
      expect(backRepay.loanId, back.loanId);
      expect(backRepay.loanTxnId, funds.byId(r.id!)!.loanTxnId);
      expect(backRepay.voided(clock, 'x').loanTxnId, backRepay.loanTxnId);
    });

    test('an old loan can still be repaid and voided, with no register entry',
        () async {
      await putLegacy(legacy('fnd_old1', FundKind.directorLoan, mm(400), jul));
      final r = await repay(150);
      expect(r.ok, isTrue, reason: r.error);
      expect(funds.byId(r.id!)!.loanTxnId, isEmpty);
      expect(loans.snapshots(), isEmpty);
      expect(funds.loanBalanceMinorOf(ada), mm(250));
      expect(await funds.voidEntry(r.id!, 'x', now: clock), isNull);
      expect(funds.loanBalanceMinorOf(ada), mm(400));
    });

    test('the float rule still leaves loan kinds to the register', () {
      expect(
          movesPettyCashFloat(legacy('a', FundKind.directorLoan, 100, jul)),
          isFalse);
      expect(
          movesPettyCashFloat(legacy('b', FundKind.loanRepayment, 100, jul)),
          isFalse);
    });
  });

  test('FundKind knows which kinds use the Loans register', () {
    expect(FundKind.usesLoansRegister(FundKind.directorLoan), isTrue);
    expect(FundKind.usesLoansRegister(FundKind.loanRepayment), isTrue);
    expect(FundKind.usesLoansRegister(FundKind.shares), isFalse);
    expect(FundKind.usesLoansRegister(FundKind.drawings), isFalse);
  });
}
