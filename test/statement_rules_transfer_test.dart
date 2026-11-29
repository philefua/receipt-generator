import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_generator/features/statement_import/rules/category_type.dart';
import 'package:receipt_generator/features/statement_import/rules/import_rules.dart';
import 'package:receipt_generator/features/statement_import/rules/rules_transfer.dart';

void main() {
  // What another tablet exported: one mapping and one payee rule use a
  // category that only exists there ("custom_x").
  final exported = const ImportRules()
      .withTypeMapping(CategoryType.fuelTransport, 'cat_fuel')
      .withTypeMapping(CategoryType.wages, 'custom_x')
      .withPayeeRule('JANE DOE', 'cat_paper')
      .withPayeeRule('JOHN ROE', 'custom_x')
      .withAccountRole('acct:111', AccountRole.personal)
      .copyWith(
        myNames: ['AIJENOMWEHI PHIL EFUA'],
        skipPatterns: ['savings'],
        countOwnerTransfers: false,
      )
      .toJsonString();

  const usable = {'cat_fuel', 'cat_paper', 'cat_data', 'seed_op_misc'};

  // What is already saved on this tablet.
  final current = const ImportRules()
      .withTypeMapping(CategoryType.airtimeData, 'cat_data')
      .withTypeMapping(CategoryType.fuelTransport, 'cat_data')
      .withPayeeRule('ANNA BELLO', 'cat_data')
      .withAccountRole('acct:222', AccountRole.business)
      .copyWith(myNames: ['SOMEONE ELSE'], skipPatterns: ['auto deposit']);

  group('merge', () {
    final r = importRules(exported, current, usableCategoryIds: usable, replace: false);

    test('the file is added to what is here, the file winning on a clash', () {
      expect(r.rules.typeMap[CategoryType.airtimeData], 'cat_data'); // kept
      expect(r.rules.typeMap[CategoryType.fuelTransport], 'cat_fuel'); // file wins
      expect(r.rules.payeeRuleFor('ANNA BELLO')!.categoryId, 'cat_data'); // kept
      expect(r.rules.payeeRuleFor('JANE DOE')!.categoryId, 'cat_paper'); // added
      expect(r.rules.roleFor('acct:111'), AccountRole.personal);
      expect(r.rules.roleFor('acct:222'), AccountRole.business);
    });

    test('lists are united', () {
      expect(r.rules.myNames.length, 2);
      expect(r.rules.skipPatterns.length, 2);
    });

    test('rules pointing at a category this tablet does not have are dropped and counted', () {
      expect(r.rules.typeMap.containsKey(CategoryType.wages), isFalse);
      expect(r.rules.payeeRuleFor('JOHN ROE'), isNull);
      expect(r.droppedMappings, 1);
      expect(r.droppedPayeeRules, 1);
      expect(r.droppedAnything, isTrue);
    });
  });

  group('replace', () {
    final r = importRules(exported, current, usableCategoryIds: usable, replace: true);

    test('the file takes over', () {
      expect(r.rules.typeMap.length, 1);
      expect(r.rules.typeMap[CategoryType.fuelTransport], 'cat_fuel');
      expect(r.rules.payeeRuleFor('ANNA BELLO'), isNull);
      expect(r.rules.payeeRuleFor('JANE DOE')!.categoryId, 'cat_paper');
      expect(r.rules.myNames, ['AIJENOMWEHI PHIL EFUA']);
      expect(r.rules.skipPatterns, ['savings']);
      expect(r.rules.countOwnerTransfers, isFalse);
    });

    test('account roles saved here are kept', () {
      expect(r.rules.roleFor('acct:222'), AccountRole.business);
      expect(r.rules.roleFor('acct:111'), AccountRole.personal);
    });
  });

  group('the fallback category', () {
    test('a fallback that does not exist here is not taken from the file', () {
      final text = const ImportRules(fallbackCategoryId: 'custom_x').toJsonString();
      final r = importRules(text, current.copyWith(fallbackCategoryId: 'seed_op_misc'),
          usableCategoryIds: usable, replace: true);
      expect(r.rules.fallbackCategoryId, 'seed_op_misc');
    });

    test('one that does exist is', () {
      final text = const ImportRules(fallbackCategoryId: 'cat_data').toJsonString();
      final r = importRules(text, current, usableCategoryIds: usable, replace: false);
      expect(r.rules.fallbackCategoryId, 'cat_data');
    });
  });

  group('bad files', () {
    test('text that is not a rules file is refused with a plain message', () {
      for (final bad in ['', 'hello', '[]', '{"format":"something-else","schemaVersion":1}']) {
        expect(() => importRules(bad, current, usableCategoryIds: usable, replace: false),
            throwsA(isA<FormatException>()));
      }
    });

    test('a file from a newer app is refused', () {
      const text = '{"format":"printiverse-import-rules","schemaVersion":99}';
      expect(() => importRules(text, current, usableCategoryIds: usable, replace: false),
          throwsA(isA<FormatException>()));
    });

    test('nothing is dropped from a clean file', () {
      final text = const ImportRules().withTypeMapping(CategoryType.wages, 'cat_data').toJsonString();
      final r = importRules(text, current, usableCategoryIds: usable, replace: false);
      expect(r.droppedAnything, isFalse);
    });
  });

  group('names', () {
    test('export file name carries the date', () {
      expect(rulesExportFileName(DateTime(2026, 11, 9)),
          'Printiverse_import_rules_20261109.json');
    });

    test('account keys read as plain words', () {
      expect(accountKeyLabel('acct:0123456789'), 'Account 0123456789');
      expect(accountKeyLabel('profile:palmpay_xlsx:ACME'), 'Palmpay: ACME');
      expect(accountKeyLabel('profile:palmpay_xlsx:'), 'Palmpay account');
      expect(accountKeyLabel('odd'), 'odd');
    });
  });
}
