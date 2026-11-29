import 'dart:io';

import 'package:receipt_generator/features/statement_import/raw_sheet.dart';
import 'package:receipt_generator/features/statement_import/readers/xlsx_reader.dart';

/// Real statements hold personal data, so they live in a git-ignored folder.
/// Copy your sample files here to run the full-size checks:
///   test/private_fixtures/PalmPay_Statement_07012026_11292026.xlsx
///   test/private_fixtures/statement_xlsx.xlsx
const String privateFixturesDir = 'test/private_fixtures';

/// The sheets of a private fixture, or null when the file is not there.
List<RawSheet>? loadPrivateXlsx(String fileName) {
  final f = File('$privateFixturesDir/$fileName');
  if (!f.existsSync()) return null;
  return readXlsxBytes(f.readAsBytesSync());
}

const String missingFixtureNote =
    'Copy the sample statement into test/private_fixtures to run this check.';
