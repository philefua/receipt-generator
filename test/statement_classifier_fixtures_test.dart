import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_generator/features/statement_import/bank_profile.dart';
import 'package:receipt_generator/features/statement_import/models/parsed_txn.dart';
import 'package:receipt_generator/features/statement_import/models/txn_group.dart';
import 'package:receipt_generator/features/statement_import/profile_detector.dart';
import 'package:receipt_generator/features/statement_import/raw_sheet.dart';
import 'package:receipt_generator/features/statement_import/statement_classifier.dart';
import 'package:receipt_generator/features/statement_import/statement_parser.dart';

import 'support/statement_fixtures.dart';

/// I-2 checks against the real PalmPay and Providus exports (see
/// statement_import_fixtures_test.dart: the files live in the git-ignored
/// test/private_fixtures folder, and these tests are skipped without them).
///
/// Only counts, totals and structure are asserted, never names or numbers.
BankProfile profileFile(String name) => BankProfile.fromJsonString(
    File('assets/statement_profiles/$name.json').readAsStringSync());

void main() {
  final profiles = [profileFile('palmpay_xlsx'), profileFile('providus_xlsx')];

  final palmSheets = loadPrivateXlsx('PalmPay_Statement_07012026_11292026.xlsx');
  final provSheets = loadPrivateXlsx('statement_xlsx.xlsx');

  Object skipIf(List<RawSheet>? s) => s == null ? missingFixtureNote : false;

  ParseResult parse(List<RawSheet> sheets) =>
      parseStatement(detectProfile(sheets, profiles)!);

  Iterable<ParsedTxn> ofKind(ClassificationResult c, TxnKind k) =>
      c.transactions.where((t) => t.kind == k);

  group('PalmPay xlsx classification', () {
    late ParseResult r;
    late ClassificationResult c;
    if (palmSheets != null) {
      r = parse(palmSheets);
      c = classifyStatement(r);
    }

    test('all 31 fee rows are tied to a transfer, none more than 28 s later', () {
      expect(c.count(TxnKind.fee), 31);
      expect(c.unlinkedFees, isEmpty);
      expect(c.feeGroups.fold<int>(0, (s, g) => s + g.fees.length), 31);
      for (final g in c.feeGroups) {
        for (final f in g.fees) {
          final seconds = f.date.difference(g.parent.date).inSeconds;
          expect(seconds >= 0 && seconds <= 28, isTrue);
        }
      }
      expect(c.amountOf(TxnKind.fee), closeTo(1550, 0.005));
    }, skip: skipIf(palmSheets));

    test('a fee is never tied to airtime, data, electricity or savings', () {
      for (final g in c.feeGroups) {
        final d = g.parent.description;
        expect(d == 'Top up Airtime' || d == 'Buy Data bundle' || d == 'Electricity' || d.contains('Savings'),
            isFalse);
      }
    }, skip: skipIf(palmSheets));

    test('the payee is read from all 112 "Send to" rows', () {
      final withPayee = c.transactions.where((t) => t.counterparty != null);
      expect(withPayee.length, 112);
    }, skip: skipIf(palmSheets));

    test('140 savings rows, and the rest is 250 expenses', () {
      expect(c.count(TxnKind.savings), 140);
      expect(c.amountOf(TxnKind.savings), closeTo(62500.20, 0.005));
      expect(c.count(TxnKind.expense), 250);
      expect(c.count(TxnKind.inflow), 0);
      expect(c.count(TxnKind.reversal), 0);
      expect(c.reversalGroups, isEmpty);
    }, skip: skipIf(palmSheets));

    test('every row is still there', () {
      expect(c.transactions.length, 421);
      expect(c.transactions.length, r.transactions.length);
    }, skip: skipIf(palmSheets));
  });

  group('Providus xlsx classification', () {
    late ParseResult r;
    late ClassificationResult c;
    if (provSheets != null) {
      r = parse(provSheets);
      c = classifyStatement(r);
    }

    bool starts(ParsedTxn t, String p) =>
        t.description.toUpperCase().startsWith(p.toUpperCase());

    test('69 transfers each have their charges tied to them by reference', () {
      expect(c.feeGroups.length, 69);
      expect(c.unlinkedFees, isEmpty);
      // 69 commission + 47 stamp duty + 69 VAT. The charges of a transfer that
      // was reversed in full leave with it, so they are no longer "fee" rows.
      expect(c.feeGroups.fold<int>(0, (s, g) => s + g.fees.length), 185);
      final reversedFees = c.feeGroups
          .where((g) => g.parent.kind == TxnKind.reversal)
          .fold<int>(0, (s, g) => s + g.fees.length);
      expect(c.count(TxnKind.fee) + reversedFees, 185);
      for (final g in c.feeGroups) {
        expect(g.fees.isNotEmpty, isTrue);
        expect(starts(g.parent, 'OUTWARD TRANSFER'), isTrue);
      }
    }, skip: skipIf(provSheets));

    test('the 4 reversed transfers net to zero and leave the expenses', () {
      expect(c.reversalGroups.length, 4);
      for (final g in c.reversalGroups) {
        expect(g.status, ReversalStatus.netted);
        expect(g.net.abs() < 0.015, isTrue);
        for (final t in [...g.debits, ...g.reversals]) {
          expect(t.kind, TxnKind.reversal);
        }
      }
      final reversalRows = c.transactions.where((t) => starts(t, 'REVERSAL'));
      expect(reversalRows.length, 15);
      expect(reversalRows.every((t) => t.kind == TxnKind.reversal), isTrue);
      expect(c.issues, isEmpty);
    }, skip: skipIf(provSheets));

    test('no reversed transfer survives as an expense', () {
      final reversedRefs = {for (final g in c.reversalGroups) g.ref};
      final survivors = c.transactions.where((t) =>
          t.groupRef != null &&
          reversedRefs.contains(t.groupRef) &&
          (t.kind == TxnKind.expense || t.kind == TxnKind.fee));
      expect(survivors, isEmpty);
      expect(ofKind(c, TxnKind.expense).where((t) => starts(t, 'OUTWARD TRANSFER')).length, 65);
    }, skip: skipIf(provSheets));

    test('the 13 other debits stay expenses; credits that are not reversals are inflows', () {
      expect(c.count(TxnKind.expense), 78); // 65 transfers + 13 others
      expect(c.count(TxnKind.inflow), 165); // 180 credits - 15 reversal credits
      expect(c.count(TxnKind.savings), 0);
      expect(c.count(TxnKind.ownerTransfer), 0);
    }, skip: skipIf(provSheets));

    test('every outward transfer has a payee, and no narration starts with the sender name', () {
      final transfers = c.transactions.where((t) => starts(t, 'OUTWARD TRANSFER'));
      expect(transfers.length, 69);
      expect(transfers.every((t) => t.counterparty != null), isTrue);
      for (final t in c.transactions) {
        final n = t.narration?.toUpperCase();
        if (n == null) continue;
        expect(n.startsWith('LIMI') || n.startsWith('LIMITED'), isFalse);
      }
    }, skip: skipIf(provSheets));

    test('every row is still there', () {
      expect(c.transactions.length, 447);
      expect(c.transactions.length, r.transactions.length);
    }, skip: skipIf(provSheets));
  });
}
