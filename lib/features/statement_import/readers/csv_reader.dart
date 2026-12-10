import 'dart:convert';
import 'dart:typed_data';

import '../raw_sheet.dart';

/// Reads a CSV file into a [RawSheet]. Every cell is text (or empty text);
/// the parser decides what the text means.
///
/// Handles a UTF-8 byte order mark, quoted cells with commas and doubled
/// quotes, line breaks inside quotes, and comma, semicolon or tab delimiters
/// (picked from the first lines).
RawSheet readCsvBytes(Uint8List bytes, {String name = 'CSV'}) {
  var text = utf8.decode(bytes, allowMalformed: true);
  if (text.startsWith('\uFEFF')) text = text.substring(1);
  if (text.trim().isEmpty) {
    throw const StatementReadException('The file is empty.');
  }
  return RawSheet(name, parseCsvText(text));
}

List<List<Object?>> parseCsvText(String text) {
  final delimiter = _detectDelimiter(text);
  final rows = <List<Object?>>[];
  var row = <Object?>[];
  final cell = StringBuffer();
  var inQuotes = false;
  var cellWasQuoted = false;

  void endCell() {
    row.add(cell.toString());
    cell.clear();
    cellWasQuoted = false;
  }

  void endRow() {
    endCell();
    rows.add(row);
    row = <Object?>[];
  }

  for (var i = 0; i < text.length; i++) {
    final ch = text[i];
    if (inQuotes) {
      if (ch == '"') {
        if (i + 1 < text.length && text[i + 1] == '"') {
          cell.write('"');
          i++;
        } else {
          inQuotes = false;
        }
      } else {
        cell.write(ch);
      }
      continue;
    }
    if (ch == '"' && cell.isEmpty && !cellWasQuoted) {
      inQuotes = true;
      cellWasQuoted = true;
    } else if (ch == delimiter) {
      endCell();
    } else if (ch == '\r') {
      if (i + 1 < text.length && text[i + 1] == '\n') i++;
      endRow();
    } else if (ch == '\n') {
      endRow();
    } else {
      cell.write(ch);
    }
  }
  if (cell.isNotEmpty || row.isNotEmpty || cellWasQuoted) endRow();
  return rows;
}

String _detectDelimiter(String text) {
  final lines = text.split(RegExp(r'\r\n|\r|\n')).where((l) => l.trim().isNotEmpty).take(5);
  final counts = <String, int>{',': 0, ';': 0, '\t': 0};
  for (final line in lines) {
    var inQuotes = false;
    for (final ch in line.split('')) {
      if (ch == '"') {
        inQuotes = !inQuotes;
      } else if (!inQuotes && counts.containsKey(ch)) {
        counts[ch] = counts[ch]! + 1;
      }
    }
  }
  var best = ',';
  for (final e in counts.entries) {
    if (e.value > counts[best]!) best = e.key;
  }
  return best;
}
