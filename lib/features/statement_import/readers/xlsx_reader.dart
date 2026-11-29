import 'dart:typed_data';

import 'package:excel/excel.dart';

import '../raw_sheet.dart';

/// Reads every sheet of an .xlsx file into [RawSheet]s.
///
/// Cells keep their own type: text stays text (PalmPay stores dates and
/// amounts as text), numbers stay int or double (Providus mixes both), and
/// real date cells become DateTime. Old .xls files are not supported.
List<RawSheet> readXlsxBytes(Uint8List bytes) {
  final Excel book;
  try {
    book = Excel.decodeBytes(bytes);
  } catch (_) {
    throw const StatementReadException(
        'This Excel file could not be opened. Save it as .xlsx (not .xls) or '
        'export a CSV from your bank instead.');
  }

  final sheets = <RawSheet>[];
  for (final entry in book.tables.entries) {
    final rows = <List<Object?>>[
      for (final row in entry.value.rows)
        [for (final data in row) _value(data?.value)],
    ];
    sheets.add(RawSheet(entry.key, rows));
  }
  if (sheets.isEmpty || sheets.every((s) => s.rows.isEmpty)) {
    throw const StatementReadException('The file has no data.');
  }
  return sheets;
}

Object? _value(CellValue? v) {
  if (v == null) return null;
  if (v is IntCellValue) return v.value;
  if (v is DoubleCellValue) return v.value;
  if (v is BoolCellValue) return v.value;
  if (v is DateCellValue) return DateTime(v.year, v.month, v.day);
  if (v is DateTimeCellValue) {
    return DateTime(v.year, v.month, v.day, v.hour, v.minute, v.second);
  }
  if (v is FormulaCellValue) return null;
  return v.toString();
}
