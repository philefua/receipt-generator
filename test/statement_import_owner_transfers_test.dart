import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:receipt_generator/features/finance/expense_repository.dart';
import 'package:receipt_generator/features/finance/funds_repository.dart';
import 'package:receipt_generator/features/finance/models/fund_entry.dart';
import 'package:receipt_generator/features/finance/petty_cash_math.dart';
import 'package:receipt_generator/features/statement_import/bank_profile.dart';
import 'package:receipt_generator/features/statement_import/import_batch.dart';
import 'package:receipt_generator/features/statement_import/import_ledger.dart';
import 'package:receipt_generator/features/statement_import/import_review.dart';
import 'package:receipt_generator/features/statement_import/import_review_controller.dart';
import 'package:receipt_generator/features/statement_import/import_rules_store.dart';
import 'package:receipt_generator/features/statement_import/owner_class.dart';
import 'package:receipt_generator/features/statement_import/rules/category_type.dart';
import 'package:receipt_generator/features/statement_import/rules/import_rules.dart';

// Made-up rows in the PalmPay layout. No real statement data is used here.
// JANE DOE is set as one of the owner's own names in these tests.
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
  ['11/29/2026 09:00:00 AM', 'Send to JANE DOE', '', '-2,000.00', 'T4'],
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

void main() {
  group('ImportBatch keeps the owner payments it saved', () {
    test('they survive a round trip and an undo mark', () {
      final b = ImportBatch(
        id: 'b_1',
        postedAt: DateTime(2026, 12, 1, 9),
        fileName: 'f.xlsx',
        accountKey: _account,
        expenseIds: const ['e1'],
        fundEntryIds: const ['fnd_1', 'fnd_2'],
        total: 10,
      );
      final back = ImportBatch.tryParse(b.toJsonString())!;
      expect(back.fundEntryIds, ['fnd_1', 'fnd_2']);
      expect(back.markUndone(DateTime(2026, 12, 2)).fundEntryIds,
          ['fnd_1', 'fnd_2']);
    });

    test('an import saved before this existed reads as having none', () {
      final old = ImportBatch.tryParse(
          '{"id":"b_0","postedAt":"2026-11-01T09:00:00.000",'
          '"expenseIds":["e1"],"total":5}')!;
      expect(old.fundEntryIds, isEmpty);
    });
  });

  group('transfers to an owner on the review screen', () {
    late Directory dir;
    late Box<dynamic> rulesBox;
    late Box<dynamic> ledgerBox;
    late Set<String> live;
    late List<List<ExpenseDraft>> saves;
    late List<FundDraft> fundSaves;
    late List<String> fundVoided;
    late List<String> fundDiscarded;
    late List<String> expenseDiscarded;
    late int fundCalls;
    late int failFundOnCall;
    late ({int index, String message})? checkResult;
    late String? Function(String paidFrom) resolve;
    late ImportReviewController c;

    setUp(() async {
      dir = Directory.systemTemp.createTempSync('owner_transfers_');
      Hive.init(dir.path);
      rulesBox = await Hive.openBox<dynamic>('owner_rules_test');
      ledgerBox = await Hive.openBox<dynamic>('owner_ledger_test');
      live = <String>{};
      saves = [];
      fundSaves = [];
      fundVoided = [];
      fundDiscarded = [];
      expenseDiscarded = [];
      fundCalls = 0;
      failFundOnCall = 0;
      checkResult = null;
      resolve = (p) => p == 'Providus' ? 'acct_1' : null;
      c = ImportReviewController(
        store: ImportRulesStore(box: rulesBox),
        usableCategoryIds: () => null,
        loadProfiles: () async => _profiles(),
        ledger: ImportLedger(box: ledgerBox, isLive: live.contains),
        saveExpenses: (drafts, paidFrom) async {
          saves.add(drafts);
          final ids = [
            for (var i = 0; i < drafts.length; i++) 'exp_${saves.length}_$i',
          ];
          live.addAll(ids);
          return ExpenseBatchResult.saved(ids);
        },
        voidExpenses: (ids, reason) async {
          var n = 0;
          for (final id in ids) {
            if (live.remove(id)) n++;
          }
          return n;
        },
        discardExpenses: (ids) async {
          expenseDiscarded.addAll(ids);
          live.removeAll(ids);
          return true;
        },
        checkFundEntries: (drafts) => checkResult,
        saveFundEntry: (d) async {
          fundCalls++;
          if (failFundOnCall == fundCalls) {
            return const FundSaveResult.failed('Test failure.');
          }
          fundSaves.add(d);
          final id = 'fnd_t$fundCalls';
          live.add(id);
          return FundSaveResult.saved(id);
        },
        voidFundEntries: (ids, reason) async {
          var n = 0;
          for (final id in ids) {
            if (live.remove(id)) {
              fundVoided.add(id);
              n++;
            }
          }
          return n;
        },
        discardFundEntries: (ids) async {
          fundDiscarded.addAll(ids);
          live.removeAll(ids);
          return true;
        },
        resolveFundAccount: (p) => resolve(p),
      );
    });

    tearDown(() async {
      c.dispose();
      if (rulesBox.isOpen) await rulesBox.close();
      if (ledgerBox.isOpen) await ledgerBox.close();
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
    });

    /// JANE DOE is the owner, and everything else is mapped to a category, so
    /// the only thing left to decide is what the transfers to the owner were.
    /// There is even a payee rule for the owner, which must not be used.
    Future<void> mapRules({bool countOwner = true}) async {
      await ImportRulesStore(box: rulesBox).save(
        const ImportRules()
            .copyWith(myNames: ['JANE DOE'], countOwnerTransfers: countOwner)
            .withTypeMapping(CategoryType.airtimeData, 'cat_air')
            .withTypeMapping(CategoryType.bankCharges, 'cat_bank')
            .withPayeeRule('JANE DOE', 'cat_pay'),
      );
      c.reloadRules();
    }

    Future<void> openSample({AccountRole role = AccountRole.business}) async {
      final parsed = await c.readFile('sample.csv', _csv(_rows));
      await c.open(
        fileName: 'sample.csv',
        parsed: parsed,
        accountKey: _account,
        role: role,
        saveRole: true,
      );
    }

    ReviewRow row(String id) => c.review.rows.firstWhere((r) => r.id == id);

    void classifyBoth() {
      c.setOwnerClass(
          row('r0'), const OwnerClass(kind: FundKind.dividend, personId: 'p1'));
      c.setOwnerClass(row('r3'),
          const OwnerClass(kind: FundKind.directorAdvance, personId: 'p1'));
    }

    Future<LeftOutRow> openCredit() async {
      await mapRules();
      final parsed = await c.readFile(
          'in.csv',
          _csv([
            _rows.first,
            [
              '11/29/2026 07:00:00 AM',
              'Received from JANE DOE',
              '20,000.00',
              '',
              'IN1'
            ],
          ]));
      await c.open(
        fileName: 'in.csv',
        parsed: parsed,
        accountKey: _account,
        role: AccountRole.business,
        saveRole: true,
      );
      return c.review.leftOut.single;
    }

    test('money from an owner saves a funds entry and can be undone', () async {
      final credit = await openCredit();
      c.setOwnerReceipt(credit,
          const OwnerClass(kind: FundKind.directorLoan, personId: 'p1'));
      expect(c.summary.ownerReceiptRows, 1);
      expect(c.canPost, isTrue);

      final res = await c.post(paidFrom: 'Providus');
      expect(res.ok, isTrue);
      expect(res.ownerReceiptCount, 1);
      expect(res.ownerReceiptTotal, 20000);
      expect(saves, isEmpty);
      expect(fundSaves.single.kind, FundKind.directorLoan);
      expect(fundSaves.single.amount, 20000);
      expect(fundSaves.single.accountId, 'acct_1');

      final batch = ImportLedger(box: ledgerBox, isLive: live.contains)
          .batches()
          .single;
      expect((await c.undoBatch(batch.id)).ok, isTrue);
      expect(fundVoided, ['fnd_t1']);
    });

    test('money from an owner cannot be posted to Cash', () async {
      final credit = await openCredit();
      c.setOwnerReceipt(
          credit, const OwnerClass(kind: FundKind.undecided, personId: ''));
      final res = await c.post(paidFrom: pettyCashPaidFrom);
      expect(res.ok, isFalse);
      expect(fundSaves, isEmpty);
    });

    test('a credit is owner money or a cash deposit, never both', () async {
      var credit = await openCredit();
      c.setCashDeposit(credit, true);
      c.setOwnerReceipt(c.review.leftOut.single,
          const OwnerClass(kind: FundKind.capital, personId: 'p1'));
      credit = c.review.leftOut.single;
      expect(credit.cashDeposit, isFalse);
      expect(credit.ownerIn, isNotNull);
      c.setCashDeposit(credit, true);
      expect(c.review.leftOut.single.ownerIn, isNull);
    });

    test('a transfer to an owner is not suggested as an expense, even with a '
        'payee rule', () async {
      await mapRules();
      await openSample();
      for (final id in ['r0', 'r3']) {
        final r = row(id);
        expect(r.ownerCandidate, isTrue);
        expect(r.ownerPending, isTrue);
        expect(r.categoryId, isNull);
        expect(r.selected, isTrue);
        expect(r.flagged, isTrue);
        expect(r.flagReason, contains('not posted as an expense'));
      }
      // Other rows are untouched.
      expect(row('r2').categoryId, 'cat_air');
      expect(row('r2').ownerCandidate, isFalse);
      expect(c.summary.ownerPendingRows, 2);
    });

    test('they are listed together in one group', () async {
      await mapRules();
      await openSample();
      final groups = c.groups((id) => id ?? 'No category');
      final owner = groups.firstWhere((g) => g.isOwnerGroup);
      expect(owner.name, 'Transfers to an owner');
      expect([for (final r in owner.rows) r.id], ['r0', 'r3']);
      expect(groups.first.isOwnerGroup, isTrue);
    });

    test('posting waits until each one is classified or unticked', () async {
      await mapRules();
      await openSample();
      expect(c.canPost, isFalse);
      expect(c.postBlocker, contains('Classify or untick'));
      final r = await c.post(paidFrom: 'Providus');
      expect(r.ok, isFalse);
      expect(saves, isEmpty);
      expect(fundSaves, isEmpty);

      // Unticking leaves them out; the rest can be posted.
      c.toggleRow('r0', false);
      c.toggleRow('r3', false);
      expect(c.canPost, isTrue);
      final ok = await c.post(paidFrom: 'Providus');
      expect(ok.ok, isTrue);
      expect(fundSaves, isEmpty);
      expect([for (final d in saves.single) d.amount]..sort(), [1000.0]);
    });

    test('picking a category is the way to say it was business spending',
        () async {
      await mapRules();
      await openSample();
      await c.changeCategory(row('r0'), 'cat_pay', remember: false);
      await c.changeCategory(row('r3'), 'cat_pay', remember: false);
      expect(row('r0').ownerPending, isFalse);
      expect(row('r0').categoryId, 'cat_pay');
      expect(c.canPost, isTrue);
      final r = await c.post(paidFrom: 'Providus');
      expect(r.ok, isTrue);
      expect(fundSaves, isEmpty);
      expect(saves.single.length, 4);
    });

    test('remembering a category for an owner transfer saves no payee rule',
        () async {
      await mapRules();
      await openSample();
      final ok = await c.changeCategory(row('r0'), 'cat_other', remember: true);
      expect(ok, isTrue);
      expect(row('r0').categoryId, 'cat_other');
      final saved = ImportRulesStore(box: rulesBox).load();
      expect(saved.payeeRules.length, 1);
      expect(saved.payeeRules.single.categoryId, 'cat_pay');
    });

    test('classified transfers save owner payments and no expenses', () async {
      await mapRules();
      await openSample();
      classifyBoth();
      expect(c.summary.ownerPendingRows, 0);
      expect(c.summary.ownerPaymentRows, 2);
      expect(c.summary.ownerPaymentTotal, 7000.0);
      expect(row('r0').categoryId, isNull);
      expect(c.canPost, isTrue);

      final r = await c.post(paidFrom: 'Providus');
      expect(r.ok, isTrue);
      expect(r.count, 4);
      expect(r.fundEntryCount, 2);
      expect(r.fundEntryTotal, 7000.0);
      expect(r.expenseCount, 2);

      expect(fundSaves.length, 2);
      final div = fundSaves.firstWhere((d) => d.kind == FundKind.dividend);
      expect(div.amount, 5000.0);
      expect(div.personId, 'p1');
      expect(div.accountId, 'acct_1');
      expect(div.note, startsWith('Bank import: '));
      final adv =
          fundSaves.firstWhere((d) => d.kind == FundKind.directorAdvance);
      expect(adv.amount, 2000.0);

      // Only the airtime and the bank charge became expenses.
      final expenses = saves.single;
      expect([for (final d in expenses) d.amount]..sort(), [50.0, 1000.0]);
      expect(expenses.any((d) => d.vendor == 'JANE DOE'), isFalse);

      // Nothing is counted twice: every debit on the statement landed in
      // exactly one place.
      final inExpenses = expenses.fold<double>(0, (s, d) => s + d.amount);
      final inFunds = fundSaves.fold<double>(0, (s, d) => s + d.amount);
      expect(inExpenses + inFunds, 8050.0);

      final b = c.batches.single;
      expect(b.fundEntryIds.length, 2);
      expect(b.expenseIds.length, 2);
      expect(b.total, 8050.0);
    });

    test('the same statement opened again shows them as already posted',
        () async {
      await mapRules();
      await openSample();
      classifyBoth();
      expect((await c.post(paidFrom: 'Providus')).ok, isTrue);

      await openSample();
      expect(c.summary.alreadyPostedRows, 4);
      expect(row('r0').alreadyPosted, isTrue);
      expect(row('r0').ownerPending, isFalse);
      expect(c.summary.ownerPendingRows, 0);
      expect(c.canPost, isFalse);
    });

    test('undoing the import voids the owner payments and frees the rows',
        () async {
      await mapRules();
      await openSample();
      classifyBoth();
      expect((await c.post(paidFrom: 'Providus')).ok, isTrue);
      final id = c.batches.single.id;

      final undo = await c.undoBatch(id);
      expect(undo.ok, isTrue);
      expect(undo.fundEntryCount, 2);
      expect(undo.count, 2);
      expect(fundVoided.toSet(), {'fnd_t1', 'fnd_t2'});

      await openSample();
      expect(c.summary.alreadyPostedRows, 0);
      expect(c.summary.ownerPendingRows, 2);
    });

    test('cash is refused for owner payments, and nothing is saved', () async {
      await mapRules();
      await openSample();
      classifyBoth();
      final r = await c.post(paidFrom: pettyCashPaidFrom);
      expect(r.ok, isFalse);
      expect(r.error, contains('bank account'));
      expect(saves, isEmpty);
      expect(fundSaves, isEmpty);
      expect(c.hasStatement, isTrue);
    });

    test('a bank account that cannot be told stops posting before any save',
        () async {
      await mapRules();
      await openSample();
      classifyBoth();
      final r = await c.post(paidFrom: 'Some other choice');
      expect(r.ok, isFalse);
      expect(r.error, contains('Bank accounts'));
      expect(saves, isEmpty);
      expect(fundSaves, isEmpty);
    });

    test('the owner payments are checked before anything is saved', () async {
      await mapRules();
      await openSample();
      classifyBoth();
      checkResult = (index: 1, message: 'Not enough is owed.');
      final r = await c.post(paidFrom: 'Providus');
      expect(r.ok, isFalse);
      expect(r.error, 'JANE DOE: Not enough is owed.');
      expect(saves, isEmpty);
      expect(fundSaves, isEmpty);
      expect(ledgerBox.keys.isEmpty, isTrue);
    });

    test('an owner payment that fails to save takes everything back',
        () async {
      await mapRules();
      await openSample();
      classifyBoth();
      failFundOnCall = 2;
      final r = await c.post(paidFrom: 'Providus');
      expect(r.ok, isFalse);
      expect(r.error, 'Test failure.');
      expect(fundDiscarded, ['fnd_t1']);
      expect(expenseDiscarded.length, 2);
      expect(live, isEmpty);
      expect(ledgerBox.keys.isEmpty, isTrue);
      expect(c.hasStatement, isTrue);
      expect(c.posting, isFalse);
    });

    test('classifying drops a petty cash mark, and a category drops the '
        'classification', () async {
      await mapRules();
      await openSample();
      c.setPettyCash(row('r0'), true);
      expect(row('r0').pettyCash, isTrue);
      c.setOwnerClass(
          row('r0'), const OwnerClass(kind: FundKind.drawings, personId: 'p1'));
      expect(row('r0').pettyCash, isFalse);
      expect(row('r0').ownerClass, isNotNull);
      expect(row('r0').selected, isTrue);

      await c.changeCategory(row('r0'), 'cat_pay', remember: false);
      expect(row('r0').ownerClass, isNull);
      expect(row('r0').categoryChanged, isTrue);
    });

    test('a classification can be taken off again', () async {
      await mapRules();
      await openSample();
      c.setOwnerClass(
          row('r0'), const OwnerClass(kind: FundKind.dividend, personId: 'p1'));
      expect(row('r0').ownerPending, isFalse);
      c.clearOwnerClass('r0');
      expect(row('r0').ownerPending, isTrue);
    });

    test('only a transfer to an owner can be classified', () async {
      await mapRules();
      await openSample();
      c.setOwnerClass(
          row('r2'), const OwnerClass(kind: FundKind.dividend, personId: 'p1'));
      expect(row('r2').ownerClass, isNull);
    });

    test('a personal account is left as it was', () async {
      await mapRules();
      await openSample(role: AccountRole.personal);
      expect(row('r0').ownerCandidate, isFalse);
      expect(row('r0').ownerPending, isFalse);
      expect(row('r0').selected, isFalse);
    });

    test('with the setting off they start unticked, and ticking one asks '
        'for a classification', () async {
      await mapRules(countOwner: false);
      await openSample();
      expect(row('r0').selected, isFalse);
      expect(row('r0').skipLabel, contains('not counted'));
      c.toggleRow('r0', true);
      expect(row('r0').ownerPending, isTrue);
      expect(row('r0').flagged, isTrue);
      expect(c.canPost, isFalse);
    });
  });
}
