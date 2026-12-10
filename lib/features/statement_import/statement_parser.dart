import 'bank_profile.dart';
import 'cell_parsers.dart';
import 'models/parsed_txn.dart';
import 'profile_detector.dart';
import 'raw_sheet.dart';

/// A row or detail that could not be read. Parsing never drops a row without
/// leaving one of these.
class ParseIssue {
  /// Sheet row (1-based), or null for a whole-file issue.
  final int? sheetRow;
  final String message;

  const ParseIssue(this.sheetRow, this.message);

  @override
  String toString() => sheetRow == null ? message : 'Row $sheetRow: $message';
}

/// Account details printed above the table.
class StatementMetadata {
  final String? customerName;
  final String? accountNumber;
  final String? currency;
  final DateTime? startDate;
  final DateTime? endDate;
  final double? openingBalance;
  final double? closingBalance;

  const StatementMetadata({
    this.customerName,
    this.accountNumber,
    this.currency,
    this.startDate,
    this.endDate,
    this.openingBalance,
    this.closingBalance,
  });
}

/// Totals the bank printed below the table.
class PrintedTotals {
  final double? totalDebit;
  final double? totalCredit;
  final int? debitCount;
  final int? creditCount;

  const PrintedTotals({
    this.totalDebit,
    this.totalCredit,
    this.debitCount,
    this.creditCount,
  });

  bool get isEmpty =>
      totalDebit == null &&
      totalCredit == null &&
      debitCount == null &&
      creditCount == null;
}

class ParseResult {
  final BankProfile profile;
  final String sheetName;

  /// Sheet row (1-based) of the header.
  final int headerRow;
  final StatementMetadata metadata;
  final List<ParsedTxn> transactions;
  final PrintedTotals printed;
  final List<ParseIssue> issues;

  const ParseResult({
    required this.profile,
    required this.sheetName,
    required this.headerRow,
    required this.metadata,
    required this.transactions,
    required this.printed,
    required this.issues,
  });

  double get totalDebit =>
      _round2(transactions.fold<double>(0, (s, t) => s + t.debit));
  double get totalCredit =>
      _round2(transactions.fold<double>(0, (s, t) => s + t.credit));
  int get debitCount => transactions.where((t) => t.isDebit).length;
  int get creditCount => transactions.where((t) => t.isCredit).length;

  static double _round2(double v) => (v * 100).roundToDouble() / 100;
}

/// Turns a recognised sheet into [ParsedTxn] rows.
///
/// Reading rules:
///  - the table starts under the header row and ends at the first row whose
///    date cell does not parse (the footer, totals and disclaimers follow it)
///  - a row with a date but unreadable amounts is reported, not dropped quietly
///  - the value date and any other ignored column are never read
///  - account details above the table and printed totals below it are read
///    when the profile names their labels
ParseResult parseStatement(ProfileMatch match) {
  final profile = match.profile;
  final rows = match.sheet.rows;
  final headerIdx = match.headerRow;
  final issues = <ParseIssue>[];

  final headerLabels = [for (final c in rows[headerIdx]) normalizeLabel(c)];
  int? colOf(String? name) {
    if (name == null) return null;
    final i = headerLabels.indexOf(normalizeLabel(name));
    if (i < 0) {
      throw StatementReadException(
          'The column "$name" was not found in the header row.');
    }
    return i;
  }

  final cols = profile.columns;
  final dateCol = colOf(cols.date)!;
  final descCol = colOf(cols.description)!;
  final debitCol = colOf(cols.debit);
  final creditCol = colOf(cols.credit);
  final balanceCol = profile.hasBalance ? colOf(cols.balance) : null;
  final idCol = colOf(cols.id);

  final txns = <ParsedTxn>[];
  var r = headerIdx + 1;
  for (; r < rows.length; r++) {
    final row = rows[r];
    final date = parseDateCell(RawSheet.cellAt(row, dateCol), profile.dateFormat);
    if (date == null) break;
    final sheetRow = r + 1;

    final debitRaw = parseAmount(RawSheet.cellAt(row, debitCol));
    final creditRaw = parseAmount(RawSheet.cellAt(row, creditCol));
    if (debitRaw == null || creditRaw == null) {
      issues.add(ParseIssue(sheetRow, 'The amount could not be read, row skipped.'));
      continue;
    }

    if (profile.amountSign == AmountSign.debitNegative && debitRaw > 0) {
      issues.add(ParseIssue(
          sheetRow, 'A positive amount was found in the money-out column.'));
    }
    final debit = debitRaw.abs();
    final credit = creditRaw.abs();

    if (debit == 0 && credit == 0) {
      issues.add(ParseIssue(sheetRow, 'The row has no amount, row skipped.'));
      continue;
    }
    if (debit > 0 && credit > 0) {
      issues.add(ParseIssue(sheetRow, 'The row has both a debit and a credit.'));
    }

    double? balance;
    if (balanceCol != null) {
      final cell = RawSheet.cellAt(row, balanceCol);
      if (cellText(cell).isNotEmpty) {
        balance = parseAmount(cell);
        if (balance == null) {
          issues.add(ParseIssue(sheetRow, 'The balance could not be read.'));
        }
      }
    }

    final ref = idCol == null ? '' : cellText(RawSheet.cellAt(row, idCol));

    txns.add(ParsedTxn(
      index: txns.length,
      sourceRow: sheetRow,
      bankRef: ref.isEmpty ? null : ref,
      date: date,
      description: cellText(RawSheet.cellAt(row, descCol)),
      debit: debit,
      credit: credit,
      balance: balance,
    ));
  }

  if (txns.isEmpty) {
    issues.add(const ParseIssue(null, 'No transactions were found under the header.'));
  }

  return ParseResult(
    profile: profile,
    sheetName: match.sheet.name,
    headerRow: headerIdx + 1,
    metadata: _readMetadata(profile, rows.sublist(0, headerIdx)),
    transactions: txns,
    printed: _readFooter(profile, rows.sublist(r < rows.length ? r : rows.length)),
    issues: issues,
  );
}

/// Finds [label] in [rows] and returns the next non-empty cell to its right.
Object? _valueNextToLabel(List<List<Object?>> rows, String label) {
  final wanted = normalizeLabel(label);
  for (final row in rows) {
    for (var c = 0; c < row.length; c++) {
      if (normalizeLabel(row[c]) != wanted) continue;
      for (var n = c + 1; n < row.length; n++) {
        if (cellText(row[n]).isNotEmpty) return row[n];
      }
    }
  }
  return null;
}

StatementMetadata _readMetadata(BankProfile p, List<List<Object?>> above) {
  String? text(String field) {
    final label = p.metadata[field];
    if (label == null) return null;
    final v = cellText(_valueNextToLabel(above, label));
    return v.isEmpty ? null : v;
  }

  double? amount(String field) {
    final label = p.metadata[field];
    if (label == null) return null;
    final v = _valueNextToLabel(above, label);
    return v == null ? null : parseAmount(v);
  }

  DateTime? date(String field) {
    final label = p.metadata[field];
    if (label == null) return null;
    return parseDateCell(_valueNextToLabel(above, label), p.dateFormat);
  }

  return StatementMetadata(
    customerName: text('customerName'),
    accountNumber: text('accountNumber'),
    currency: text('currency'),
    startDate: date('startDate'),
    endDate: date('endDate'),
    openingBalance: amount('opening'),
    closingBalance: amount('closing'),
  );
}

PrintedTotals _readFooter(BankProfile p, List<List<Object?>> below) {
  double? amount(String field) {
    final label = p.footer[field];
    if (label == null) return null;
    final v = _valueNextToLabel(below, label);
    return v == null ? null : parseAmount(v);
  }

  int? count(String field) {
    final a = amount(field);
    return a?.round();
  }

  return PrintedTotals(
    totalDebit: amount('totalDebit'),
    totalCredit: amount('totalCredit'),
    debitCount: count('debitCount'),
    creditCount: count('creditCount'),
  );
}
