import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_generator/features/statement_import/bank_profile.dart';
import 'package:receipt_generator/features/statement_import/models/parsed_txn.dart';
import 'package:receipt_generator/features/statement_import/profile_detector.dart';
import 'package:receipt_generator/features/statement_import/raw_sheet.dart';
import 'package:receipt_generator/features/statement_import/statement_parser.dart';
import 'package:receipt_generator/features/statement_import/statement_validator.dart';

import 'support/statement_fixtures.dart';

/// Full-size checks against the real PalmPay and Providus exports. The files
/// hold personal data, so they are not in the repo: copy them into
/// test/private_fixtures (git-ignored). Without them these tests are skipped.
///
/// No names or account numbers are asserted here, only counts and totals.
void main() {
  final profiles = [
    BankProfile.fromJsonString(
        _read('assets/statement_profiles/palmpay_xlsx.json')),
    BankProfile.fromJsonString(
        _read('assets/statement_profiles/providus_xlsx.json')),
  ];

  final palmSheets = loadPrivateXlsx('PalmPay_Statement_07012026_11292026.xlsx');
  final provSheets = loadPrivateXlsx('statement_xlsx.xlsx');

  Object skipIf(List<RawSheet>? s) => s == null ? missingFixtureNote : false;

  List<ParsedTxn> where(ParseResult r, bool Function(ParsedTxn) f) =>
      r.transactions.where(f).toList();
  double sum(Iterable<ParsedTxn> t) =>
      t.fold<double>(0, (s, x) => s + x.debit + x.credit);
  bool starts(ParsedTxn t, String prefix) =>
      t.description.toUpperCase().startsWith(prefix.toUpperCase());

  group('PalmPay xlsx', () {
    late ParseResult r;
    if (palmSheets != null) {
      final match = detectProfile(palmSheets, profiles)!;
      r = parseStatement(match);
    }

    test('is recognised, header on row 1', () {
      final m = detectProfile(palmSheets!, profiles)!;
      expect(m.profile.id, 'palmpay_xlsx');
      expect(r.headerRow, 1);
    }, skip: skipIf(palmSheets));

    test('421 rows, money out 1,258,021.70, money in 0, nothing unread', () {
      expect(r.transactions.length, 421);
      expect(r.debitCount, 421);
      expect(r.creditCount, 0);
      expect(r.totalDebit, closeTo(1258021.70, 0.005));
      expect(r.totalCredit, 0);
      expect(r.issues, isEmpty);
    }, skip: skipIf(palmSheets));

    test('breakdown by kind of row', () {
      final savings = where(r, (t) => t.description.contains('Savings'));
      expect(savings.length, 140);
      expect(sum(savings), closeTo(62500.20, 0.005));

      final sendTo = where(r, (t) => starts(t, 'Send to '));
      expect(sendTo.length, 112);
      expect(sum(sendTo), closeTo(1099700.50, 0.005));

      // "Fuel" is a bank-supplied label on a transfer-type row; with it the
      // transfer group is 113 rows and 1,104,700.50.
      final fuel = where(r, (t) => t.description == 'Fuel');
      expect(fuel.length, 1);
      expect(sum(fuel), 5000);
      expect(sum(sendTo) + sum(fuel), closeTo(1104700.50, 0.005));

      final airtime = where(r, (t) => t.description == 'Top up Airtime');
      expect(airtime.length, 101);
      expect(sum(airtime), closeTo(25380, 0.005));

      final data = where(r, (t) => t.description == 'Buy Data bundle');
      expect(data.length, 35);
      expect(sum(data), closeTo(60893, 0.005));

      final fees = where(
          r,
          (t) =>
              t.description == 'Stamp Duty' ||
              t.description == 'Electronic Money Transfer Levy');
      expect(fees.length, 31);
      expect(sum(fees), closeTo(1550, 0.005));

      final power = where(r, (t) => t.description == 'Electricity');
      expect(power.length, 1);
      expect(sum(power), closeTo(2998, 0.005));
    }, skip: skipIf(palmSheets));

    test('every row has a bank ID and a full timestamp', () {
      expect(r.transactions.every((t) => t.bankRef != null), isTrue);
      expect(r.transactions.any((t) => t.date.hour != 0 || t.date.minute != 0), isTrue);
      expect(r.transactions.first.date, DateTime(2026, 11, 29, 7, 0, 33));
      expect(r.transactions.last.date, DateTime(2026, 7, 1, 0, 27, 35));
    }, skip: skipIf(palmSheets));

    test('no fingerprint collisions', () {
      final keys = r.transactions.map((t) => t.fingerprintSource('palmpay')).toSet();
      expect(keys.length, r.transactions.length);
    }, skip: skipIf(palmSheets));

    test('validation has nothing to flag beyond the "cannot cross-check" note', () {
      final report = validateStatement(r);
      expect(report.hasErrors, isFalse);
      expect(report.hasWarnings, isFalse);
    }, skip: skipIf(palmSheets));
  });

  group('Providus xlsx', () {
    late ParseResult r;
    if (provSheets != null) {
      r = parseStatement(detectProfile(provSheets, profiles)!);
    }

    test('is recognised, header on row 9, metadata read', () {
      final m = detectProfile(provSheets!, profiles)!;
      expect(m.profile.id, 'providus_xlsx');
      expect(r.headerRow, 9);
      expect(r.metadata.customerName, isNotNull);
      expect(r.metadata.accountNumber, isNotNull);
      expect(r.metadata.currency, 'NGN');
      expect(r.metadata.openingBalance, 0);
      expect(r.metadata.closingBalance, closeTo(362530.35, 0.005));
    }, skip: skipIf(provSheets));

    test('447 rows: 267 debits, 180 credits, row sums', () {
      expect(r.transactions.length, 447);
      expect(r.debitCount, 267);
      expect(r.creditCount, 180);
      expect(r.totalDebit, closeTo(1868167.17, 0.005));
      expect(r.totalCredit, closeTo(2230697.52, 0.005));
      expect(r.issues, isEmpty);
    }, skip: skipIf(provSheets));

    test('the footer and disclaimer are not read as transactions', () {
      expect(r.transactions.last.date, DateTime(2026, 11, 28));
      expect(r.transactions.first.date, DateTime(2026, 7, 30));
    }, skip: skipIf(provSheets));

    test('running balance never breaks and ends at the closing balance', () {
      final report = validateStatement(r);
      expect(report.balanceMismatchRows, isEmpty);
      expect(report.has('balance_mismatch'), isFalse);
      expect(report.has('closing_mismatch'), isFalse);
      expect(r.transactions.last.balance, closeTo(362530.35, 0.005));
    }, skip: skipIf(provSheets));

    test('printed totals and counts are read from the footer', () {
      expect(r.printed.debitCount, 267);
      expect(r.printed.creditCount, 180);
      expect(r.printed.totalDebit, isNotNull);
      expect(r.printed.totalCredit, isNotNull);
      // Hard errors only. Printed totals are a soft warning by design, and
      // other exports from this bank have printed totals that do not match.
      expect(validateStatement(r).hasErrors, isFalse);
    }, skip: skipIf(provSheets));

    test('row mix by description', () {
      expect(where(r, (t) => starts(t, 'OUTWARD TRANSFER')).length, 69);
      expect(where(r, (t) => starts(t, 'COMMISSION')).length, 69);
      expect(where(r, (t) => starts(t, 'STAMP DUTY')).length, 47);
      expect(where(r, (t) => starts(t, 'VAT')).length, 69);
      expect(where(r, (t) => starts(t, 'REVERSAL')).length, 15);
      expect(where(r, (t) => starts(t, 'MISC. SMS ALERT')).length, 4);
      expect(where(r, (t) => starts(t, 'ACCOUNT MAINT')).length, 3);
      expect(where(r, (t) => starts(t, 'VALUE ADDED TAX')).length, 3);
      expect(where(r, (t) => starts(t, 'SUBSCRIPTION')).length, 2);
      expect(where(r, (t) => starts(t, 'LEGAL SEARCH FEES')).length, 1);
    }, skip: skipIf(provSheets));

    test('no fingerprint collisions (the running balance separates look-alikes)', () {
      final keys = r.transactions.map((t) => t.fingerprintSource('providus')).toSet();
      expect(keys.length, r.transactions.length);
    }, skip: skipIf(provSheets));
  });
}

String _read(String path) => File(path).readAsStringSync();
