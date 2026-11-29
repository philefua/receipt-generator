import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_generator/features/statement_import/bank_profile.dart';
import 'package:receipt_generator/features/statement_import/models/parsed_txn.dart';
import 'package:receipt_generator/features/statement_import/models/txn_group.dart';
import 'package:receipt_generator/features/statement_import/statement_classifier.dart';
import 'package:receipt_generator/features/statement_import/statement_parser.dart';

BankProfile profileFile(String name) => BankProfile.fromJsonString(
    File('assets/statement_profiles/$name.json').readAsStringSync());

/// One invented row: [date, description, debit, credit].
typedef Row = List<Object>;

ParseResult resultOf(
  BankProfile profile,
  List<Row> rows, {
  String? customer,
}) {
  final txns = <ParsedTxn>[
    for (var i = 0; i < rows.length; i++)
      ParsedTxn(
        index: i,
        sourceRow: i + 2,
        date: rows[i][0] as DateTime,
        description: rows[i][1] as String,
        debit: (rows[i][2] as num).toDouble(),
        credit: (rows[i][3] as num).toDouble(),
      ),
  ];
  return ParseResult(
    profile: profile,
    sheetName: 'S',
    headerRow: 1,
    metadata: StatementMetadata(customerName: customer),
    transactions: txns,
    printed: const PrintedTotals(),
    issues: const [],
  );
}

final palm = profileFile('palmpay_xlsx');
final prov = profileFile('providus_xlsx');

/// 30-digit references like the ones Providus prints.
String ref(int n) => '0000152608031000000000${n.toString().padLeft(8, '0')}';

const sender = 'P R I N T I V E R S E LIMITED';
const customer = 'PRINTIVERSE LIMITED';

String outward(int n, String payee, {String s = sender, String narration = ''}) =>
    'OUTWARD TRANSFER (N) PRV: To GTBank|$payee from $s'
    '${narration.isEmpty ? '' : ' $narration'}/${ref(n)}';

void main() {
  final d0 = DateTime(2026, 11, 26, 23, 9, 50);
  DateTime at(int seconds) => d0.add(Duration(seconds: seconds));

  group('PalmPay: fees tied to the transfer by timing', () {
    test('a transfer and its two fee rows become one group', () {
      final r = resultOf(palm, [
        [at(13), 'Electronic Money Transfer Levy', 50, 0],
        [at(8), 'Stamp Duty', 50, 0],
        [at(0), 'Send to JANE DOE', 50000, 0],
      ]);
      final c = classifyStatement(r);
      expect(c.feeGroups.length, 1);
      final g = c.feeGroups.first;
      expect(g.parent.description, 'Send to JANE DOE');
      expect(g.fees.length, 2);
      expect(g.feeTotal, 100);
      expect(c.unlinkedFees, isEmpty);
      expect(r.transactions[0].kind, TxnKind.fee);
      expect(r.transactions[1].kind, TxnKind.fee);
      expect(r.transactions[2].kind, TxnKind.expense);
      expect(r.transactions[0].groupRef, g.ref);
      expect(r.transactions[2].groupRef, g.ref);
    });

    test('payee is the text after "Send to ", no narration', () {
      final r = resultOf(palm, [
        [at(0), 'Send to JANE DOE', 50000, 0],
      ]);
      classifyStatement(r);
      expect(r.transactions.first.counterparty, 'JANE DOE');
      expect(r.transactions.first.narration, isNull);
    });

    test('an airtime purchase between a transfer and its fee does not take the fee', () {
      final r = resultOf(palm, [
        [at(10), 'Stamp Duty', 50, 0],
        [at(5), 'Top up Airtime', 200, 0],
        [at(0), 'Send to JANE DOE', 50000, 0],
      ]);
      final c = classifyStatement(r);
      expect(c.feeGroups.length, 1);
      expect(c.feeGroups.first.parent.description, 'Send to JANE DOE');
    });

    test('a transfer with a custom label ("Fuel") is still a transfer', () {
      final r = resultOf(palm, [
        [at(25), 'Stamp Duty', 50, 0],
        [at(20), 'Fuel', 5000, 0],
        [at(0), 'Send to JANE DOE', 50000, 0],
      ]);
      final c = classifyStatement(r);
      expect(c.feeGroups.length, 1);
      expect(c.feeGroups.first.parent.description, 'Fuel');
    });

    test('a fee with no transfer in the last 60 seconds is left unlinked and reported', () {
      final r = resultOf(palm, [
        [at(90), 'Stamp Duty', 50, 0],
        [at(0), 'Send to JANE DOE', 50000, 0],
      ]);
      final c = classifyStatement(r);
      expect(c.feeGroups, isEmpty);
      expect(c.unlinkedFees.length, 1);
      expect(c.unlinkedFees.first.kind, TxnKind.fee);
      expect(c.unlinkedFees.first.groupRef, isNull);
      expect(c.issues.length, 1);
      expect(c.issues.first.sheetRow, 2);
    });

    test('a fee dated before the transfer is not linked to it', () {
      final r = resultOf(palm, [
        [at(0), 'Send to JANE DOE', 50000, 0],
        [at(-5), 'Stamp Duty', 50, 0],
      ]);
      expect(classifyStatement(r).feeGroups, isEmpty);
    });

    test('savings deposits are never the parent of a fee', () {
      final r = resultOf(palm, [
        [at(10), 'Stamp Duty', 50, 0],
        [at(5), 'Target Savings Auto Deposit', 446.43, 0],
        [at(0), 'Send to JANE DOE', 50000, 0],
      ]);
      final c = classifyStatement(r);
      expect(c.feeGroups.first.parent.description, 'Send to JANE DOE');
    });

    test('the nearest earlier transfer wins when two are in range', () {
      final r = resultOf(palm, [
        [at(12), 'Stamp Duty', 50, 0],
        [at(6), 'Send to SECOND PAYEE', 20000, 0],
        [at(0), 'Send to FIRST PAYEE', 15000, 0],
      ]);
      expect(classifyStatement(r).feeGroups.first.parent.counterparty,
          'SECOND PAYEE');
    });
  });

  group('kinds', () {
    test('savings rows are savings; a payee called Savings is still an expense', () {
      final r = resultOf(palm, [
        [at(0), 'Target Savings Auto Deposit', 446.43, 0],
        [at(1), 'Send to SAVINGS CLUB LTD', 1000, 0],
        [at(2), 'Top up Airtime', 200, 0],
      ]);
      classifyStatement(r);
      expect(r.transactions[0].kind, TxnKind.savings);
      expect(r.transactions[1].kind, TxnKind.expense);
      expect(r.transactions[2].kind, TxnKind.expense);
    });

    test('skip patterns are editable', () {
      final r = resultOf(palm, [
        [at(0), 'Top up Airtime', 200, 0],
        [at(1), 'Target Savings Auto Deposit', 446.43, 0],
      ]);
      classifyStatement(r, options: const ClassifyOptions(skipPatterns: ['airtime']));
      expect(r.transactions[0].kind, TxnKind.savings);
      expect(r.transactions[1].kind, TxnKind.expense);
    });

    test('credits are inflows', () {
      final r = resultOf(palm, [
        [at(0), 'Received from SOMEONE', 0, 7000],
      ]);
      classifyStatement(r);
      expect(r.transactions.first.kind, TxnKind.inflow);
    });

    test('a transfer to the owner is an owner transfer, whatever the word order', () {
      final r = resultOf(palm, [
        [at(0), 'Send to PHIL EFUA AIJENOMWEHI', 5000, 0],
        [at(1), 'Send to AIJENOMWEHI PHIL EFUA', 3000, 0],
        [at(2), 'Send to AIJENOMWEHI PHIL', 3000, 0],
      ]);
      classifyStatement(r,
          options: const ClassifyOptions(ownerNames: ['Aijenomwehi Phil Efua']));
      expect(r.transactions[0].kind, TxnKind.ownerTransfer);
      expect(r.transactions[1].kind, TxnKind.ownerTransfer);
      expect(r.transactions[2].kind, TxnKind.expense);
    });

    test('name matching ignores order, case and punctuation', () {
      expect(sameNameTokens('PHIL EFUA AIJENOMWEHI', 'aijenomwehi, phil efua'), isTrue);
      expect(sameNameTokens('PHIL EFUA', 'PHIL EFUA AIJENOMWEHI'), isFalse);
      expect(sameNameTokens('', ''), isFalse);
    });

    test('running it twice gives the same answer', () {
      final r = resultOf(palm, [
        [at(8), 'Stamp Duty', 50, 0],
        [at(0), 'Send to JANE DOE', 50000, 0],
        [at(-30), 'Target Savings Auto Deposit', 446.43, 0],
      ]);
      classifyStatement(r);
      final first = [for (final t in r.transactions) '${t.kind.name}|${t.groupRef}'];
      classifyStatement(r);
      expect([for (final t in r.transactions) '${t.kind.name}|${t.groupRef}'], first);
    });
  });

  group('Providus: payee and narration', () {
    List<ParsedTxn> run(String description, {String? name = customer}) {
      final r = resultOf(prov, [
        [DateTime(2026, 8, 3), description, 5000, 0],
      ], customer: name);
      classifyStatement(r);
      return r.transactions;
    }

    test('spaced-out sender followed by a narration', () {
      final t = run(outward(1, 'JOHN DOE', narration: 'Fuel for generator')).first;
      expect(t.counterparty, 'JOHN DOE');
      expect(t.narration, 'Fuel for generator');
    });

    test('no narration gives null', () {
      final t = run(outward(1, 'JOHN DOE')).first;
      expect(t.counterparty, 'JOHN DOE');
      expect(t.narration, isNull);
    });

    test('sender cut short by the bank', () {
      final t = run(outward(1, 'JOHN DOE', s: 'P R I N T I V E R S E LIMI', narration: 'Data')).first;
      expect(t.narration, 'Data');
      final u = run(outward(1, 'JOHN DOE', s: 'P R I N T I V E R S E LIMIT')).first;
      expect(u.narration, isNull);
    });

    test('a narration that starts with the next letter of a cut-short name stays whole', () {
      final t = run(outward(1, 'JOHN DOE', s: 'P R I N T I V E R S E LIMI', narration: 'Tools')).first;
      expect(t.narration, 'Tools');
    });

    test('sender written without spaces', () {
      final t = run(outward(1, 'JOHN DOE', s: 'PRINTIVERSE LIMITED', narration: 'Fuel')).first;
      expect(t.narration, 'Fuel');
    });

    test('without the account name the narration is left empty, not guessed', () {
      final t = run(outward(1, 'JOHN DOE', narration: 'Fuel'), name: null).first;
      expect(t.counterparty, 'JOHN DOE');
      expect(t.narration, isNull);
    });

    test('a sender that is not the account holder gives no narration', () {
      final t = run(outward(1, 'JOHN DOE', s: 'SOMEBODY ELSE', narration: 'Fuel')).first;
      expect(t.counterparty, 'JOHN DOE');
      expect(t.narration, isNull);
    });

    test('rows without a "|" have no payee', () {
      final t = run('MISC. SMS ALERT CHARGE for 1st - 31stJUL 2026').first;
      expect(t.counterparty, isNull);
      expect(t.narration, isNull);
    });
  });

  group('Providus: fees tied to the transfer by reference', () {
    ParseResult statement() => resultOf(prov, [
          [DateTime(2026, 8, 3), outward(1, 'JOHN DOE', narration: 'Fuel'), 20000, 0],
          [DateTime(2026, 8, 3), 'COMMISSION ON OUTWARD TRANSFER/${ref(1)}', 25, 0],
          [DateTime(2026, 8, 3), 'STAMP DUTY CHARGE/${ref(1)}', 50, 0],
          [DateTime(2026, 8, 3), 'VAT ON COMMISSION/${ref(1)}', 1.88, 0],
          [DateTime(2026, 8, 4), outward(2, 'ANNA BELLO'), 3000, 0],
          [DateTime(2026, 8, 4), 'COMMISSION ON OUTWARD TRANSFER/${ref(2)}', 10, 0],
          [DateTime(2026, 8, 4), 'VAT ON COMMISSION/${ref(2)}', 0.75, 0],
          [DateTime(2026, 8, 5), 'MISC. SMS ALERT CHARGE for 1st - 31stJUL 2026', 12.5, 0],
          [DateTime(2026, 8, 5), 'VALUE ADDED TAX ON SMS', 0.94, 0],
          [DateTime(2026, 8, 6), 'INWARD TRANSFER (N) FROM BANK A/ SOMEONE-Tf/${ref(3)}', 0, 9000],
        ], customer: customer);

    test('each transfer gets its commission, stamp duty and VAT', () {
      final c = classifyStatement(statement());
      expect(c.feeGroups.length, 2);
      expect(c.feeGroups[0].ref, ref(1));
      expect(c.feeGroups[0].fees.length, 3);
      expect(c.feeGroups[0].feeTotal, closeTo(76.88, 0.001));
      expect(c.feeGroups[1].fees.length, 2);
      expect(c.feeGroups[1].parent.counterparty, 'ANNA BELLO');
      expect(c.unlinkedFees, isEmpty);
      expect(c.count(TxnKind.fee), 5);
    });

    test('charges without a reference stay ordinary expenses', () {
      final r = statement();
      classifyStatement(r);
      expect(r.transactions[7].kind, TxnKind.expense);
      expect(r.transactions[8].kind, TxnKind.expense);
    });

    test('an inward transfer with a reference is just an inflow', () {
      final r = statement();
      final c = classifyStatement(r);
      expect(r.transactions[9].kind, TxnKind.inflow);
      expect(r.transactions[9].groupRef, isNull);
      expect(c.reversalGroups, isEmpty);
    });

    test('a fee whose transfer is in an earlier statement is reported', () {
      final r = resultOf(prov, [
        [DateTime(2026, 8, 3), 'STAMP DUTY CHARGE/${ref(9)}', 50, 0],
      ], customer: customer);
      final c = classifyStatement(r);
      expect(c.unlinkedFees.length, 1);
      expect(c.feeGroups, isEmpty);
      expect(c.issues.length, 1);
    });

    test('the file can be newest first or oldest first', () {
      final r = statement();
      final reversed = ParseResult(
        profile: r.profile,
        sheetName: r.sheetName,
        headerRow: r.headerRow,
        metadata: r.metadata,
        transactions: [
          for (var i = 0; i < r.transactions.length; i++)
            ParsedTxn(
              index: i,
              sourceRow: i + 2,
              date: r.transactions[r.transactions.length - 1 - i].date,
              description: r.transactions[r.transactions.length - 1 - i].description,
              debit: r.transactions[r.transactions.length - 1 - i].debit,
              credit: r.transactions[r.transactions.length - 1 - i].credit,
            ),
        ],
        printed: r.printed,
        issues: const [],
      );
      final c = classifyStatement(reversed);
      expect(c.feeGroups.length, 2);
      expect(c.count(TxnKind.fee), 5);
    });
  });

  group('Providus: reversals', () {
    // A 30,000 transfer with 25 + 50 + 1.88 of charges, all reversed as
    // 30,000 + 26.88 + 50.00 (the bank splits it differently).
    List<Row> reversedTransfer() => [
          [DateTime(2026, 8, 3), outward(7, 'JOHN DOE', narration: 'Rent'), 30000, 0],
          [DateTime(2026, 8, 3), 'COMMISSION ON OUTWARD TRANSFER/${ref(7)}', 25, 0],
          [DateTime(2026, 8, 3), 'STAMP DUTY CHARGE/${ref(7)}', 50, 0],
          [DateTime(2026, 8, 3), 'VAT ON COMMISSION/${ref(7)}', 1.88, 0],
          [DateTime(2026, 8, 4), 'REVERSAL E-BRANCH/EXTERNAL CHANNELS OUTWARD TRANSFER /${ref(7)}', 0, 30000],
          [DateTime(2026, 8, 4), 'REVERSAL OF ENTRY ${ref(7)}/PRV: To GTBank|JOHN DOE', 0, 26.88],
          [DateTime(2026, 8, 4), 'REVERSAL E-BRANCH/EXTERNAL CHANNELS STAMP DUTY /${ref(7)}', 0, 50],
          [DateTime(2026, 8, 5), outward(8, 'ANNA BELLO'), 4000, 0],
        ];

    test('a transfer and its charges that came back in full leave the expenses', () {
      final r = resultOf(prov, reversedTransfer(), customer: customer);
      final c = classifyStatement(r);
      expect(c.reversalGroups.length, 1);
      final g = c.reversalGroups.first;
      expect(g.status, ReversalStatus.netted);
      expect(g.debitTotal, closeTo(30076.88, 0.0001));
      expect(g.reversalTotal, closeTo(30076.88, 0.0001));
      expect(g.net, 0);
      for (var i = 0; i < 7; i++) {
        expect(r.transactions[i].kind, TxnKind.reversal);
        expect(r.transactions[i].groupRef, ref(7));
      }
      // The unrelated transfer is untouched.
      expect(r.transactions[7].kind, TxnKind.expense);
      expect(c.count(TxnKind.expense), 1);
      expect(c.issues, isEmpty);
    });

    test('the reference can be at the start or the end of the reversal text', () {
      final r = resultOf(prov, reversedTransfer(), customer: customer);
      final c = classifyStatement(r);
      expect(c.reversalGroups.first.reversals.length, 3);
    });

    test('a reversal that returns only part is flagged and nothing is dropped', () {
      final rows = reversedTransfer()..removeAt(5)..removeAt(5);
      final r = resultOf(prov, rows, customer: customer);
      final c = classifyStatement(r);
      expect(c.reversalGroups.first.status, ReversalStatus.partial);
      expect(c.reversalGroups.first.net, closeTo(76.88, 0.0001));
      expect(r.transactions[0].kind, TxnKind.expense);
      expect(r.transactions[1].kind, TxnKind.fee);
      expect(r.transactions[4].kind, TxnKind.reversal);
      expect(c.issues.length, 1);
    });

    test('a reversal whose transfer is in an earlier statement is shown unmatched', () {
      final r = resultOf(prov, [
        [DateTime(2026, 8, 4), 'REVERSAL OF ENTRY ${ref(42)}/PRV: To GTBank|JOHN DOE', 0, 5000],
      ], customer: customer);
      final c = classifyStatement(r);
      expect(c.reversalGroups.length, 1);
      expect(c.reversalGroups.first.status, ReversalStatus.unmatched);
      expect(r.transactions.first.kind, TxnKind.reversal);
      expect(c.issues.length, 1);
    });

    test('a reversal with no reference at all is unmatched, not lost', () {
      final r = resultOf(prov, [
        [DateTime(2026, 8, 4), 'REVERSAL OF SOMETHING', 0, 100],
      ], customer: customer);
      final c = classifyStatement(r);
      expect(c.reversalGroups.first.status, ReversalStatus.unmatched);
      expect(r.transactions.first.kind, TxnKind.reversal);
    });

    test('a difference of one kobo still counts as netted, two does not', () {
      ParseResult withReversal(double back) => resultOf(prov, [
            [DateTime(2026, 8, 3), outward(6, 'JOHN DOE'), 100, 0],
            [DateTime(2026, 8, 4), 'REVERSAL OF ENTRY ${ref(6)}/PRV', 0, back],
          ], customer: customer);
      expect(classifyStatement(withReversal(99.99)).reversalGroups.first.status,
          ReversalStatus.netted);
      expect(classifyStatement(withReversal(99.98)).reversalGroups.first.status,
          ReversalStatus.partial);
    });

    test('totals are compared to the kobo, so rounding noise does not split a group', () {
      final r = resultOf(prov, [
        [DateTime(2026, 8, 3), outward(5, 'JOHN DOE'), 0.1, 0],
        [DateTime(2026, 8, 3), 'COMMISSION ON OUTWARD TRANSFER/${ref(5)}', 0.2, 0],
        [DateTime(2026, 8, 4), 'REVERSAL OF ENTRY ${ref(5)}/PRV', 0, 0.3],
      ], customer: customer);
      expect(classifyStatement(r).reversalGroups.first.status, ReversalStatus.netted);
    });
  });
}
