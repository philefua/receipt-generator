import 'models/parsed_txn.dart';
import 'statement_parser.dart';

enum FindingSeverity { info, warning, error }

class ValidationFinding {
  final FindingSeverity severity;

  /// Stable machine-readable code, for tests and the UI.
  final String code;
  final String message;

  const ValidationFinding(this.severity, this.code, this.message);

  @override
  String toString() => '${severity.name}: $message';
}

class ValidationReport {
  final List<ValidationFinding> findings;

  /// Sheet rows (1-based) whose running balance did not follow from the row
  /// before.
  final List<int> balanceMismatchRows;

  const ValidationReport(this.findings, this.balanceMismatchRows);

  bool get hasErrors => findings.any((f) => f.severity == FindingSeverity.error);
  bool get hasWarnings =>
      findings.any((f) => f.severity == FindingSeverity.warning);
  bool get isClean => !hasErrors && !hasWarnings;
  bool has(String code) => findings.any((f) => f.code == code);
}

const double _tolerance = 0.01;

/// Checks a parsed statement before the preview opens. Findings never block
/// the review and never remove rows; they tell the user what to look at.
///
///  - running balance continuity and the closing balance are hard errors
///  - printed row counts are errors
///  - printed totals are only warnings (banks print totals that do not always
///    match their own rows)
///  - rows the parser could not read are warnings
ValidationReport validateStatement(ParseResult result) {
  final findings = <ValidationFinding>[];
  var mismatches = <int>[];

  for (final issue in result.issues) {
    findings.add(ValidationFinding(
        FindingSeverity.warning, 'parse_issue', issue.toString()));
  }

  final txns = result.transactions;
  final withBalance = txns.where((t) => t.balance != null).toList();

  if (result.profile.hasBalance && withBalance.length == txns.length && txns.isNotEmpty) {
    final forward = _continuity(txns, result.metadata.openingBalance);
    final backward = _continuity(txns.reversed.toList(), null);
    final useForward = forward.length <= backward.length;
    mismatches = useForward ? forward : backward;

    if (mismatches.isNotEmpty) {
      findings.add(ValidationFinding(
        FindingSeverity.error,
        'balance_mismatch',
        '${mismatches.length} row(s) have a running balance that does not follow '
            'from the row before (first at row ${mismatches.first}).',
      ));
    }

    final closing = result.metadata.closingBalance;
    if (closing != null) {
      final chronological = useForward ? txns : txns.reversed.toList();
      final last = chronological.last.balance!;
      if ((last - closing).abs() > _tolerance) {
        findings.add(ValidationFinding(
          FindingSeverity.error,
          'closing_mismatch',
          'The last balance (${last.toStringAsFixed(2)}) does not equal the '
              'closing balance (${closing.toStringAsFixed(2)}).',
        ));
      }
    }
  }

  final printed = result.printed;
  if (printed.debitCount != null && printed.debitCount != result.debitCount) {
    findings.add(ValidationFinding(
      FindingSeverity.error,
      'debit_count',
      'The statement says ${printed.debitCount} debits but ${result.debitCount} '
          'were read.',
    ));
  }
  if (printed.creditCount != null && printed.creditCount != result.creditCount) {
    findings.add(ValidationFinding(
      FindingSeverity.error,
      'credit_count',
      'The statement says ${printed.creditCount} credits but '
          '${result.creditCount} were read.',
    ));
  }
  if (printed.totalDebit != null &&
      (printed.totalDebit! - result.totalDebit).abs() > _tolerance) {
    findings.add(ValidationFinding(
      FindingSeverity.warning,
      'debit_total',
      'The printed total debit (${printed.totalDebit!.toStringAsFixed(2)}) differs '
          'from the rows (${result.totalDebit.toStringAsFixed(2)}).',
    ));
  }
  if (printed.totalCredit != null &&
      (printed.totalCredit! - result.totalCredit).abs() > _tolerance) {
    findings.add(ValidationFinding(
      FindingSeverity.warning,
      'credit_total',
      'The printed total credit (${printed.totalCredit!.toStringAsFixed(2)}) differs '
          'from the rows (${result.totalCredit.toStringAsFixed(2)}).',
    ));
  }

  if (!result.profile.hasBalance && printed.isEmpty) {
    findings.add(const ValidationFinding(
      FindingSeverity.info,
      'no_checks',
      'This statement has no balance column or printed totals, so the rows '
          'cannot be cross-checked. Compare the total with the bank app.',
    ));
  }

  return ValidationReport(findings, mismatches);
}

/// Rows (sheet row numbers) whose balance is not previous balance minus debit
/// plus credit. The first row is compared with [opening] when it is known;
/// otherwise it is the reference point.
List<int> _continuity(List<ParsedTxn> ordered, double? opening) {
  final bad = <int>[];
  double? previous = opening;
  for (final t in ordered) {
    final balance = t.balance!;
    if (previous != null) {
      final expected = previous - t.debit + t.credit;
      if ((expected - balance).abs() > _tolerance) bad.add(t.sourceRow);
    }
    previous = balance;
  }
  return bad;
}
