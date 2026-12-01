import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:receipt_generator/features/finance/expense_repository.dart';
import 'package:receipt_generator/features/finance/petty_cash_math.dart';
import 'package:receipt_generator/features/finance/petty_cash_repository.dart';
import 'package:receipt_generator/features/statement_import/bank_profile.dart';
import 'package:receipt_generator/features/statement_import/import_batch.dart';
import 'package:receipt_generator/features/statement_import/import_ledger.dart';
import 'package:receipt_generator/features/statement_import/import_review.dart';
import 'package:receipt_generator/features/statement_import/import_review_controller.dart';
import 'package:receipt_generator/features/statement_import/import_rules_store.dart';
import 'package:receipt_generator/features/statement_import/rules/import_rules.dart';
import 'package:receipt_generator/features/statement_import/split_parts.dart';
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
  Set<String> pettyCash = const {},
  Set<int> posted = const {},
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
    pettyCashRows: pettyCash,
    alreadyPosted: posted,
  );
}

ReviewRow _jane(ReviewBuild b) =>
    b.rows.firstWhere((r) => r.title.contains('JANE'));

void main() {
  group('review rows marked as a cash withdrawal', () {
    test('a marked row has no category, no flag and no expense to make', () {
      final p = _parse();
      final plain = _jane(_build(p));
      expect(plain.pettyCash, isFalse);

      final b = _build(p, pettyCash: {plain.id});
      final r = _jane(b);
      expect(r.pettyCash, isTrue);
      expect(r.selected, isTrue);
      expect(r.categoryId, isNull);
      expect(r.flagged, isFalse);
      expect(r.split, isNull);
    });

    test('the summary counts them apart and they never block posting', () {
      final p = _parse();
      final id = _jane(_build(p)).id;
      final s = summarizeReview(_build(p, pettyCash: {id}));
      expect(s.pettyCashRows, 1);
      expect(s.pettyCashTotal, 5000);
      expect(s.blockingRows, 0);
    });

    test('they form a group of their own, ahead of the categories', () {
      final p = _parse();
      final id = _jane(_build(p)).id;
      final b = _build(p, pettyCash: {id});
      final groups = groupRows(b.rows, (c) => c ?? 'No category');
      expect(groups.first.isPettyCashGroup, isTrue);
      expect(groups.first.name, 'Cash withdrawals (petty cash)');
      expect(groups.first.rows.single.id, id);
      expect(groups.skip(1).any((g) => g.isPettyCashGroup), isFalse);
    });

    test('a row posted before cannot be marked in the review', () {
      final p = _parse();
      final first = _jane(_build(p));
      final posted = {...first.txnIndexes};
      final b = _build(p, pettyCash: {first.id}, posted: posted);
      final r = _jane(b);
      expect(r.alreadyPosted, isTrue);
      expect(r.pettyCash, isFalse);
    });

    test('the mark survives withFlag', () {
      final p = _parse();
      final r = _jane(_build(p, pettyCash: {_jane(_build(p)).id}));
      expect(r.withFlag('x').pettyCash, isTrue);
    });
  });

  group('batch record', () {
    test('keeps the petty cash ids, and older batches read as none', () {
      final b = ImportBatch(
        id: 'b_1',
        postedAt: DateTime(2026, 11, 29, 12),
        fileName: 'f.xlsx',
        accountKey: 'k',
        expenseIds: const ['exp_1'],
        pettyCashIds: const ['pc_1', 'pc_2'],
        total: 10,
      );
      final back = ImportBatch.tryParse(b.toJsonString())!;
      expect(back.pettyCashIds, ['pc_1', 'pc_2']);
      expect(back.markUndone(DateTime(2026, 11, 30)).pettyCashIds,
          ['pc_1', 'pc_2']);

      final old = ImportBatch.tryParse(jsonEncode({
        'id': 'b_0',
        'postedAt': DateTime(2026, 11, 1).toIso8601String(),
        'expenseIds': ['exp_9'],
        'total': 5,
      }))!;
      expect(old.pettyCashIds, isEmpty);
    });
  });

  group('ledger', () {
    test('a pc_ id counts as posted until the top-up is voided', () async {
      final dir = Directory.systemTemp.createTempSync('pc_ledger_');
      Hive.init(dir.path);
      final box = await Hive.openBox<dynamic>('pc_ledger_test');
      final live = <String>{'pc_1'};
      final ledger = ImportLedger(box: box, isLive: live.contains);
      final p = _parse();
      final t = p.transactions.firstWhere((t) => t.isDebit);

      expect(await ledger.record(_account, [MapEntry(t, 'pc_1')]), isTrue);
      expect(ledger.postedIndexes(_account, [t]), {t.index});

      live.remove('pc_1'); // voided
      expect(ledger.postedIndexes(_account, [t]), isEmpty);

      await box.close();
      await dir.delete(recursive: true);
    });

    test('the real check reads the petty cash repository', () {
      // Nothing is open here, so the id is not live; the point is that a
      // pc_ id goes to the petty cash store and does not throw.
      expect(PettyCashRepository.instance.isLive('pc_nope'), isFalse);
    });
  });

  group('ImportReviewController with a cash withdrawal', () {
    late Directory dir;
    late Box<dynamic> rulesBox;
    late Box<dynamic> ledgerBox;
    late Set<String> live;
    late List<List<ExpenseDraft>> expenseSaves;
    late List<List<TopUpDraft>> topUpSaves;
    late List<String> discardedExpenses;
    late List<String> discardedTopUps;
    late List<String> voidedTopUps;
    late List<String> topUpVoidReasons;
    late bool failTopUps;
    late ImportReviewController c;

    setUp(() async {
      dir = Directory.systemTemp.createTempSync('pc_post_');
      Hive.init(dir.path);
      rulesBox = await Hive.openBox<dynamic>('pc_rules_test');
      ledgerBox = await Hive.openBox<dynamic>('pc_ledger_test2');
      live = <String>{};
      expenseSaves = [];
      topUpSaves = [];
      discardedExpenses = [];
      discardedTopUps = [];
      voidedTopUps = [];
      topUpVoidReasons = [];
      failTopUps = false;
      c = ImportReviewController(
        store: ImportRulesStore(box: rulesBox),
        usableCategoryIds: () => null,
        loadProfiles: () async => _profiles(),
        ledger: ImportLedger(box: ledgerBox, isLive: live.contains),
        saveExpenses: (drafts, paidFrom) async {
          expenseSaves.add(drafts);
          final ids = [
            for (var i = 0; i < drafts.length; i++)
              'exp_${expenseSaves.length}_$i',
          ];
          live.addAll(ids);
          return ExpenseBatchResult.saved(ids);
        },
        discardExpenses: (ids) async {
          discardedExpenses.addAll(ids);
          live.removeAll(ids);
          return true;
        },
        voidExpenses: (ids, reason) async {
          var n = 0;
          for (final id in ids) {
            if (live.remove(id)) n++;
          }
          return n;
        },
        saveTopUps: (drafts) async {
          if (failTopUps) {
            return const TopUpBatchResult.failed('Test failure.');
          }
          topUpSaves.add(drafts);
          final ids = [
            for (var i = 0; i < drafts.length; i++)
              'pc_${topUpSaves.length}_$i',
          ];
          live.addAll(ids);
          return TopUpBatchResult.saved(ids);
        },
        voidTopUps: (ids, reason) async {
          var n = 0;
          for (final id in ids) {
            if (live.remove(id)) {
              voidedTopUps.add(id);
              n++;
            }
          }
          topUpVoidReasons.add(reason);
          return n;
        },
        discardTopUps: (ids) async {
          discardedTopUps.addAll(ids);
          live.removeAll(ids);
          return true;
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

    Future<void> openSample() async {
      final parsed = await c.readFile('sample.csv', _csv(_rows));
      await c.open(
        fileName: 'sample.csv',
        parsed: parsed,
        accountKey: _account,
        role: AccountRole.business,
        saveRole: true,
      );
    }

    ReviewRow jane() => c.review.rows.firstWhere((r) => r.title.contains('JANE'));

    test('posting makes a top-up and no expense for the marked row', () async {
      await openSample();
      final before = c.summary.selectedRows;
      c.setPettyCash(jane(), true);
      expect(c.summary.pettyCashRows, 1);
      expect(c.canPost, isTrue);

      final r = await c.post(paidFrom: 'Bank transfer');
      expect(r.ok, isTrue);
      expect(r.count, before);
      expect(r.topUpCount, 1);

      final draft = topUpSaves.single.single;
      expect(draft.amount, 5000);
      expect(draft.source, PettyCashSource.bankWithdrawal);
      expect(draft.fromImport, isTrue);
      expect(draft.date, DateTime(2026, 11, 29));
      expect(draft.note, startsWith('Bank import: '));

      // The other ticked rows are still expenses; the withdrawal is not.
      final saved = expenseSaves.single;
      expect(saved.length, before - 1);
      expect(saved.any((d) => d.amount == 5000), isFalse);
    });

    test('only a withdrawal ticked: no expense is saved at all', () async {
      await openSample();
      for (final r in c.review.rows) {
        c.toggleRow(r.id, false);
      }
      c.setPettyCash(jane(), true);
      final r = await c.post(paidFrom: 'Bank transfer');
      expect(r.ok, isTrue);
      expect(r.count, 1);
      expect(r.expenseCount, 0);
      expect(r.topUpCount, 1);
      expect(expenseSaves, isEmpty);
    });

    test('the ledger remembers the row, so the statement shows it as posted',
        () async {
      await openSample();
      c.setPettyCash(jane(), true);
      expect((await c.post(paidFrom: 'Bank transfer')).ok, isTrue);

      await openSample();
      final again = jane();
      expect(again.alreadyPosted, isTrue);
      expect(again.selected, isFalse);
      expect(again.pettyCash, isFalse);

      // Marking an already posted row does nothing.
      c.setPettyCash(again, true);
      expect(jane().pettyCash, isFalse);
    });

    test('the batch keeps the top-up id and undo voids it', () async {
      await openSample();
      c.setPettyCash(jane(), true);
      await c.post(paidFrom: 'Bank transfer');

      final batch = c.batches.single;
      expect(batch.pettyCashIds, ['pc_1_0']);

      final undo = await c.undoBatch(batch.id);
      expect(undo.ok, isTrue);
      expect(undo.topUpCount, 1);
      expect(voidedTopUps, ['pc_1_0']);
      expect(topUpVoidReasons.single, startsWith('Statement import undone'));

      // The row is free to import again.
      await openSample();
      expect(jane().alreadyPosted, isFalse);
      expect(c.batches.single.undone, isTrue);
    });

    test('voiding the top-up by hand frees the row too', () async {
      await openSample();
      c.setPettyCash(jane(), true);
      await c.post(paidFrom: 'Bank transfer');
      live.remove('pc_1_0'); // voided from the petty cash history
      await openSample();
      expect(jane().alreadyPosted, isFalse);
    });

    test('splitting a marked row takes the mark off, and the reverse', () async {
      await openSample();
      c.setPettyCash(jane(), true);
      expect(jane().pettyCash, isTrue);

      final row = jane();
      c.setSplit(
        row,
        const RowSplit(parts: [SplitPart.expense('cat_x', 500000)]),
      );
      expect(jane().pettyCash, isFalse);
      expect(jane().split, isNotNull);

      c.setPettyCash(jane(), true);
      expect(jane().split, isNull);
      expect(jane().pettyCash, isTrue);

      c.setPettyCash(jane(), false);
      expect(jane().pettyCash, isFalse);
    });

    test('a top-up that cannot be saved takes the expenses back', () async {
      await openSample();
      c.setPettyCash(jane(), true);
      failTopUps = true;

      final r = await c.post(paidFrom: 'Bank transfer');
      expect(r.ok, isFalse);
      expect(discardedExpenses, isNotEmpty);
      expect(c.batches, isEmpty);

      // Nothing was remembered, so nothing shows as posted.
      await openSample();
      expect(c.review.rows.any((r) => r.alreadyPosted), isFalse);
    });
  });

  test('the shared ids never collide', () {
    expect(PettyCashRepository.idPrefix, 'pc_');
    expect(ImportLedger.loanRepaymentPrefix, 'lt_');
    expect(PettyCashRepository.idPrefix.startsWith('exp_'), isFalse);
  });
}
