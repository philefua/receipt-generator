import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:receipt_generator/features/finance/backup_service.dart';
import 'package:receipt_generator/features/finance/finance_boxes.dart';
import 'package:receipt_generator/features/statement_import/import_rules_store.dart';
import 'package:receipt_generator/features/statement_import/rules/category_type.dart';
import 'package:receipt_generator/features/statement_import/rules/import_rules.dart';

void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('rules_store_test_');
    BackupService.directoryOverride = dir;
    Hive.init(dir.path);
  });

  tearDown(() async {
    await Hive.close();
    BackupService.directoryOverride = null;
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
  });

  ImportRules sample() => const ImportRules()
      .withTypeMapping(CategoryType.wages, 'seed_op_wages')
      .withPayeeRule('JANE DOE', 'seed_direct_paper')
      .copyWith(myNames: ['AIJENOMWEHI PHIL EFUA']);

  test('first load gives the defaults without a problem', () async {
    await Hive.openBox<dynamic>(FinanceBoxes.importRulesBox);
    final store = ImportRulesStore();
    final rules = store.load();
    expect(rules.typeMap, isEmpty);
    expect(rules.skipPatterns, ImportRules.defaultSkipPatterns);
    expect(store.loadProblem, isNull);
  });

  test('saved rules are still there after the box is closed and reopened', () async {
    await Hive.openBox<dynamic>(FinanceBoxes.importRulesBox);
    expect(await ImportRulesStore().save(sample()), isTrue);

    await Hive.close();
    Hive.init(dir.path);
    await Hive.openBox<dynamic>(FinanceBoxes.importRulesBox);

    final back = ImportRulesStore().load();
    expect(back.typeMap[CategoryType.wages], 'seed_op_wages');
    expect(back.payeeRuleFor('doe jane')!.categoryId, 'seed_direct_paper');
    expect(back.myNames, ['AIJENOMWEHI PHIL EFUA']);
  });

  test('with the box closed, load gives defaults and says why, save returns false', () async {
    final store = ImportRulesStore();
    expect(store.load().typeMap, isEmpty);
    expect(store.loadProblem, isNotNull);
    expect(await store.save(sample()), isFalse);
  });

  test('unreadable stored text gives defaults, a warning, and is kept aside on save', () async {
    final box = await Hive.openBox<dynamic>(FinanceBoxes.importRulesBox);
    await box.put(ImportRulesStore.rulesKey, '{ this is damaged');

    final store = ImportRulesStore();
    expect(store.load().typeMap, isEmpty);
    expect(store.loadProblem, isNotNull);

    await store.save(sample());
    expect(box.get(ImportRulesStore.unreadableKey), '{ this is damaged');
    expect(store.load().typeMap[CategoryType.wages], 'seed_op_wages');
    expect(store.loadProblem, isNull);
  });

  test('a value that is not text is reported, not crashed on', () async {
    final box = await Hive.openBox<dynamic>(FinanceBoxes.importRulesBox);
    await box.put(ImportRulesStore.rulesKey, 42);
    final store = ImportRulesStore();
    expect(store.load().typeMap, isEmpty);
    expect(store.loadProblem, isNotNull);
  });

  test('the rules box is part of every backup, with a readable label', () {
    expect(FinanceBoxes.allBoxNames, contains(FinanceBoxes.importRulesBox));
    expect(BackupService.allBoxNames, contains(FinanceBoxes.importRulesBox));
    expect(BackupService.labelFor(FinanceBoxes.importRulesBox),
        isNot(FinanceBoxes.importRulesBox));
  });

  test('backup then restore brings the rules back', () async {
    final box = await Hive.openBox<dynamic>(FinanceBoxes.importRulesBox);
    final store = ImportRulesStore();
    await store.save(sample());

    final backup = await BackupService.createBackup();
    expect(backup.counts[FinanceBoxes.importRulesBox], 1);

    // The rules change after the backup was made.
    await store.save(const ImportRules().withTypeMapping(CategoryType.repairs, 'other'));
    expect(box.isOpen, isTrue);

    await BackupService.prepareRestore(backup.file);
    await BackupService.commitRestore();

    await Hive.close();
    await BackupService.applyPendingRestore();

    await Hive.openBox<dynamic>(FinanceBoxes.importRulesBox);
    final back = ImportRulesStore().load();
    expect(back.typeMap[CategoryType.wages], 'seed_op_wages');
    expect(back.typeMap.containsKey(CategoryType.repairs), isFalse);
    expect(back.payeeRuleFor('JANE DOE'), isNotNull);
  });
}
