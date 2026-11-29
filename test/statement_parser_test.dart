import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_generator/features/statement_import/bank_profile.dart';
import 'package:receipt_generator/features/statement_import/built_in_profiles.dart';
import 'package:receipt_generator/features/statement_import/models/parsed_txn.dart';
import 'package:receipt_generator/features/statement_import/profile_detector.dart';
import 'package:receipt_generator/features/statement_import/raw_sheet.dart';
import 'package:receipt_generator/features/statement_import/readers/csv_reader.dart';
import 'package:receipt_generator/features/statement_import/statement_parser.dart';
import 'package:receipt_generator/features/statement_import/statement_validator.dart';

BankProfile profileFile(String name) => BankProfile.fromJsonString(
    File('assets/statement_profiles/$name.json').readAsStringSync());

/// A PalmPay-shaped sheet with invented data: header in row 1, everything
/// stored as text, newest first, the Money In column left empty.
RawSheet palmSheet() => const RawSheet('Transactions', [
      ['Transaction Date', 'Transaction Detail', 'Money In', 'Money Out', 'Transaction ID'],
      ['11/26/2026 11:09:58 PM', 'Stamp Duty', null, '-50.00', '202611262142095871598695265'],
      ['11/26/2026 11:09:50 PM', 'Send to JANE DOE', null, '-50,000.00', '033ejsb03a01'],
      ['11/26/2026 08:59:39 PM', 'Top up Airtime', null, '-200.00', '133ejma17202'],
      ['11/26/2026 07:00:37 AM', 'Target Savings Auto Deposit', null, '-446.43', 'x4ts2wr5bx1a0020261126'],
    ]);

/// A Providus-shaped sheet with invented data: merged title and account
/// details above the header, mixed cell types, a footer under the table.
RawSheet providusSheet({
  double closing = 10938,
  List<Object?>? thirdRow,
  int debitCount = 2,
  double totalDebit = 1062,
}) =>
    RawSheet('Statement', [
      ['STATEMENT OF ACCOUNT'],
      [],
      ['CUST. NAME', 'ACME TRADING LIMITED', 'START DATE', '01-08-2026'],
      ['ADDRESS', '1 SAMPLE ROAD', 'END DATE', '31-08-2026'],
      ['ACC. NO.', '0123456789', 'OPENING BAL.', 0],
      ['ACC. TYPE', 'CURRENT', 'CLOSING BAL.', closing],
      ['CURRENCY', 'NGN'],
      [],
      ['TXN DATE', 'VAL DATE', 'REMARKS', 'DEBIT', 'CREDIT', 'BALANCE'],
      ['02-08-2026', '31-08-2026', 'INWARD TRANSFER (N) FROM BANK A/ SOMEONE-Tf/000015260802140453000002082268', '', 12000, 12000],
      ['03-08-2026', '31-08-2026', 'MISC. SMS ALERT CHARGE for 1st - 31stJUL 2026', 12.5, '', 11987.5],
      thirdRow ?? ['05-08-2026', '31-08-2026', 'ACCOUNT MAINTENANCE FEE', 1049.5, '', closing],
      [],
      ['TOTAL DEBIT', totalDebit],
      ['TOTAL CREDIT', 12000],
      ['DEB. COUNT', debitCount],
      ['CRED. COUNT', 1],
      [],
      ['This is a computer generated statement requiring no signature.'],
      ['PRINTED BY:', 'SOMEONE', '31-08-2026 10:00'],
    ]);

ParseResult parsePalm() {
  final m = detectProfile([palmSheet()], [profileFile('palmpay_xlsx'), profileFile('providus_xlsx')])!;
  return parseStatement(m);
}

ParseResult parseProvidus({
  double closing = 10938,
  List<Object?>? thirdRow,
  int debitCount = 2,
  double totalDebit = 1062,
}) {
  final sheet = providusSheet(
      closing: closing, thirdRow: thirdRow, debitCount: debitCount, totalDebit: totalDebit);
  final m = detectProfile([sheet], [profileFile('palmpay_xlsx'), profileFile('providus_xlsx')])!;
  return parseStatement(m);
}

void main() {
  group('built-in profiles', () {
    test('every profile file is listed, and every listed file loads', () {
      final onDisk = Directory('assets/statement_profiles')
          .listSync()
          .whereType<File>()
          .map((f) => f.path.replaceAll('\\', '/'))
          .where((p) => p.endsWith('.json'))
          .toList()
        ..sort();
      expect(onDisk, [...builtInProfileAssets]..sort());
      for (final path in builtInProfileAssets) {
        expect(() => BankProfile.fromJsonString(File(path).readAsStringSync()), returnsNormally);
      }
    });

    test('profile ids are unique', () {
      final ids = [
        for (final p in builtInProfileAssets)
          BankProfile.fromJsonString(File(p).readAsStringSync()).id,
      ];
      expect(ids.toSet().length, ids.length);
    });

    test('a profile from a newer schema is refused with a clear message', () {
      final json = jsonDecode(File('assets/statement_profiles/palmpay_xlsx.json').readAsStringSync())
          as Map<String, dynamic>;
      json['schemaVersion'] = 99;
      expect(() => BankProfile.fromJson(json), throwsA(isA<FormatException>()));
    });

    test('a profile missing its columns is refused', () {
      final json = jsonDecode(File('assets/statement_profiles/palmpay_xlsx.json').readAsStringSync())
          as Map<String, dynamic>;
      json.remove('columns');
      expect(() => BankProfile.fromJson(json), throwsA(isA<FormatException>()));
      expect(() => BankProfile.fromJsonString('not json'), throwsA(isA<FormatException>()));
    });
  });

  group('profile detection', () {
    final profiles = [profileFile('palmpay_xlsx'), profileFile('providus_xlsx')];

    test('PalmPay header is found in row 1', () {
      final m = detectProfile([palmSheet()], profiles)!;
      expect(m.profile.id, 'palmpay_xlsx');
      expect(m.headerRow, 0);
    });

    test('Providus header is found under the account details', () {
      final m = detectProfile([providusSheet()], profiles)!;
      expect(m.profile.id, 'providus_xlsx');
      expect(m.headerRow, 8);
    });

    test('header names match regardless of case and spacing', () {
      final sheet = const RawSheet('S', [
        ['  transaction date ', 'TRANSACTION  DETAIL', 'money in', 'Money Out', 'transaction id'],
      ]);
      expect(detectProfile([sheet], profiles)!.profile.id, 'palmpay_xlsx');
    });

    test('an unknown layout is not guessed', () {
      final sheet = const RawSheet('S', [
        ['Date', 'Narration', 'Amount'],
        ['01/01/2026', 'x', 5],
      ]);
      expect(detectProfile([sheet], profiles), isNull);
    });

    test('the second sheet is searched too', () {
      final other = const RawSheet('Cover', [
        ['Nothing here'],
      ]);
      final m = detectProfile([other, palmSheet()], profiles)!;
      expect(m.sheet.name, 'Transactions');
    });
  });

  group('parsing a PalmPay-shaped sheet', () {
    test('reads text dates and amounts, keeps file order', () {
      final r = parsePalm();
      expect(r.transactions.length, 4);
      expect(r.issues, isEmpty);
      expect(r.headerRow, 1);

      final first = r.transactions.first;
      expect(first.date, DateTime(2026, 11, 26, 23, 9, 58));
      expect(first.description, 'Stamp Duty');
      expect(first.debit, 50);
      expect(first.credit, 0);
      expect(first.balance, isNull);
      expect(first.bankRef, '202611262142095871598695265');
      expect(first.sourceRow, 2);
      expect(first.index, 0);

      final transfer = r.transactions[1];
      expect(transfer.debit, 50000);
      expect(transfer.description, 'Send to JANE DOE');
    });

    test('totals and kinds', () {
      final r = parsePalm();
      expect(r.totalDebit, closeTo(50 + 50000 + 200 + 446.43, 0.001));
      expect(r.totalCredit, 0);
      expect(r.debitCount, 4);
      expect(r.creditCount, 0);
      expect(r.transactions.every((t) => t.kind == TxnKind.expense), isTrue);
    });

    test('a PalmPay sheet needs no balance or printed totals', () {
      final report = validateStatement(parsePalm());
      expect(report.hasErrors, isFalse);
      expect(report.has('no_checks'), isTrue);
    });
  });

  group('parsing a Providus-shaped sheet', () {
    test('stops at the footer and never reads the value date', () {
      final r = parseProvidus();
      expect(r.transactions.length, 3);
      expect(r.headerRow, 9);
      expect(r.transactions.first.date, DateTime(2026, 8, 2));
      expect(r.transactions.last.date, DateTime(2026, 8, 5));
    });

    test('mixed int, double and empty-string cells', () {
      final r = parseProvidus();
      final t = r.transactions;
      expect(t[0].debit, 0);
      expect(t[0].credit, 12000);
      expect(t[0].kind, TxnKind.inflow);
      expect(t[1].debit, closeTo(12.5, 0.001));
      expect(t[1].credit, 0);
      expect(t[1].kind, TxnKind.expense);
      expect(t[2].debit, closeTo(1049.5, 0.001));
      expect(t[0].balance, 12000);
      expect(t[1].balance, closeTo(11987.5, 0.001));
      expect(t[0].bankRef, isNull);
    });

    test('account details above the table', () {
      final m = parseProvidus().metadata;
      expect(m.customerName, 'ACME TRADING LIMITED');
      expect(m.accountNumber, '0123456789');
      expect(m.currency, 'NGN');
      expect(m.startDate, DateTime(2026, 8, 1));
      expect(m.endDate, DateTime(2026, 8, 31));
      expect(m.openingBalance, 0);
      expect(m.closingBalance, 10938);
    });

    test('totals printed under the table', () {
      final p = parseProvidus().printed;
      expect(p.totalDebit, 1062);
      expect(p.totalCredit, 12000);
      expect(p.debitCount, 2);
      expect(p.creditCount, 1);
    });

    test('a clean statement validates clean', () {
      final report = validateStatement(parseProvidus());
      expect(report.isClean, isTrue);
      expect(report.balanceMismatchRows, isEmpty);
    });
  });

  group('validation', () {
    test('a broken running balance is a hard error and names the row', () {
      final r = parseProvidus(
        thirdRow: ['05-08-2026', '31-08-2026', 'ACCOUNT MAINTENANCE FEE', 1049.5, '', 10000],
        closing: 10000,
      );
      final report = validateStatement(r);
      expect(report.hasErrors, isTrue);
      expect(report.has('balance_mismatch'), isTrue);
      expect(report.balanceMismatchRows, [12]);
    });

    test('a closing balance that does not match the last row is an error', () {
      final report = validateStatement(parseProvidus(
        closing: 99999,
        thirdRow: ['05-08-2026', '31-08-2026', 'ACCOUNT MAINTENANCE FEE', 1049.5, '', 10938],
      ));
      expect(report.has('closing_mismatch'), isTrue);
      expect(report.has('balance_mismatch'), isFalse);
      expect(report.hasErrors, isTrue);
    });

    test('a wrong printed row count is an error', () {
      final report = validateStatement(parseProvidus(debitCount: 3));
      expect(report.has('debit_count'), isTrue);
      expect(report.hasErrors, isTrue);
    });

    test('a wrong printed total is only a warning', () {
      final report = validateStatement(parseProvidus(totalDebit: 1068));
      expect(report.has('debit_total'), isTrue);
      expect(report.hasErrors, isFalse);
      expect(report.hasWarnings, isTrue);
    });

    test('a newest-first statement still passes the balance check', () {
      final profile = profileFile('providus_xlsx');
      final sheet = RawSheet('S', [
        ['TXN DATE', 'VAL DATE', 'REMARKS', 'DEBIT', 'CREDIT', 'BALANCE'],
        ['05-08-2026', 'x', 'C', 30, '', 70],
        ['04-08-2026', 'x', 'B', 20, '', 100],
        ['03-08-2026', 'x', 'A', '', 120, 120],
      ]);
      final r = parseStatement(ProfileMatch(profile, sheet, 0));
      expect(validateStatement(r).hasErrors, isFalse);
    });
  });

  group('rows that cannot be read are reported, not dropped quietly', () {
    test('unreadable amount', () {
      final r = parseProvidus(
        thirdRow: ['05-08-2026', '31-08-2026', 'ODD ROW', 'ten naira', '', 10938],
      );
      expect(r.transactions.length, 2);
      expect(r.issues.length, 1);
      expect(r.issues.first.sheetRow, 12);
      expect(validateStatement(r).hasWarnings, isTrue);
    });

    test('a row with no amount at all', () {
      final r = parseProvidus(
        thirdRow: ['05-08-2026', '31-08-2026', 'NOTE ONLY', '', '', 10938],
      );
      expect(r.issues.any((i) => i.message.contains('no amount')), isTrue);
    });

    test('a header with no rows under it', () {
      final sheet = const RawSheet('S', [
        ['Transaction Date', 'Transaction Detail', 'Money In', 'Money Out', 'Transaction ID'],
      ]);
      final m = detectProfile([sheet], [profileFile('palmpay_xlsx')])!;
      final r = parseStatement(m);
      expect(r.transactions, isEmpty);
      expect(r.issues.isNotEmpty, isTrue);
    });

    test('a profile column missing from the header is a read error', () {
      final profile = profileFile('providus_xlsx');
      final sheet = const RawSheet('S', [
        ['TXN DATE', 'VAL DATE', 'REMARKS', 'DEBIT', 'CREDIT'],
      ]);
      expect(() => parseStatement(ProfileMatch(profile, sheet, 0)),
          throwsA(isA<StatementReadException>()));
    });
  });

  group('fingerprints', () {
    test('same row, same account: same text; another account: different', () {
      final a = parsePalm().transactions[1];
      final b = parsePalm().transactions[1];
      expect(a.fingerprintSource('acct1'), b.fingerprintSource('acct1'));
      expect(a.fingerprintSource('acct1') == a.fingerprintSource('acct2'), isFalse);
    });

    test('the bank reference does not change the fingerprint', () {
      final a = ParsedTxn(
        index: 0, sourceRow: 2, bankRef: 'abc123', date: DateTime(2026, 11, 26, 8, 0, 0),
        description: 'Top up Airtime', debit: 200, credit: 0,
      );
      final b = ParsedTxn(
        index: 5, sourceRow: 9, bankRef: 'abc12', date: DateTime(2026, 11, 26, 8, 0, 0),
        description: 'Top  up  airtime', debit: 200, credit: 0,
      );
      expect(a.fingerprintSource('x'), b.fingerprintSource('x'));
    });

    test('a different second or amount gives a different fingerprint', () {
      ParsedTxn t(DateTime d, double amount) => ParsedTxn(
          index: 0, sourceRow: 2, date: d, description: 'x', debit: amount, credit: 0);
      final base = t(DateTime(2026, 1, 1, 10, 0, 0), 100).fingerprintSource('x');
      expect(t(DateTime(2026, 1, 1, 10, 0, 1), 100).fingerprintSource('x') == base, isFalse);
      expect(t(DateTime(2026, 1, 1, 10, 0, 0), 101).fingerprintSource('x') == base, isFalse);
    });

    test('the running balance separates identical rows on a Providus statement', () {
      ParsedTxn t(double balance) => ParsedTxn(
          index: 0, sourceRow: 2, date: DateTime(2026, 8, 1), description: 'SAME',
          debit: 10, credit: 0, balance: balance);
      expect(t(100).fingerprintSource('x') == t(90).fingerprintSource('x'), isFalse);
    });
  });

  group('CSV reader', () {
    Uint8List bytes(String s) => Uint8List.fromList(utf8.encode(s));

    test('quoted amounts with thousands commas stay in one cell', () {
      final sheet = readCsvBytes(bytes(
          'Transaction Date,Transaction Detail,Money In,Money Out,Transaction ID\r\n'
          '11/26/2026 11:09:50 PM,Send to JANE DOE,,"-50,000.00",033ejsb03a01\r\n'));
      expect(sheet.rows.length, 2);
      expect(sheet.rows[1][3], '-50,000.00');
      expect(sheet.rows[1][2], '');
    });

    test('byte order mark, semicolons, doubled quotes and line breaks in quotes', () {
      final sheet = readCsvBytes(bytes('\uFEFFa;b;c\n1;"x ""y"" z";"line1\nline2"\n'));
      expect(sheet.rows[0], ['a', 'b', 'c']);
      expect(sheet.rows[1], ['1', 'x "y" z', 'line1\nline2']);
    });

    test('a CSV goes through the same detection and parser', () {
      final sheet = readCsvBytes(bytes(
          'Transaction Date,Transaction Detail,Money In,Money Out,Transaction ID\n'
          '11/26/2026 11:09:50 PM,Send to JANE DOE,,"-50,000.00",033ejsb03a01\n'
          '11/26/2026 08:59:39 PM,Top up Airtime,,-200.00,133ejma17202\n'));
      final m = detectProfile([sheet], [profileFile('palmpay_xlsx')])!;
      final r = parseStatement(m);
      expect(r.transactions.length, 2);
      expect(r.totalDebit, 50200);
    });

    test('an empty file is a read error', () {
      expect(() => readCsvBytes(bytes('  \n ')), throwsA(isA<StatementReadException>()));
    });
  });
}
