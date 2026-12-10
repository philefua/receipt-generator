import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:receipt_generator/features/finance/expense_repository.dart';
import 'package:receipt_generator/features/finance/funds_repository.dart';
import 'package:receipt_generator/features/finance/models/fund_entry.dart';
import 'package:receipt_generator/features/statement_import/bank_profile.dart';
import 'package:receipt_generator/features/statement_import/import_ledger.dart';
import 'package:receipt_generator/features/statement_import/import_review_controller.dart';
import 'package:receipt_generator/features/statement_import/import_rules_store.dart';
import 'package:receipt_generator/features/statement_import/owner_class.dart';
import 'package:receipt_generator/features/statement_import/rules/category_type.dart';
import 'package:receipt_generator/features/statement_import/rules/import_rules.dart';

// Made-up rows in the PalmPay layout. No real statement data is used here.
const List<String> _header = [
  'Transaction Date',
  'Transaction Detail',
  'Money In',
  'Money Out',
  'Transaction ID',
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
  group('the lists of kinds', () {
    test('credits can also be a deposit for shares or an outside grant', () {
      expect(OwnerClass.incomingKinds, contains(FundKind.depositForShares));
      expect(OwnerClass.incomingKinds, contains(FundKind.outsideGrant));
    });

    test('debits can also pay a declared dividend or repay an expense', () {
      expect(OwnerClass.statementKinds, contains(FundKind.dividendPaid));
      expect(OwnerClass.statementKinds, contains(FundKind.expenseRepaid));
      expect(OwnerClass.statementKinds, containsAll(OwnerClass.kinds));
    });

    test('the list the other screens use is unchanged', () {
      expect(OwnerClass.kinds, isNot(contains(FundKind.dividendPaid)));
      expect(OwnerClass.kinds, isNot(contains(FundKind.expenseRepaid)));
    });

    test('the extra details take part in equality', () {
      const a = OwnerClass(kind: FundKind.outsideGrant, personId: '');
      const b = OwnerClass(
          kind: FundKind.outsideGrant, personId: '', sourceName: 'Donor');
      expect(a == b, isFalse);
      expect(
          const OwnerClass(kind: FundKind.dividendPaid, personId: 'p1') ==
              const OwnerClass(
                  kind: FundKind.dividendPaid,
                  personId: 'p1',
                  withheldMinor: 100),
          isFalse);
    });
  });

  group('posting the new kinds from a statement', () {
    late Directory dir;
    late Box<dynamic> rulesBox;
    late Box<dynamic> ledgerBox;
    late Set<String> live;
    late List<List<ExpenseDraft>> saves;
    late List<FundDraft> fundSaves;
    late ImportReviewController c;

    setUp(() async {
      dir = Directory.systemTemp.createTempSync('new_owner_kinds_');
      Hive.init(dir.path);
      rulesBox = await Hive.openBox<dynamic>('nk_rules_test');
      ledgerBox = await Hive.openBox<dynamic>('nk_ledger_test');
      live = <String>{};
      saves = [];
      fundSaves = [];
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
        voidExpenses: (ids, reason) async => 0,
        discardExpenses: (ids) async => true,
        checkFundEntries: (drafts) => null,
        saveFundEntry: (d) async {
          fundSaves.add(d);
          final id = 'fnd_t${fundSaves.length}';
          live.add(id);
          return FundSaveResult.saved(id);
        },
        voidFundEntries: (ids, reason) async => 0,
        discardFundEntries: (ids) async => true,
        resolveFundAccount: (p) => p == 'Providus' ? 'acct_1' : null,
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

    Future<void> mapRules() async {
      await ImportRulesStore(box: rulesBox).save(
        const ImportRules()
            .copyWith(myNames: ['JANE DOE'], countOwnerTransfers: true)
            .withTypeMapping(CategoryType.airtimeData, 'cat_air')
            .withTypeMapping(CategoryType.bankCharges, 'cat_bank'),
      );
      c.reloadRules();
    }

    Future<void> open(List<List<String>> rows) async {
      await mapRules();
      final parsed = await c.readFile('s.csv', _csv([_header, ...rows]));
      await c.open(
        fileName: 's.csv',
        parsed: parsed,
        accountKey: _account,
        role: AccountRole.business,
        saveRole: true,
      );
    }

    test('a customer credit is never posted as an owner entry on its own',
        () async {
      await open([
        [
          '11/29/2026 07:00:00 AM',
          'Received from ADA CUSTOMER',
          '50,000.00',
          '',
          'IN1'
        ],
        [
          '11/29/2026 08:00:00 AM',
          'Top up Airtime 08030000000',
          '',
          '-1,000.00',
          'T1'
        ],
      ]);
      expect(c.review.leftOut.single.ownerIn, isNull);
      expect(c.summary.ownerReceiptRows, 0);
      final r = await c.post(paidFrom: 'Providus');
      expect(r.ok, isTrue);
      expect(fundSaves, isEmpty);
      expect(saves.single.single.amount, 1000.0);
    });

    test('a deposit for shares is saved as one, not as income', () async {
      await open([
        ['11/29/2026 07:00:00 AM', 'Received from JANE DOE', '20,000.00', '', 'IN1'],
      ]);
      c.setOwnerReceipt(c.review.leftOut.single,
          const OwnerClass(kind: FundKind.depositForShares, personId: 'p1'));
      expect(c.summary.ownerReceiptRows, 1);
      final r = await c.post(paidFrom: 'Providus');
      expect(r.ok, isTrue);
      expect(saves, isEmpty);
      expect(fundSaves.single.kind, FundKind.depositForShares);
      expect(fundSaves.single.amount, 20000.0);
      expect(fundSaves.single.personId, 'p1');
    });

    test('an outside grant has no person and carries who gave it', () async {
      await open([
        ['11/29/2026 07:00:00 AM', 'Received from SOME FOUNDATION', '75,000.00', '', 'IN1'],
      ]);
      c.setOwnerReceipt(
          c.review.leftOut.single,
          const OwnerClass(
              kind: FundKind.outsideGrant,
              personId: '',
              sourceName: 'Some Foundation'));
      final r = await c.post(paidFrom: 'Providus');
      expect(r.ok, isTrue);
      expect(fundSaves.single.kind, FundKind.outsideGrant);
      expect(fundSaves.single.personId, '');
      expect(fundSaves.single.sourceName, 'Some Foundation');
      expect(fundSaves.single.amount, 75000.0);
    });

    test('a dividend paid settles the cash plus any tax withheld', () async {
      await open([
        ['11/29/2026 07:00:00 AM', 'Send to JANE DOE', '', '-9,000.00', 'T1'],
      ]);
      c.setOwnerClass(
          c.review.rows.single,
          const OwnerClass(
              kind: FundKind.dividendPaid,
              personId: 'p1',
              withheldMinor: 100000));
      final r = await c.post(paidFrom: 'Providus');
      expect(r.ok, isTrue);
      final d = fundSaves.single;
      expect(d.kind, FundKind.dividendPaid);
      expect(d.amount, 10000.0);
      expect(d.withheld, 1000.0);
      expect(saves, isEmpty);
    });

    test('a dividend paid with no tax withheld is the cash paid', () async {
      await open([
        ['11/29/2026 07:00:00 AM', 'Send to JANE DOE', '', '-9,000.00', 'T1'],
      ]);
      c.setOwnerClass(c.review.rows.single,
          const OwnerClass(kind: FundKind.dividendPaid, personId: 'p1'));
      await c.post(paidFrom: 'Providus');
      expect(fundSaves.single.amount, 9000.0);
      expect(fundSaves.single.withheld, 0.0);
    });

    test('an expense repayment is saved as one and not as an expense',
        () async {
      await open([
        ['11/29/2026 07:00:00 AM', 'Send to JANE DOE', '', '-3,000.00', 'T1'],
      ]);
      c.setOwnerClass(c.review.rows.single,
          const OwnerClass(kind: FundKind.expenseRepaid, personId: 'p1'));
      final r = await c.post(paidFrom: 'Providus');
      expect(r.ok, isTrue);
      expect(fundSaves.single.kind, FundKind.expenseRepaid);
      expect(saves, isEmpty);
    });
  });
}
