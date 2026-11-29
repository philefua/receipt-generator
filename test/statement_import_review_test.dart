import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:receipt_generator/features/statement_import/bank_profile.dart';
import 'package:receipt_generator/features/statement_import/import_review.dart';
import 'package:receipt_generator/features/statement_import/import_review_controller.dart';
import 'package:receipt_generator/features/statement_import/import_rules_store.dart';
import 'package:receipt_generator/features/statement_import/raw_sheet.dart';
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
  ImportRules rules = const ImportRules(),
  AccountRole role = AccountRole.business,
  Set<String>? usable,
  Map<String, String> cats = const {},
  Map<String, bool> ticks = const {},
}) {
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
    role: role,
    usableCategoryIds: usable,
    categoryOverrides: cats,
    selectionOverrides: ticks,
  );
}

ReviewRow _row(ReviewBuild b, String id) =>
    b.rows.firstWhere((r) => r.id == id);

void main() {
  group('loadStatement', () {
    test('reads a CSV and finds the layout', () {
      final p = _parse();
      expect(p.profile.id, 'palmpay_xlsx');
      expect(p.transactions.length, 5);
    });

    test('PDF and old Excel files give a plain message', () {
      for (final name in ['a.pdf', 'a.xls', 'a.txt']) {
        expect(
          () => loadStatement(
              fileName: name, bytes: Uint8List(0), profiles: _profiles()),
          throwsA(isA<StatementReadException>()),
          reason: name,
        );
      }
    });

    test('an unknown layout is reported, not guessed', () {
      final bytes = _csv([
        ['Foo', 'Bar'],
        ['1', '2'],
      ]);
      expect(
        () => loadStatement(
            fileName: 'x.csv', bytes: bytes, profiles: _profiles()),
        throwsA(isA<StatementReadException>()),
      );
    });
  });

  group('buildReview', () {
    test('shows every debit, flags what has no category, leaves out money in',
        () {
      final b = _build(_parse());

      // 3 debits + 1 line of bank charges.
      expect(b.rows.length, 4);
      expect(b.leftOut.length, 1);
      expect(b.leftOut.single.reason, 'Money in');
      expect(b.leftOut.single.amount, 2000.0);

      final sendTo = _row(b, 'r0');
      expect(sendTo.title, 'JANE DOE');
      expect(sendTo.amount, 5000.0);
      expect(sendTo.selected, isTrue);
      expect(sendTo.flagged, isTrue);
      expect(sendTo.categoryId, ImportRules.defaultFallbackCategoryId);

      final airtime = _row(b, 'r2');
      expect(airtime.flagReason, startsWith('Airtime / data'));

      final savings = _row(b, 'r3');
      expect(savings.selected, isFalse);
      expect(savings.skipLabel, isNotNull);
      expect(savings.flagged, isFalse);

      final charges = _row(b, 'gadj:0');
      expect(charges.amount, 50.0);
      expect(charges.subtitle, 'On JANE DOE');
      expect(charges.selected, isTrue);
      expect(charges.flagged, isTrue);

      final s = summarizeReview(b);
      expect(s.totalRows, 4);
      expect(s.selectedRows, 3);
      expect(s.skippedRows, 1);
      expect(s.flaggedRows, 3);
      expect(s.leftOutRows, 1);
      expect(s.selectedTotal, 6050.0);
    });

    test('mapped types and saved payees leave nothing flagged', () {
      final rules = const ImportRules()
          .withTypeMapping(CategoryType.airtimeData, 'cat_air')
          .withTypeMapping(CategoryType.bankCharges, 'cat_bank')
          .withPayeeRule('JANE DOE', 'cat_pay');
      final b = _build(_parse(), rules: rules);

      expect(_row(b, 'r0').categoryId, 'cat_pay');
      expect(_row(b, 'r2').categoryId, 'cat_air');
      expect(_row(b, 'gadj:0').categoryId, 'cat_bank');
      expect(summarizeReview(b).flaggedRows, 0);
    });

    test('a personal account starts every row unticked', () {
      final b = _build(_parse(), role: AccountRole.personal);
      final s = summarizeReview(b);
      expect(s.selectedRows, 0);
      expect(s.flaggedRows, 0);
      expect(_row(b, 'gadj:0').selected, isFalse);
      expect(_row(b, 'r0').skipLabel, 'Personal account');
    });

    test('the user\'s category and ticks survive a rebuild', () {
      final b = _build(
        _parse(),
        cats: {'r0': 'cat_x'},
        ticks: {'r3': true},
      );
      final r0 = _row(b, 'r0');
      expect(r0.categoryId, 'cat_x');
      expect(r0.categoryChanged, isTrue);
      expect(r0.flagged, isFalse);

      final r3 = _row(b, 'r3');
      expect(r3.selected, isTrue);
      expect(r3.flagged, isTrue);
      expect(summarizeReview(b).selectedRows, 4);
    });

    test('a category that cannot be used is not suggested', () {
      final rules =
          const ImportRules().withTypeMapping(CategoryType.airtimeData, 'cat_air');
      final b = _build(_parse(), rules: rules, usable: {'cat_air'});
      expect(_row(b, 'r2').categoryId, 'cat_air');
      expect(_row(b, 'r0').categoryId, isNull);
      expect(_row(b, 'r0').flagReason, contains('Choose one'));
    });

    test('groups are sorted by name with "no category" last', () {
      final rules =
          const ImportRules().withTypeMapping(CategoryType.airtimeData, 'cat_air');
      final b = _build(_parse(), rules: rules, usable: {'cat_air'});
      final groups = groupRows(b.rows, (id) => id ?? 'No category');
      expect(groups.length, 2);
      expect(groups.first.categoryId, 'cat_air');
      expect(groups.last.categoryId, isNull);
    });
  });

  group('ImportReviewController', () {
    late Directory dir;
    late Box<dynamic> box;
    late ImportReviewController c;

    setUp(() async {
      dir = Directory.systemTemp.createTempSync('i4_review_');
      Hive.init(dir.path);
      box = await Hive.openBox<dynamic>('review_rules_test');
      c = ImportReviewController(
        store: ImportRulesStore(box: box),
        usableCategoryIds: () => null,
        loadProfiles: () async => _profiles(),
      );
    });

    tearDown(() async {
      c.dispose();
      await box.close();
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
    });

    Future<void> openSample({AccountRole role = AccountRole.business}) async {
      final parsed = await c.readFile('sample.csv', _csv(_rows));
      final saved = await c.open(
        fileName: 'sample.csv',
        parsed: parsed,
        accountKey: 'profile:palmpay_xlsx:',
        role: role,
        saveRole: true,
      );
      expect(saved, isTrue);
    }

    test('opening saves only the account role', () async {
      await openSample();
      expect(c.hasStatement, isTrue);
      expect(c.review.rows.length, 4);
      expect(c.summary.selectedRows, 3);
      final saved = ImportRulesStore(box: box).load();
      expect(saved.roleFor('profile:palmpay_xlsx:'), AccountRole.business);
      expect(saved.payeeRules, isEmpty);
    });

    test('changing a category with remember saves a payee rule', () async {
      await openSample();
      final row = c.review.rows.firstWhere((r) => r.id == 'r0');
      final ok = await c.changeCategory(row, 'cat_pay', remember: true);
      expect(ok, isTrue);
      expect(c.review.rows.firstWhere((r) => r.id == 'r0').categoryId, 'cat_pay');
      expect(ImportRulesStore(box: box).load().payeeRules.length, 1);
    });

    test('changing a category without remember keeps it to this import',
        () async {
      await openSample();
      final row = c.review.rows.firstWhere((r) => r.id == 'r0');
      await c.changeCategory(row, 'cat_pay', remember: false);
      expect(c.review.rows.firstWhere((r) => r.id == 'r0').categoryId, 'cat_pay');
      expect(ImportRulesStore(box: box).load().payeeRules, isEmpty);
    });

    test('marking a payee as mine saves the name and re-reads the rows',
        () async {
      await openSample();
      final ok = await c.markPayeeMine('JANE DOE');
      expect(ok, isTrue);
      final row = c.review.rows.firstWhere((r) => r.id == 'r0');
      expect(row.ownerTransfer, isTrue);
      expect(ImportRulesStore(box: box).load().myNames, ['JANE DOE']);
    });

    test('the flagged filter shows only flagged rows', () async {
      await openSample();
      c.setFlaggedOnly(true);
      expect(c.visibleRows.length, 3);
      expect(c.visibleRows.every((r) => r.flagged), isTrue);
    });

    test('ticks can be changed and reset', () async {
      await openSample();
      // Unticking the transfer also unticks its bank charges, which follow it.
      c.toggleRow('r0', false);
      expect(c.summary.selectedRows, 1);
      c.resetTicks();
      expect(c.summary.selectedRows, 3);
    });
  });
}
