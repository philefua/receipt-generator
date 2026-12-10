import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:receipt_generator/features/statement_import/bank_profile.dart';
import 'package:receipt_generator/features/statement_import/import_batch.dart';
import 'package:receipt_generator/features/statement_import/import_ledger.dart';
import 'package:receipt_generator/features/statement_import/import_review.dart';
import 'package:receipt_generator/features/statement_import/models/parsed_txn.dart';
import 'package:receipt_generator/features/statement_import/rules/import_rules.dart';
import 'package:receipt_generator/features/statement_import/split_parts.dart';
import 'package:receipt_generator/features/statement_import/statement_classifier.dart';
import 'package:receipt_generator/features/statement_import/statement_parser.dart';

// Made-up rows. No real statement data is used here.
ParseResult _parsed() => ParseResult(
      profile: const BankProfile(
        id: 'made_up',
        schemaVersion: 1,
        detectHeaders: [],
        dateFormat: 'yyyy',
        columns: BankColumns(date: 'd', description: 'e'),
        amountSign: AmountSign.separateColumns,
        hasBalance: false,
      ),
      sheetName: 's',
      headerRow: 1,
      metadata: const StatementMetadata(),
      printed: const PrintedTotals(),
      issues: const [],
      transactions: [
        ParsedTxn(
          index: 0,
          sourceRow: 2,
          bankRef: 'T1',
          date: DateTime(2026, 11, 20),
          description: 'Send to LENDER ONE',
          counterparty: 'LENDER ONE',
          debit: 100000,
          credit: 0,
        ),
        ParsedTxn(
          index: 1,
          sourceRow: 3,
          bankRef: 'T2',
          date: DateTime(2026, 11, 21),
          description: 'Send to REPAIRER',
          counterparty: 'REPAIRER',
          debit: 60000,
          credit: 0,
        ),
      ],
    );

LoanChoice _loan({int outstandingKobo = 50000000}) => LoanChoice(
      id: 'L1',
      lenderName: 'Lender One',
      lenderType: 'bank',
      dateReceived: DateTime(2026, 1, 1),
      principalKobo: 100000000,
      outstandingKobo: outstandingKobo,
    );

bool _usable(String? id) => id == 'cat1' || id == 'cat2';

ReviewBuild _build(Map<String, RowSplit> splits, {List<LoanChoice>? loans}) {
  final p = _parsed();
  const rules = ImportRules();
  final c = classifyStatement(p, options: const ClassifyOptions());
  return buildReview(
    parsed: p,
    classification: c,
    rules: rules,
    role: AccountRole.business,
    usableCategoryIds: {'cat1', 'cat2', 'seed_op_misc'},
    splitOverrides: splits,
    loans: loans ?? [_loan()],
  );
}

ReviewRow _row(ReviewBuild b, String id) =>
    b.rows.firstWhere((r) => r.id == id);

const _loanSplit = RowSplit(
  parts: [SplitPart.principal(9000000), SplitPart.interest(1000000)],
  loanId: 'L1',
);

void main() {
  group('splitProblem', () {
    String? problem(RowSplit s,
            {int debit = 10000000,
            DateTime? date,
            List<LoanChoice>? loans}) =>
        splitProblem(
          split: s,
          debitKobo: debit,
          date: date ?? DateTime(2026, 11, 20),
          loans: loans ?? [_loan()],
          categoryUsable: _usable,
        );

    test('a loan split that adds up is fine', () {
      expect(problem(_loanSplit), isNull);
    });

    test('parts that do not add up are a problem', () {
      expect(problem(_loanSplit, debit: 10100000), contains('add up'));
    });

    test('a loan part needs a loan that exists and was chosen', () {
      const noLoan = RowSplit(parts: [SplitPart.principal(10000000)]);
      expect(problem(noLoan), contains('Choose which loan'));
      expect(problem(_loanSplit, loans: const []), contains('Loans section'));
    });

    test('a repayment cannot be dated before the loan', () {
      expect(problem(_loanSplit, date: DateTime(2025, 12, 31)),
          contains('before'));
    });

    test('every expense part needs a usable category', () {
      const s = RowSplit(parts: [SplitPart.expense(null, 100)]);
      expect(
          splitProblem(
              split: s,
              debitKobo: 100,
              date: DateTime(2026, 11, 20),
              loans: const [],
              categoryUsable: _usable),
          isNotNull);
    });

    test('principal is counted across rows in date order', () {
      final over = principalOverruns([
        PrincipalClaim(
            rowId: 'a',
            date: DateTime(2026, 1, 2),
            order: 0,
            loanId: 'L1',
            principalKobo: 30000000),
        PrincipalClaim(
            rowId: 'b',
            date: DateTime(2026, 1, 3),
            order: 1,
            loanId: 'L1',
            principalKobo: 30000000),
      ], [
        _loan()
      ]);
      expect(over.keys, ['b']);
    });
  });

  group('buildReview with splits', () {
    test('a debit with no split is unchanged', () {
      final b = _build({});
      expect(b.rows.length, 2);
      expect(b.rows.any((r) => r.isSplit), isFalse);
    });

    test('a good loan repayment is not flagged and is counted', () {
      final b = _build({'r0': _loanSplit});
      final r = _row(b, 'r0');
      expect(r.isLoanRepayment, isTrue);
      expect(r.flagReason, isNull);
      expect(r.blockPost, isFalse);
      final s = summarizeReview(b);
      expect(s.repaymentRows, 1);
      expect(s.repaymentTotal, 100000);
    });

    test('parts that do not add up block posting', () {
      final b = _build({
        'r0': const RowSplit(
          parts: [SplitPart.principal(9000000), SplitPart.interest(500000)],
          loanId: 'L1',
        ),
      });
      expect(_row(b, 'r0').blockPost, isTrue);
      expect(summarizeReview(b).blockingRows, 1);
    });

    test('principal above the balance blocks posting', () {
      final b = _build(
        {
          'r0': const RowSplit(
              parts: [SplitPart.principal(10000000)], loanId: 'L1'),
        },
        loans: [_loan(outstandingKobo: 5000000)],
      );
      final r = _row(b, 'r0');
      expect(r.blockPost, isTrue);
      expect(r.flagReason, contains('more than'));
    });

    test('a split across expense categories is fine and grouped apart', () {
      final b = _build({
        'r1': const RowSplit(parts: [
          SplitPart.expense('cat1', 4500000),
          SplitPart.expense('cat2', 1500000),
        ]),
      });
      final r = _row(b, 'r1');
      expect(r.isSplit, isTrue);
      expect(r.blockPost, isFalse);
      expect(r.flagReason, isNull);
      expect(groupRows(b.rows, (id) => '$id').first.isSplitGroup, isTrue);
    });

    test('each expense part says which part it is', () {
      final r = _row(_build({}), 'r1');
      expect(expenseDescriptionFor(r, partLabel: 'part 1 of 2, Spare parts'),
          endsWith('(part 1 of 2, Spare parts)'));
    });
  });

  group('rules and batches', () {
    test('a payee-to-loan rule survives a save and load', () {
      final rules = const ImportRules().withPayeeLoan('Lender One', 'L1');
      final back = ImportRules.fromJsonString(rules.toJsonString());
      expect(back.payeeLoanFor('LENDER ONE')?.loanId, 'L1');
    });

    test('rules saved before loans existed still load', () {
      final back =
          ImportRules.fromJsonString(const ImportRules().toJsonString());
      expect(back.payeeLoanRules, isEmpty);
    });

    test('a batch keeps its loan repayment ids', () {
      final b = ImportBatch(
        id: 'b_1',
        postedAt: DateTime(2026, 11, 30),
        fileName: 'f',
        accountKey: 'a',
        expenseIds: const ['exp_1'],
        loanRepaymentIds: const ['lt_1'],
        total: 5,
      );
      final back = ImportBatch.tryParse(b.toJsonString())!;
      expect(back.loanRepaymentIds, ['lt_1']);
      expect(back.markUndone(DateTime(2026, 12, 1)).loanRepaymentIds, ['lt_1']);
    });
  });

  group('ImportLedger with several records per row', () {
    late Directory dir;
    late Box<dynamic> box;
    late Set<String> live;
    late ImportLedger ledger;

    setUp(() async {
      dir = Directory.systemTemp.createTempSync('i6_ledger_');
      Hive.init(dir.path);
      box = await Hive.openBox<dynamic>('ledger_split_test');
      live = <String>{};
      ledger = ImportLedger(box: box, isLive: live.contains);
    });

    tearDown(() async {
      if (box.isOpen) await box.close();
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
    });

    test('posted while one record is live, freed when all are voided',
        () async {
      final p = _parsed();
      final t = p.transactions[1];
      live.addAll(['exp_1', 'exp_2']);
      await ledger.record(
          'acct', [MapEntry(t, ImportLedger.joinIds(['exp_1', 'exp_2']))]);
      expect(ledger.postedIndexes('acct', p.transactions), {1});
      live.remove('exp_1');
      expect(ledger.postedIndexes('acct', p.transactions), {1});
      live.clear();
      expect(ledger.postedIndexes('acct', p.transactions), isEmpty);
    });
  });
}
