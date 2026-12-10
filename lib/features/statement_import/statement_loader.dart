import 'dart:typed_data';

import 'bank_profile.dart';
import 'profile_detector.dart';
import 'raw_sheet.dart';
import 'readers/csv_reader.dart';
import 'readers/xlsx_reader.dart';
import 'statement_parser.dart';

/// A readable bank name from a profile id ("providus_xlsx" -> "Providus").
String bankNameFromProfileId(String profileId) {
  final first = profileId.split('_').first;
  if (first.isEmpty) return profileId;
  return first[0].toUpperCase() + first.substring(1);
}

/// Reads a statement file the user picked and returns its parsed rows.
///
/// Nothing is classified or saved here. Every failure is a
/// [StatementReadException] whose message is written for the user.
ParseResult loadStatement({
  required String fileName,
  required Uint8List bytes,
  required List<BankProfile> profiles,
}) {
  final lower = fileName.toLowerCase();
  final List<RawSheet> sheets;
  if (lower.endsWith('.xlsx')) {
    sheets = readXlsxBytes(bytes);
  } else if (lower.endsWith('.csv')) {
    sheets = [readCsvBytes(bytes, name: 'CSV')];
  } else if (lower.endsWith('.pdf')) {
    throw const StatementReadException(
        'PDF statements are not supported yet. Export the Excel (.xlsx) or '
        'CSV file from your bank instead.');
  } else if (lower.endsWith('.xls')) {
    throw const StatementReadException(
        'Old Excel files (.xls) are not supported. Open the file in Excel '
        'and save it as .xlsx, or export a CSV from your bank.');
  } else {
    throw const StatementReadException(
        'This file type is not supported. Choose an Excel (.xlsx) or CSV file.');
  }

  final match = detectProfile(sheets, profiles);
  if (match == null) {
    final banks = {
      for (final p in profiles) bankNameFromProfileId(p.id),
    }.join(', ');
    throw StatementReadException(
        'This statement layout is not recognised yet. Supported layouts: '
        '${banks.isEmpty ? 'none' : banks}. Export the Excel (.xlsx) or CSV '
        'file from your bank\'s app or internet banking. Other banks can be '
        'added later.');
  }

  try {
    return parseStatement(match);
  } on StatementReadException {
    rethrow;
  } catch (_) {
    throw const StatementReadException(
        'This statement could not be read. The file may be damaged or in a '
        'layout the app does not know.');
  }
}
