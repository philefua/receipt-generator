import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_generator/features/statement_import/rules/category_type.dart';
import 'package:receipt_generator/features/statement_import/rules/import_rules.dart';

void main() {
  group('defaults', () {
    test('skip patterns start as savings and auto deposit, owner transfers count', () {
      const r = ImportRules();
      expect(r.skipPatterns, ['savings', 'auto deposit']);
      expect(r.countOwnerTransfers, isTrue);
      expect(r.fallbackCategoryId, 'seed_op_misc');
      expect(r.typeMap, isEmpty);
    });

    test('type ids are unique and found again', () {
      final ids = CategoryType.values.map((t) => t.id).toSet();
      expect(ids.length, CategoryType.values.length);
      for (final t in CategoryType.values) {
        expect(CategoryType.fromId(t.id), t);
      }
      expect(CategoryType.fromId('nope'), isNull);
    });
  });

  group('changing rules', () {
    test('mapping a type, and clearing it', () {
      var r = const ImportRules().withTypeMapping(CategoryType.wages, 'seed_op_wages');
      expect(r.typeMap[CategoryType.wages], 'seed_op_wages');
      r = r.withTypeMapping(CategoryType.wages, null);
      expect(r.typeMap, isEmpty);
    });

    test('a payee rule is found under any spelling of the name', () {
      final r = const ImportRules().withPayeeRule('JANE DOE', 'seed_direct_paper');
      expect(r.payeeRuleFor('doe jane')!.categoryId, 'seed_direct_paper');
      expect(r.payeeRuleFor('JOHN DOE'), isNull);
      expect(r.payeeRuleFor(null), isNull);
    });

    test('correcting a payee replaces its rule instead of adding a second', () {
      var r = const ImportRules().withPayeeRule('JANE DOE', 'a');
      r = r.withPayeeRule('Doe Jane', 'b');
      expect(r.payeeRules.length, 1);
      expect(r.payeeRules.first.categoryId, 'b');
    });

    test('a blank payee or category changes nothing', () {
      const base = ImportRules();
      expect(base.withPayeeRule('  ', 'a').payeeRules, isEmpty);
      expect(base.withPayeeRule('JANE DOE', '').payeeRules, isEmpty);
    });

    test('removing a rule by key', () {
      var r = const ImportRules().withPayeeRule('JANE DOE', 'a');
      r = r.withoutPayeeRule(r.payeeRules.first.key);
      expect(r.payeeRules, isEmpty);
    });

    test('account roles', () {
      final key = accountKeyFor(profileId: 'providus_xlsx', accountNumber: '0123456789');
      final r = const ImportRules().withAccountRole(key, AccountRole.personal);
      expect(r.roleFor(key), AccountRole.personal);
      expect(r.roleFor('acct:other'), isNull);
    });
  });

  group('accountKeyFor', () {
    test('an account number wins', () {
      expect(accountKeyFor(profileId: 'p', accountNumber: ' 0123456789 ', label: 'x'),
          'acct:0123456789');
    });

    test('without a number, the profile and the name the user gave', () {
      expect(accountKeyFor(profileId: 'palmpay_xlsx', label: 'Main  PalmPay'),
          accountKeyFor(profileId: 'palmpay_xlsx', label: 'palmpay main'));
      expect(accountKeyFor(profileId: 'palmpay_xlsx', label: 'a') ==
          accountKeyFor(profileId: 'providus_xlsx', label: 'a'), isFalse);
    });
  });

  group('JSON', () {
    ImportRules full() => const ImportRules()
        .withTypeMapping(CategoryType.airtimeData, 'seed_op_data')
        .withTypeMapping(CategoryType.bankCharges, 'seed_op_bank')
        .withPayeeRule('JANE DOE', 'seed_direct_paper')
        .withAccountRole('acct:123', AccountRole.business)
        .copyWith(
          myNames: ['AIJENOMWEHI PHIL EFUA'],
          skipPatterns: ['savings', 'loan'],
          countOwnerTransfers: false,
          extraKeywords: {
            CategoryType.repairs: ['fix']
          },
        );

    test('everything survives a round trip', () {
      final back = ImportRules.fromJsonString(full().toJsonString());
      expect(back.typeMap[CategoryType.airtimeData], 'seed_op_data');
      expect(back.typeMap[CategoryType.bankCharges], 'seed_op_bank');
      expect(back.payeeRuleFor('doe jane')!.categoryId, 'seed_direct_paper');
      expect(back.roleFor('acct:123'), AccountRole.business);
      expect(back.myNames, ['AIJENOMWEHI PHIL EFUA']);
      expect(back.skipPatterns, ['savings', 'loan']);
      expect(back.countOwnerTransfers, isFalse);
      expect(back.extraKeywords[CategoryType.repairs], ['fix']);
      expect(back.fallbackCategoryId, 'seed_op_misc');
    });

    test('a cleared skip-pattern list stays cleared', () {
      final r = const ImportRules().copyWith(skipPatterns: []);
      expect(ImportRules.fromJsonString(r.toJsonString()).skipPatterns, isEmpty);
    });

    test('a file with no skipPatterns key gets the defaults', () {
      final json = jsonDecode(full().toJsonString()) as Map<String, dynamic>;
      json.remove('skipPatterns');
      expect(ImportRules.fromJson(json).skipPatterns, ImportRules.defaultSkipPatterns);
    });

    test('things that are not a rules file are refused with a plain message', () {
      expect(() => ImportRules.fromJsonString('not json'), throwsA(isA<FormatException>()));
      expect(() => ImportRules.fromJsonString('[1,2]'), throwsA(isA<FormatException>()));
      expect(() => ImportRules.fromJsonString('{"format":"other"}'),
          throwsA(isA<FormatException>()));
    });

    test('a file from a newer app is refused', () {
      final json = jsonDecode(full().toJsonString()) as Map<String, dynamic>;
      json['schemaVersion'] = 99;
      expect(() => ImportRules.fromJson(json), throwsA(isA<FormatException>()));
    });

    test('bad entries are dropped and the rest is kept', () {
      final json = jsonDecode(full().toJsonString()) as Map<String, dynamic>;
      (json['typeMap'] as Map)['made_up_type'] = 'x';
      (json['typeMap'] as Map)['wages'] = 42;
      (json['payeeRules'] as List).add({'payee': 'NO CATEGORY'});
      (json['payeeRules'] as List).add('junk');
      (json['accountRoles'] as Map)['acct:9'] = 'astronaut';
      final r = ImportRules.fromJson(json);
      expect(r.typeMap.length, 2);
      expect(r.payeeRules.length, 1);
      expect(r.roleFor('acct:9'), isNull);
      expect(r.roleFor('acct:123'), AccountRole.business);
    });

    test('duplicate payees in a file keep the first', () {
      final json = jsonDecode(full().toJsonString()) as Map<String, dynamic>;
      (json['payeeRules'] as List)
          .add({'payee': 'doe jane', 'categoryId': 'other'});
      final r = ImportRules.fromJson(json);
      expect(r.payeeRules.length, 1);
      expect(r.payeeRules.first.categoryId, 'seed_direct_paper');
    });
  });

  group('merging an imported file', () {
    test('imported entries win, lists are united', () {
      final mine = const ImportRules()
          .withTypeMapping(CategoryType.wages, 'mine')
          .withPayeeRule('JANE DOE', 'mine')
          .copyWith(myNames: ['A B'], skipPatterns: ['savings']);
      final theirs = const ImportRules()
          .withTypeMapping(CategoryType.wages, 'theirs')
          .withTypeMapping(CategoryType.repairs, 'r')
          .withPayeeRule('doe jane', 'theirs')
          .withPayeeRule('NEW PAYEE', 'n')
          .copyWith(myNames: ['a b', 'C D'], skipPatterns: ['Savings', 'loan']);
      final m = mine.mergeWith(theirs);
      expect(m.typeMap[CategoryType.wages], 'theirs');
      expect(m.typeMap[CategoryType.repairs], 'r');
      expect(m.payeeRules.length, 2);
      expect(m.payeeRuleFor('JANE DOE')!.categoryId, 'theirs');
      expect(m.myNames, ['A B', 'C D']);
      expect(m.skipPatterns, ['savings', 'loan']);
    });
  });
}
