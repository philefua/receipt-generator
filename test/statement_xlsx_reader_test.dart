// ignore_for_file: prefer_const_constructors
import 'dart:io';
import 'dart:typed_data';

import 'package:excel/excel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_generator/features/statement_import/bank_profile.dart';
import 'package:receipt_generator/features/statement_import/profile_detector.dart';
import 'package:receipt_generator/features/statement_import/raw_sheet.dart';
import 'package:receipt_generator/features/statement_import/readers/xlsx_reader.dart';
import 'package:receipt_generator/features/statement_import/statement_parser.dart';

/// Writes a small workbook with the same cell types the two banks use, reads
/// it back through the real reader, and parses it. This runs without any
/// private file, so the Excel reader is always covered.
Uint8List _workbook() {
  final book = Excel.createExcel();
  const name = 'Statement';
  final sheet = book[name];
  if (book.getDefaultSheet() != null && book.getDefaultSheet() != name) {
    book.delete(book.getDefaultSheet()!);
  }

  // Details above the header, like Providus.
  sheet.appendRow([TextCellValue('STATEMENT OF ACCOUNT')]);
  sheet.appendRow([TextCellValue('CUST. NAME'), TextCellValue('ACME TRADING LIMITED')]);
  sheet.appendRow([TextCellValue('ACC. NO.'), TextCellValue('0123456789'), TextCellValue('OPENING BAL.'), IntCellValue(0)]);
  sheet.appendRow([TextCellValue('CURRENCY'), TextCellValue('NGN'), TextCellValue('CLOSING BAL.'), DoubleCellValue(11987.5)]);
  sheet.appendRow([
    for (final h in ['TXN DATE', 'VAL DATE', 'REMARKS', 'DEBIT', 'CREDIT', 'BALANCE'])
      TextCellValue(h),
  ]);
  // Text dates, an int, a double and an empty string in the amount columns.
  sheet.appendRow([
    TextCellValue('02-08-2026'), TextCellValue('31-08-2026'),
    TextCellValue('INWARD TRANSFER FROM BANK A/ SOMEONE'),
    TextCellValue(''), IntCellValue(12000), IntCellValue(12000),
  ]);
  sheet.appendRow([
    TextCellValue('03-08-2026'), TextCellValue('31-08-2026'),
    TextCellValue('MISC. SMS ALERT CHARGE'),
    DoubleCellValue(12.5), TextCellValue(''), DoubleCellValue(11987.5),
  ]);
  sheet.appendRow([TextCellValue('TOTAL DEBIT'), DoubleCellValue(12.5)]);

  final bytes = book.encode();
  return Uint8List.fromList(bytes!);
}

void main() {
  final profile = BankProfile.fromJsonString(
      File('assets/statement_profiles/providus_xlsx.json').readAsStringSync());

  test('sheets come back with their names and the cell types written', () {
    final sheets = readXlsxBytes(_workbook());
    expect(sheets.length, 1);
    expect(sheets.first.name, 'Statement');

    final rows = sheets.first.rows;
    expect(rows[0][0], 'STATEMENT OF ACCOUNT');
    expect(rows[4][0], 'TXN DATE');
    // Dates stay text, numbers keep their type.
    expect(rows[5][0], '02-08-2026');
    expect(rows[5][4], 12000);
    expect(rows[6][3], 12.5);
  });

  test('the reader output goes through detection and the parser', () {
    final sheets = readXlsxBytes(_workbook());
    final match = detectProfile(sheets, [profile])!;
    expect(match.headerRow, 4);

    final r = parseStatement(match);
    expect(r.transactions.length, 2);
    expect(r.totalCredit, 12000);
    expect(r.totalDebit, closeTo(12.5, 0.001));
    expect(r.metadata.customerName, 'ACME TRADING LIMITED');
    expect(r.metadata.accountNumber, '0123456789');
    expect(r.metadata.closingBalance, closeTo(11987.5, 0.001));
    expect(r.printed.totalDebit, closeTo(12.5, 0.001));
  });

  test('bytes that are not an Excel file give a clear read error', () {
    expect(() => readXlsxBytes(Uint8List.fromList([1, 2, 3, 4])),
        throwsA(isA<StatementReadException>()));
  });
}
