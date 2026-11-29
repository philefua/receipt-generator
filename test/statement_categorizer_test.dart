import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_generator/features/statement_import/bank_profile.dart';
import 'package:receipt_generator/features/statement_import/models/parsed_txn.dart';
import 'package:receipt_generator/features/statement_import/profile_detector.dart';
import 'package:receipt_generator/features/statement_import/raw_sheet.dart';
import 'package:receipt_generator/features/statement_import/rules/category_type.dart';
import 'package:receipt_generator/features/statement_import/rules/import_categorizer.dart';
import 'package:receipt_generator/features/statement_import/rules/import_rules.dart';
import 'package:receipt_generator/features/statement_import/statement_parser.dart';

import 'support/statement_fixtures.dart';

ParsedTxn txn({
  String description = 'Send to JANE DOE',
  String? counterparty,
  String? narration,
  double debit = 1000,
  double credit = 0,
  TxnKind? kind,
}) =>
    ParsedTxn(
      index: 0,
      sourceRow: 2,
      date: DateTime(2026, 11, 1, 9, 0, 0),
      description: description,
      counterparty: counterparty,
      narration: narration,
      debit: debit,
      credit: credit,
      kind: kind,
    );

ImportRules baseRules() => const ImportRules()
    .withTypeMapping(CategoryType.airtimeData, 'cat_data')
    .withTypeMapping(CategoryType.bankCharges, 'cat_bank')
    .withTypeMapping(CategoryType.repairs, 'cat_repairs')
    .withTypeMapping(CategoryType.fuelTransport, 'cat_fuel')
    .withTypeMapping(CategoryType.utilities, 'cat_power')
    .withTypeMapping(CategoryType.legalRegistration, 'cat_legal');

void main() {
  group('precedence: payee rule, narration keyword, bank label, fallback', () {
    test('a saved payee rule beats everything', () {
      final rules = baseRules().withPayeeRule('JANE DOE', 'cat_paper');
      final d = ImportCategorizer(rules).decide(txn(
        description: 'Top up Airtime',
        counterparty: 'JANE DOE',
        narration: 'repair',
      ));
      expect(d.categoryId, 'cat_paper');
      expect(d.source, CategorySource.payeeRule);
      expect(d.flagged, isFalse);
    });

    test('with no payee rule, the narration beats the bank label', () {
      final d = ImportCategorizer(baseRules()).decide(txn(
        description: 'Top up Airtime',
        counterparty: 'JANE DOE',
        narration: 'Di Repair',
      ));
      expect(d.categoryId, 'cat_repairs');
      expect(d.source, CategorySource.narrationKeyword);
      expect(d.type, CategoryType.repairs);
    });

    test('with no narration, the bank label decides', () {
      final d = ImportCategorizer(baseRules()).decide(txn(description: 'Top up Airtime'));
      expect(d.categoryId, 'cat_data');
      expect(d.source, CategorySource.bankLabel);
      expect(d.type, CategoryType.airtimeData);
      expect(d.flagged, isFalse);
    });

    test('nothing matches: Miscellaneous, flagged', () {
      final d = ImportCategorizer(baseRules()).decide(txn(
        counterparty: 'JANE DOE',
        narration: 'Self Inking Stamp',
      ));
      expect(d.categoryId, 'seed_op_misc');
      expect(d.source, CategorySource.fallback);
      expect(d.flagged, isTrue);
      expect(d.skipped, isFalse);
    });

    test('a payee rule is found under a reordered spelling', () {
      final rules = baseRules().withPayeeRule('DOE JANE', 'cat_paper');
      final d = ImportCategorizer(rules).decide(txn(counterparty: 'JANE DOE'));
      expect(d.source, CategorySource.payeeRule);
    });

    test('a payee rule pointing at an archived category is passed over', () {
      final rules = baseRules().withPayeeRule('JANE DOE', 'cat_gone');
      final d = ImportCategorizer(rules, usableCategoryIds: {'cat_repairs', 'seed_op_misc'})
          .decide(txn(counterparty: 'JANE DOE', narration: 'repair'));
      expect(d.categoryId, 'cat_repairs');
      expect(d.source, CategorySource.narrationKeyword);
    });
  });

  group('narration keywords', () {
    ImportCategorizer c() => ImportCategorizer(baseRules());

    test('whole words only', () {
      expect(c().decide(txn(narration: 'database upgrade')).source, CategorySource.fallback);
      expect(c().decide(txn(narration: 'Frame2024')).source, CategorySource.fallback);
    });

    test('case and punctuation do not matter', () {
      expect(c().decide(txn(narration: 'FUEL, generator!')).categoryId, 'cat_fuel');
    });

    test('words the user added work too', () {
      final rules = baseRules().copyWith(extraKeywords: {
        CategoryType.repairs: ['fix']
      });
      final d = ImportCategorizer(rules).decide(txn(narration: 'Fix door'));
      expect(d.categoryId, 'cat_repairs');
    });
  });

  group('types the business has not mapped', () {
    test('the row is flagged with the type, the category is the fallback', () {
      final d = ImportCategorizer(baseRules()).decide(txn(narration: 'salary'));
      expect(d.type, CategoryType.wages);
      expect(d.unmappedType, isTrue);
      expect(d.flagged, isTrue);
      expect(d.categoryId, 'seed_op_misc');
      expect(d.source, CategorySource.narrationKeyword);
    });

    test('an unmapped narration type is not overridden by a mapped bank label', () {
      final d = ImportCategorizer(baseRules())
          .decide(txn(description: 'Top up Airtime', narration: 'salary'));
      expect(d.type, CategoryType.wages);
      expect(d.unmappedType, isTrue);
    });

    test('an archived mapped category counts as unmapped', () {
      final d = ImportCategorizer(baseRules(), usableCategoryIds: {'seed_op_misc'})
          .decide(txn(description: 'Top up Airtime'));
      expect(d.unmappedType, isTrue);
      expect(d.categoryId, 'seed_op_misc');
    });

    test('if even the fallback is gone, no category is suggested', () {
      final d = ImportCategorizer(baseRules(), usableCategoryIds: <String>{})
          .decide(txn(description: 'Top up Airtime'));
      expect(d.categoryId, isNull);
      expect(d.flagged, isTrue);
    });
  });

  group('bank labels', () {
    final labels = <String, CategoryType>{
      'Top up Airtime': CategoryType.airtimeData,
      'Buy Data bundle': CategoryType.airtimeData,
      'Electricity': CategoryType.utilities,
      'Fuel': CategoryType.fuelTransport,
      'Stamp Duty': CategoryType.bankCharges,
      'Electronic Money Transfer Levy': CategoryType.bankCharges,
      'MISC. SMS ALERT CHARGE FOR 1ST - 31STJUL 2026': CategoryType.bankCharges,
      'ACCOUNT MAINTENANCE FEE': CategoryType.bankCharges,
      'VALUE ADDED TAX': CategoryType.bankCharges,
      'SUBSCRIPTION TOKEN ACTIVATION FEE': CategoryType.bankCharges,
      'COMMISSION ON TRANSFER': CategoryType.bankCharges,
      'LEGAL SEARCH FEES P R I N T I V E R S E LIMITED': CategoryType.legalRegistration,
    };
    for (final e in labels.entries) {
      test('"${e.key}" is ${e.value.id}', () {
        final d = ImportCategorizer(baseRules()).decide(txn(description: e.key));
        expect(d.type, e.value);
        expect(d.source, CategorySource.bankLabel);
      });
    }
  });

  group('owner transfers', () {
    ImportRules owner() => baseRules().copyWith(myNames: ['AIJENOMWEHI PHIL EFUA']);

    test('narrated: the narration decides the category', () {
      final d = ImportCategorizer(owner()).decide(txn(
        counterparty: 'PHIL EFUA AIJENOMWEHI',
        narration: 'fuel',
      ));
      expect(d.ownerTransfer, isTrue);
      expect(d.categoryId, 'cat_fuel');
      expect(d.skipped, isFalse);
    });

    test('un-narrated: Miscellaneous, flagged, still an expense', () {
      final d = ImportCategorizer(owner()).decide(txn(counterparty: 'PHIL EFUA AIJENOMWEHI'));
      expect(d.ownerTransfer, isTrue);
      expect(d.categoryId, 'seed_op_misc');
      expect(d.source, CategorySource.ownerFallback);
      expect(d.flagged, isTrue);
      expect(d.skipped, isFalse);
    });

    test('with the setting off, the row is skipped but still has a suggestion', () {
      final rules = owner().copyWith(countOwnerTransfers: false);
      final d = ImportCategorizer(rules).decide(txn(
        counterparty: 'AIJENOMWEHI PHIL EFUA',
        narration: 'fuel',
      ));
      expect(d.skipReason, SkipReason.ownerTransferNotCounted);
      expect(d.categoryId, 'cat_fuel');
    });

    test('someone else is not the owner', () {
      final d = ImportCategorizer(owner()).decide(txn(counterparty: 'JANE DOE'));
      expect(d.ownerTransfer, isFalse);
      expect(d.source, CategorySource.fallback);
    });

    test('a row the classifier already marked as an owner transfer counts as one', () {
      final d = ImportCategorizer(baseRules())
          .decide(txn(counterparty: 'SOMEONE', kind: TxnKind.ownerTransfer));
      expect(d.ownerTransfer, isTrue);
      expect(d.source, CategorySource.ownerFallback);
    });
  });

  group('skipping', () {
    test('inflows are skipped with no category', () {
      final d = ImportCategorizer(baseRules()).decide(txn(debit: 0, credit: 5000));
      expect(d.skipReason, SkipReason.inflow);
      expect(d.categoryId, isNull);
    });

    test('reversals and ignored rows are skipped with no category', () {
      final c = ImportCategorizer(baseRules());
      expect(c.decide(txn(kind: TxnKind.reversal)).skipReason, SkipReason.reversal);
      expect(c.decide(txn(kind: TxnKind.ignored)).skipReason, SkipReason.ignored);
      expect(c.decide(txn(kind: TxnKind.reversal)).categoryId, isNull);
    });

    test('a personal account is skipped by default, with a suggestion kept', () {
      final d = ImportCategorizer(baseRules())
          .decide(txn(description: 'Top up Airtime'), role: AccountRole.personal);
      expect(d.skipReason, SkipReason.personalAccount);
      expect(d.categoryId, 'cat_data');
    });

    test('default skip patterns catch savings and auto deposits', () {
      final c = ImportCategorizer(baseRules());
      final d = c.decide(txn(description: 'Target Savings Auto Deposit'));
      expect(d.skipReason, SkipReason.skipPattern);
      expect(c.decide(txn(description: 'Flex Savings')).skipReason, SkipReason.skipPattern);
      expect(c.decide(txn(description: 'x', narration: 'auto deposit')).skipReason,
          SkipReason.skipPattern);
    });

    test('patterns match whole words, not parts of words', () {
      final d = ImportCategorizer(baseRules()).decide(txn(counterparty: 'SAVINGSVILLE LTD'));
      expect(d.skipped, isFalse);
    });

    test('the pattern list is editable', () {
      final none = baseRules().copyWith(skipPatterns: []);
      expect(ImportCategorizer(none).decide(txn(description: 'Target Savings')).skipped, isFalse);
      final loans = baseRules().copyWith(skipPatterns: ['loan']);
      expect(ImportCategorizer(loans).decide(txn(description: 'Loan repayment')).skipReason,
          SkipReason.skipPattern);
    });

    test('a row the classifier marked as savings is skipped', () {
      final d = ImportCategorizer(baseRules()).decide(txn(kind: TxnKind.savings));
      expect(d.skipReason, SkipReason.skipPattern);
    });

    test('personal account is reported before a pattern match', () {
      final d = ImportCategorizer(baseRules())
          .decide(txn(description: 'Savings'), role: AccountRole.personal);
      expect(d.skipReason, SkipReason.personalAccount);
    });
  });

  // Full-size check on the two real statements. Needs the private fixtures.
  group('real statements', () {
    final profiles = [
      BankProfile.fromJsonString(File('assets/statement_profiles/palmpay_xlsx.json').readAsStringSync()),
      BankProfile.fromJsonString(File('assets/statement_profiles/providus_xlsx.json').readAsStringSync()),
    ];
    final palm = loadPrivateXlsx('PalmPay_Statement_07012026_11292026.xlsx');
    final prov = loadPrivateXlsx('statement_xlsx.xlsx');
    Object skipIf(List<RawSheet>? s) => s == null ? missingFixtureNote : false;
    final categorizer = ImportCategorizer(baseRules());

    test('PalmPay: labelled rows get their type, savings are skipped, transfers are flagged', () {
      final r = parseStatement(detectProfile(palm!, profiles)!);
      var airtime = 0, data = 0, fees = 0, skipped = 0, flagged = 0, fuel = 0;
      for (final t in r.transactions) {
        if (t.description.startsWith('Send to ')) {
          t.counterparty = t.description.substring('Send to '.length);
        }
        final d = categorizer.decide(t);
        if (d.skipReason == SkipReason.skipPattern) {
          skipped++;
          continue;
        }
        if (t.description == 'Top up Airtime') {
          expect(d.type, CategoryType.airtimeData);
          airtime++;
        } else if (t.description == 'Buy Data bundle') {
          expect(d.type, CategoryType.airtimeData);
          data++;
        } else if (t.description == 'Stamp Duty' ||
            t.description == 'Electronic Money Transfer Levy') {
          expect(d.type, CategoryType.bankCharges);
          fees++;
        } else if (t.description == 'Fuel') {
          expect(d.type, CategoryType.fuelTransport);
          fuel++;
        } else if (t.description == 'Electricity') {
          expect(d.type, CategoryType.utilities);
        } else {
          expect(d.source, CategorySource.fallback);
          expect(d.flagged, isTrue);
          flagged++;
        }
      }
      expect(skipped, 140);
      expect(airtime, 101);
      expect(data, 35);
      expect(fees, 31);
      expect(fuel, 1);
      expect(flagged, 112); // the "Send to" transfers: no narration on PalmPay
    }, skip: skipIf(palm));

    test('Providus: every bank-labelled row maps to a type', () {
      final r = parseStatement(detectProfile(prov!, profiles)!);
      var labelled = 0;
      for (final t in r.transactions) {
        final u = t.description.toUpperCase();
        final isLabel = u.startsWith('MISC. SMS ALERT') ||
            u.startsWith('ACCOUNT MAINT') ||
            u.startsWith('VALUE ADDED TAX') ||
            u.startsWith('SUBSCRIPTION TOKEN') ||
            u.startsWith('LEGAL SEARCH FEES') ||
            u.startsWith('COMMISSION') ||
            u.startsWith('STAMP DUTY') ||
            u.startsWith('VAT');
        if (!isLabel) continue;
        labelled++;
        final d = categorizer.decide(t);
        expect(d.source, CategorySource.bankLabel);
        expect(d.unmappedType, isFalse);
      }
      // 4 SMS + 3 maintenance + 3 VAT + 2 token + 1 legal + 69 commission
      // + 47 stamp duty + 69 VAT lines.
      expect(labelled, 198);
    }, skip: skipIf(prov));
  });
}
