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

int mm(num naira) => (naira * 100).round();

void main() {
  late Directory dir;
  final profiles = BusinessProfileRepository.instance;
  final owners = OwnersRepository.instance;
  final funds = FundsRepository.instance;
  final petty = PettyCashRepository.instance;
  final clock = DateTime(2026, 12, 6, 10);
  final start = DateTime(2026, 7, 1);
  final jul = DateTime(2026, 7, 10);

  late String ada;

  Future<void> setUpBusiness(String type) async {
    expect(
        await profiles.save(
          type: type,
          effectiveDate: start,
          yearEndDay: 31,
          yearEndMonth: 12,
          now: clock,
        ),
        isNull);
    final limited = type == BusinessType.limited;
    final r = limited
        ? await owners.addPerson(
            name: 'Ada',
            roles: [OwnerRole.director, OwnerRole.shareholder],
            now: clock,
          )
        : await owners.addPerson(name: 'Ada', now: clock);
    expect(r.ok, isTrue, reason: r.error);
    ada = r.id!;
    if (limited) {
      expect(
          await owners.setHolding(ada,
              shares: 1000, nominalMinor: 100, date: start),
          isNull);
    }
    expect(
        await petty.addTopUp(
            date: start,
            amount: 1000,
            source: PettyCashSource.other,
            now: clock),
        isNull);
  }

  /// Takes [amount] out of petty cash as "Taken by owner" and returns its id.
  Future<String> ownerTook(double amount,
      {DateTime? date, String reason = CashOutReason.ownerTook}) async {
    final before = petty.allCashOuts().map((o) => o.id).toSet();
    expect(
        await petty.addCashOut(
            date: date ?? jul, amount: amount, reason: reason, now: clock),
        isNull);
    return petty.allCashOuts().firstWhere((o) => !before.contains(o.id)).id;
  }

  Future<FundSaveResult> classify(
    String cashOutId,
    String kind,
    double amount, {
    DateTime? date,
    String? person,
    String account = FundAccount.cashId,
  }) =>
      funds.add(
        FundDraft(
          kind: kind,
          date: date ?? jul,
          amount: amount,
          personId: person ?? ada,
          accountId: account,
          cashOutId: cashOutId,
        ),
        now: clock,
      );

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('funds_cash_taken_');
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

  group('limited company', () {
    setUp(() => setUpBusiness(BusinessType.limited));

    test('lists only live "Taken by owner" cash-outs', () async {
      final a = await ownerTook(100);
      await ownerTook(50, reason: CashOutReason.banked);
      final c = await ownerTook(70);
      expect(await petty.voidCashOut(c, 'wrong', now: clock), isNull);
      final rows = funds.ownerCashOuts();
      expect(rows, hasLength(1));
      expect(rows.single.cashOut.id, a);
      expect(rows.single.entry, isNull);
    });

    test('a dividend classification links the cash-out and leaves the float',
        () async {
      final id = await ownerTook(200);
      expect(petty.balanceMinor(), mm(800));
      final r = await classify(id, FundKind.dividend, 200);
      expect(r.ok, isTrue, reason: r.error);
      expect(petty.balanceMinor(), mm(800)); // not moved a second time
      final e = funds.byId(r.id!)!;
      expect(e.cashOutId, id);
      expect(funds.classificationOf(id)!.id, e.id);
      expect(funds.classifiedCashOutIds(), {id});
      expect(funds.ownerCashOuts().single.entry!.id, e.id);
    });

    test('a director advance counts as owed back by the director', () async {
      final id = await ownerTook(300);
      final r = await classify(id, FundKind.directorAdvance, 300);
      expect(r.ok, isTrue, reason: r.error);
      expect(funds.summaryOf(ada, asOf: jul).advanceBalanceMinor, mm(300));
      expect(petty.balanceMinor(), mm(700));
    });

    test('drawings are not offered to a limited company', () async {
      final id = await ownerTook(100);
      final r = await classify(id, FundKind.drawings, 100);
      expect(r.ok, isFalse);
      expect(funds.all(), isEmpty);
    });

    test('a loan repayment cannot be made from a cash-out', () async {
      final id = await ownerTook(100);
      final r = await classify(id, FundKind.loanRepayment, 100);
      expect(r.ok, isFalse);
      expect(funds.all(), isEmpty);
    });

    test('the amount and date must match the cash-out', () async {
      final id = await ownerTook(200);
      expect((await classify(id, FundKind.dividend, 150)).ok, isFalse);
      expect(
          (await classify(id, FundKind.dividend, 200,
                  date: DateTime(2026, 7, 11)))
              .ok,
          isFalse);
      expect(funds.all(), isEmpty);
    });

    test('it must be from Cash', () async {
      final bank = await AccountsRepository.instance
          .addBank(name: 'GTBank', now: clock);
      final id = await ownerTook(200);
      final r = await classify(id, FundKind.dividend, 200, account: bank.id!);
      expect(r.ok, isFalse);
    });

    test('a cash-out of another reason cannot be classified', () async {
      final id = await ownerTook(200, reason: CashOutReason.banked);
      expect((await classify(id, FundKind.dividend, 200)).ok, isFalse);
    });

    test('an unknown or voided cash-out is refused', () async {
      expect((await classify('nope', FundKind.dividend, 100)).ok, isFalse);
      final id = await ownerTook(100);
      await petty.voidCashOut(id, 'wrong', now: clock);
      expect((await classify(id, FundKind.dividend, 100)).ok, isFalse);
    });

    test('a cash-out is classified once', () async {
      final id = await ownerTook(200);
      expect((await classify(id, FundKind.dividend, 200)).ok, isTrue);
      expect((await classify(id, FundKind.directorAdvance, 200)).ok, isFalse);
      expect(funds.all(), hasLength(1));
    });

    test('the dividend rules still apply (a shareholder holding shares)',
        () async {
      final nonShareholder = await owners.addPerson(
          name: 'Bola', roles: [OwnerRole.director], now: clock);
      final id = await ownerTook(200);
      final r = await classify(id, FundKind.dividend, 200,
          person: nonShareholder.id!);
      expect(r.ok, isFalse);
      expect(funds.all(), isEmpty);
    });

    test('voiding the entry puts the cash-out back to be classified, float '
        'unchanged', () async {
      final id = await ownerTook(200);
      final r = await classify(id, FundKind.dividend, 200);
      expect(await funds.voidEntry(r.id!, 'wrong kind', now: clock), isNull);
      expect(petty.balanceMinor(), mm(800));
      expect(funds.classificationOf(id), isNull);
      expect(funds.ownerCashOuts().single.entry, isNull);
      // and it can be classified again
      expect((await classify(id, FundKind.directorAdvance, 200)).ok, isTrue);
      expect(petty.balanceMinor(), mm(800));
    });

    test('the link survives storage and voiding', () async {
      final id = await ownerTook(200);
      final r = await classify(id, FundKind.dividend, 200);
      final e = funds.byId(r.id!)!;
      expect(FundEntry.tryParse(e.toJsonString())!.cashOutId, id);
      expect(e.voided(clock, 'x').cashOutId, id);
    });

    test('the float rule leaves classified entries out', () async {
      final id = await ownerTook(200);
      final r = await classify(id, FundKind.dividend, 200);
      expect(movesPettyCashFloat(funds.byId(r.id!)!), isFalse);
      // The same entry typed straight into Cash, with no cash-out, does move it.
      expect(
          movesPettyCashFloat(FundEntry(
            id: 'x',
            kind: FundKind.dividend,
            date: jul,
            createdAt: clock,
            amountMinor: 1000,
            personId: ada,
            accountId: FundAccount.cashId,
          )),
          isTrue);
    });
  });

  group('sole proprietor', () {
    setUp(() => setUpBusiness(BusinessType.sole));

    test('cash the owner took is classified as drawings', () async {
      final id = await ownerTook(250);
      final r = await classify(id, FundKind.drawings, 250);
      expect(r.ok, isTrue, reason: r.error);
      expect(funds.summaryOf(ada, asOf: jul).drawingsMinor, mm(250));
      expect(petty.balanceMinor(), mm(750));
    });

    test('a dividend is not offered', () async {
      final id = await ownerTook(250);
      expect((await classify(id, FundKind.dividend, 250)).ok, isFalse);
    });
  });
}
