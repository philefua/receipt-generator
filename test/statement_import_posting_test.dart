import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:receipt_generator/features/finance/expense_repository.dart';
import 'package:receipt_generator/features/statement_import/bank_profile.dart';
import 'package:receipt_generator/features/statement_import/import_batch.dart';
import 'package:receipt_generator/features/statement_import/import_ledger.dart';
import 'package:receipt_generator/features/statement_import/import_review.dart';
import 'package:receipt_generator/features/statement_import/import_review_controller.dart';
import 'package:receipt_generator/features/statement_import/import_rules_store.dart';
import 'package:receipt_generator/features/statement_import/rules/category_type.dart';
import 'package:receipt_generator/features/statement_import/rules/import_rules.dart';
import 'package:receipt_generator/features/statement_import/statement_classifier.dart';
import 'package:receipt_generator/features/statement_import/statement_loader.dart';
import 'package:receipt_generator/features/statement_import/statement_parser.dart';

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

ReviewBuild _build(
  ParseResult p, {
  Set<int> posted = const {},
  Map<String, bool> ticks = const {},
}) {
  const rules = ImportRules();
  final c = classifyStatement(
    p,
    options: ClassifyOptions(
      skipPatterns: rules.skipPatterns,
      ownerNames: rules.myNames,
    ),
  );
  return buildReview(
    parsed: p,
    classification: c,
    rules: rules,
    role: AccountRole.business,
    selectionOverrides: ticks,
    alreadyPosted: posted,
  );
}

ReviewRow _row(ReviewBuild b, String id) =>
    b.rows.firstWhere((r) => r.id == id);

void main() {
  group('ImportLedger', () {
    late Directory dir;
    late Box<dynamic> box;
    late Set<String> live;
    late ImportLedger ledger;

    setUp(() async {
      dir = Directory.systemTemp.createTempSync('i5_ledger_');
      Hive.init(dir.path);
      box = await Hive.openBox<dynamic>('ledger_test');
      live = <String>{};
      ledger = ImportLedger(box: box, isLive: live.contains);
    });

    tearDown(() async {
      if (box.isOpen) await box.close();
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
    });

    test('a row always gets the same key, and different rows differ', () {
      final p = _parse();
      final a = p.transactions[0];
      final b = p.transactions[2];
      expect(ImportLedger.fingerprintKey(_account, a),
          ImportLedger.fingerprintKey(_account, a));
      expect(ImportLedger.fingerprintKey(_account, a),
          isNot(ImportLedger.fingerprintKey(_account, b)));
      expect(ImportLedger.fingerprintKey(_account, a), startsWith('fp:'));
      expect(ImportLedger.fingerprintKey('another account', a),
          isNot(ImportLedger.fingerprintKey(_account, a)));
    });

    test('a posted row is found while its expense is live, and freed by voiding',
        () async {
      final p = _parse();
      final t = p.transactions[0];
      expect(ledger.postedIndexes(_account, p.transactions), isEmpty);

      live.add('exp_1');
      expect(await ledger.record(_account, [MapEntry(t, 'exp_1')]), isTrue);
      expect(ledger.postedIndexes(_account, p.transactions), equals({0}));

      live.clear(); // voided or deleted
      expect(ledger.postedIndexes(_account, p.transactions), isEmpty);
    });

    test('an account name with unusual characters still works', () async {
      final p = _parse();
      final t = p.transactions[0];
      const odd = 'Ada\u2019s \u20A6 account';
      live.add('exp_9');
      expect(await ledger.record(odd, [MapEntry(t, 'exp_9')]), isTrue);
      expect(ledger.postedIndexes(odd, [t]), equals({0}));
      await ledger.rememberPaidFrom(odd, 'Bank transfer');
      expect(ledger.lastPaidFrom(odd), 'Bank transfer');
      expect(ledger.lastPaidFrom('some other account'), isNull);
    });

    test('batches are kept newest first, can be marked undone, and damaged '
        'records are skipped', () async {
      final older = ImportBatch(
        id: 'b_1',
        postedAt: DateTime(2026, 11, 1, 9),
        fileName: 'old.xlsx',
        accountKey: _account,
        expenseIds: const ['e1', 'e2'],
        total: 150.5,
      );
      final newer = ImportBatch(
        id: 'b_2',
        postedAt: DateTime(2026, 11, 20, 9),
        fileName: 'new.xlsx',
        accountKey: _account,
        expenseIds: const ['e3'],
        total: 10,
      );
      expect(await ledger.recordBatch(older), isTrue);
      expect(await ledger.recordBatch(newer), isTrue);
      await box.put('batch:broken', 'not json at all');
      await box.put('batch:wrongtype', 42);

      var list = ledger.batches();
      expect([for (final b in list) b.id], ['b_2', 'b_1']);
      expect(list.last.expenseIds, ['e1', 'e2']);
      expect(list.last.total, 150.5);

      expect(await ledger.markBatchUndone('b_1', DateTime(2026, 11, 25)), isTrue);
      list = ledger.batches();
      expect(list.last.undone, isTrue);
      expect(list.first.undone, isFalse);
      expect(await ledger.markBatchUndone('b_missing', DateTime(2026, 11, 25)),
          isFalse);
    });

    test('with no storage nothing is found and saving says so', () async {
      final none = ImportLedger();
      final p = _parse();
      expect(none.isAvailable, isFalse);
      expect(none.batches(), isEmpty);
      expect(none.postedIndexes(_account, p.transactions), isEmpty);
      expect(await none.record(_account, [MapEntry(p.transactions[0], 'x')]),
          isFalse);
    });
  });

  group('buildReview with rows posted before', () {
    test('a posted row starts unticked and is not flagged', () {
      final b = _build(_parse(), posted: {0});
      final r0 = _row(b, 'r0');
      expect(r0.alreadyPosted, isTrue);
      expect(r0.selected, isFalse);
      expect(r0.skipLabel, 'Already posted');
      expect(r0.flagged, isFalse);
      expect(r0.txnIndexes, equals([0]));
      // The charges follow the transfer they belong to.
      expect(_row(b, 'gadj:0').selected, isFalse);
      expect(_row(b, 'gadj:0').txnIndexes, equals([1]));
    });

    test('posted charges are labelled as posted', () {
      final b = _build(_parse(), posted: {0, 1});
      expect(_row(b, 'gadj:0').alreadyPosted, isTrue);
      expect(_row(b, 'gadj:0').skipLabel, 'Already posted');
      expect(summarizeReview(b).alreadyPostedRows, 2);
    });

    test('ticking a posted row again flags it, so it cannot be posted twice',
        () {
      final b = _build(_parse(), posted: {0}, ticks: {'r0': true});
      final r0 = _row(b, 'r0');
      expect(r0.selected, isTrue);
      expect(r0.flagged, isTrue);
      expect(r0.flagReason, contains('Already posted'));
    });

    test('the note saved with an expense is short and says where it came from',
        () {
      final b = _build(_parse());
      expect(expenseDescriptionFor(_row(b, 'gadj:0')),
          'Bank import: Bank charges: On JANE DOE');
      expect(expenseDescriptionFor(_row(b, 'r0')), startsWith('Bank import: '));

      final long = ReviewRow(
        id: 'r9',
        type: ReviewRowType.spending,
        date: DateTime(2026, 11, 29),
        title: 'X',
        bankText: List.filled(500, 'a').join(),
        amount: 1,
        sourceRow: 2,
        selected: true,
      );
      expect(expenseDescriptionFor(long).length, 200);
    });
  });

  group('ImportReviewController posting', () {
    late Directory dir;
    late Box<dynamic> rulesBox;
    late Box<dynamic> ledgerBox;
    late Set<String> live;
    late List<List<ExpenseDraft>> saves;
    late List<String> paidFroms;
    late bool failNext;
    late bool failVoid;
    late List<String> voided;
    late List<String> voidReasons;
    late ImportReviewController c;

    setUp(() async {
      dir = Directory.systemTemp.createTempSync('i5_post_');
      Hive.init(dir.path);
      rulesBox = await Hive.openBox<dynamic>('post_rules_test');
      ledgerBox = await Hive.openBox<dynamic>('post_ledger_test');
      live = <String>{};
      saves = [];
      paidFroms = [];
      failNext = false;
      failVoid = false;
      voided = [];
      voidReasons = [];
      c = ImportReviewController(
        store: ImportRulesStore(box: rulesBox),
        usableCategoryIds: () => null,
        loadProfiles: () async => _profiles(),
        ledger: ImportLedger(box: ledgerBox, isLive: live.contains),
        saveExpenses: (drafts, paidFrom) async {
          if (failNext) {
            return const ExpenseBatchResult.failed(
                'Nothing was posted. Test failure.');
          }
          saves.add(drafts);
          paidFroms.add(paidFrom);
          final ids = [
            for (var i = 0; i < drafts.length; i++) 'exp_${saves.length}_$i',
          ];
          live.addAll(ids);
          return ExpenseBatchResult.saved(ids);
        },
        voidExpenses: (ids, reason) async {
          if (failVoid) throw StateError('test failure');
          var n = 0;
          for (final id in ids) {
            if (live.remove(id)) {
              voided.add(id);
              n++;
            }
          }
          voidReasons.add(reason);
          return n;
        },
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

    /// Maps the categories the sample needs, so no row is flagged.
    Future<void> mapRules() async {
      await ImportRulesStore(box: rulesBox).save(
        const ImportRules()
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

    test('rows flagged only for a guessed category may be posted', () async {
      await openSample();
      final s = c.summary;
      expect(s.flaggedRows, 3);
      expect(s.softFlaggedRows, 3);
      expect(s.blockingRows, 0);
      expect(c.canPost, isTrue);
      expect(c.postBlocker, isNull);

      final r = await c.post(paidFrom: 'Bank transfer');
      expect(r.ok, isTrue);
      expect(r.count, 3);
      expect(saves.single.length, 3);
      for (final d in saves.single) {
        expect(d.categoryId, ImportRules.defaultFallbackCategoryId);
      }
    });

    test('a ticked row with no category at all blocks posting', () async {
      final none = ImportReviewController(
        store: ImportRulesStore(box: rulesBox),
        usableCategoryIds: () => <String>{},
        loadProfiles: () async => _profiles(),
        ledger: ImportLedger(box: ledgerBox, isLive: live.contains),
        saveExpenses: (drafts, paidFrom) async {
          saves.add(drafts);
          return const ExpenseBatchResult.failed('should not be called');
        },
      );
      addTearDown(none.dispose);
      final parsed = await none.readFile('sample.csv', _csv(_rows));
      await none.open(
        fileName: 'sample.csv',
        parsed: parsed,
        accountKey: _account,
        role: AccountRole.business,
        saveRole: false,
      );
      expect(none.summary.blockingRows, 3);
      expect(none.canPost, isFalse);
      expect(none.postBlocker, contains('no category'));
      final r = await none.post(paidFrom: 'Bank transfer');
      expect(r.ok, isFalse);
      expect(saves, isEmpty);
      expect(none.hasStatement, isTrue);
    });

    test('ticking an already posted row again blocks posting', () async {
      await mapRules();
      await openSample();
      expect((await c.post(paidFrom: 'Bank transfer')).ok, isTrue);

      await openSample();
      c.toggleRow('r0', true);
      expect(c.summary.blockingRows, 1);
      expect(c.canPost, isFalse);
      expect(c.postBlocker, contains('already posted'));
      final r = await c.post(paidFrom: 'Bank transfer');
      expect(r.ok, isFalse);
      expect(saves.length, 1);
    });

    test('a posted import is kept as a batch and can be undone', () async {
      await mapRules();
      await openSample();
      expect(c.batches, isEmpty);
      expect((await c.post(paidFrom: 'Bank transfer')).ok, isTrue);

      final batches = c.batches;
      expect(batches.length, 1);
      final b = batches.single;
      expect(b.fileName, 'sample.csv');
      expect(b.expenseIds.length, 3);
      expect(b.total, 6050.0);
      expect(b.undone, isFalse);

      final undo = await c.undoBatch(b.id);
      expect(undo.ok, isTrue);
      expect(undo.count, 3);
      expect(voided.toSet(), b.expenseIds.toSet());
      expect(voidReasons.single, contains('sample.csv'));
      expect(c.batches.single.undone, isTrue);

      // Its rows can be imported again.
      await openSample();
      expect(c.summary.alreadyPostedRows, 0);
      expect(c.summary.selectedRows, 3);

      // And it cannot be undone twice.
      final again = await c.undoBatch(b.id);
      expect(again.ok, isFalse);
      expect(again.error, contains('already undone'));
    });

    test('an undo that fails part-way can be finished by tapping Undo again',
        () async {
      await mapRules();
      await openSample();
      expect((await c.post(paidFrom: 'Bank transfer')).ok, isTrue);
      final id = c.batches.single.id;

      failVoid = true;
      final bad = await c.undoBatch(id);
      expect(bad.ok, isFalse);
      expect(c.batches.single.undone, isFalse);

      failVoid = false;
      final good = await c.undoBatch(id);
      expect(good.ok, isTrue);
      expect(c.batches.single.undone, isTrue);
    });

    test('an unknown import cannot be undone', () async {
      final r = await c.undoBatch('b_nope');
      expect(r.ok, isFalse);
      expect(voided, isEmpty);
    });

    test('nothing ticked means nothing to post', () async {
      await openSample(role: AccountRole.personal);
      expect(c.summary.selectedRows, 0);
      expect(c.canPost, isFalse);
      expect(c.postBlocker, 'Tick the rows you want to post.');
    });

    test('posting saves the ticked rows, remembers them and closes', () async {
      await mapRules();
      await openSample();
      expect(c.summary.flaggedRows, 0);
      expect(c.canPost, isTrue);

      final r = await c.post(paidFrom: 'Bank transfer');
      expect(r.ok, isTrue);
      expect(r.count, 3);
      expect(r.total, 6050.0);
      expect(r.historySaved, isTrue);

      expect(saves.length, 1);
      expect(paidFroms.single, 'Bank transfer');
      final drafts = saves.single;
      expect(drafts.length, 3);

      final pay = drafts.firstWhere((d) => d.categoryId == 'cat_pay');
      expect(pay.amount, 5000.0);
      expect(pay.vendor, 'JANE DOE');
      expect(pay.date.day, 29);
      expect(pay.description, startsWith('Bank import: '));

      final air = drafts.firstWhere((d) => d.categoryId == 'cat_air');
      expect(air.amount, 1000.0);

      final bank = drafts.firstWhere((d) => d.categoryId == 'cat_bank');
      expect(bank.amount, 50.0);
      expect(bank.vendor, isNull);

      expect(c.hasStatement, isFalse);
      expect(ImportLedger(box: ledgerBox).lastPaidFrom(_account),
          'Bank transfer');
    });

    test('the same statement opened again shows its rows as already posted',
        () async {
      await mapRules();
      await openSample();
      expect((await c.post(paidFrom: 'Bank transfer')).ok, isTrue);

      await openSample();
      final s = c.summary;
      expect(s.alreadyPostedRows, 3);
      expect(s.selectedRows, 0);
      expect(s.flaggedRows, 0);
      expect(c.canPost, isFalse);
      expect(c.postBlocker, 'Tick the rows you want to post.');
      expect(c.rememberedPaidFrom, 'Bank transfer');
    });

    test('voiding the earlier expenses frees the rows to be imported again',
        () async {
      await mapRules();
      await openSample();
      expect((await c.post(paidFrom: 'Bank transfer')).ok, isTrue);

      live.clear();
      await openSample();
      expect(c.summary.alreadyPostedRows, 0);
      expect(c.summary.selectedRows, 3);
    });

    test('a failed save posts nothing and keeps the review open', () async {
      await mapRules();
      await openSample();
      failNext = true;
      final r = await c.post(paidFrom: 'Bank transfer');
      expect(r.ok, isFalse);
      expect(r.error, contains('Nothing was posted'));
      expect(c.hasStatement, isTrue);
      expect(c.posting, isFalse);
      expect(ledgerBox.keys.isEmpty, isTrue);
    });

    test('a history that cannot be saved is reported, not hidden', () async {
      await mapRules();
      await openSample();
      await ledgerBox.close();
      final r = await c.post(paidFrom: 'Bank transfer');
      expect(r.ok, isTrue);
      expect(r.historySaved, isFalse);
      expect(saves.length, 1);
    });
  });

}
