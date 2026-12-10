// Splitting one statement debit into parts. Pure Dart: no storage, no
// Flutter. Money is whole minor units (naira x 100), like the loan maths.

/// What one part of a split stands for.
enum SplitPartKind {
  /// An expense in one of the business's categories.
  expense,

  /// The part of a loan repayment that reduces the loan. Not an expense.
  loanPrincipal,

  /// The part of a loan repayment that is interest (a finance cost).
  loanInterest,
}

class SplitPart {
  final SplitPartKind kind;

  /// Expense category id. Only for [SplitPartKind.expense].
  final String? categoryId;
  final int amountKobo;

  const SplitPart.expense(this.categoryId, this.amountKobo)
      : kind = SplitPartKind.expense;

  const SplitPart.principal(this.amountKobo)
      : kind = SplitPartKind.loanPrincipal,
        categoryId = null;

  const SplitPart.interest(this.amountKobo)
      : kind = SplitPartKind.loanInterest,
        categoryId = null;

  bool get isLoanPart => kind != SplitPartKind.expense;
}

/// How the user chose to split one debit. Kept in memory for the review only;
/// it is never remembered per payee.
class RowSplit {
  final List<SplitPart> parts;

  /// The loan the principal and interest parts belong to. Null when there is
  /// no loan part, or none was chosen yet.
  final String? loanId;

  const RowSplit({required this.parts, this.loanId});

  /// Drops parts of zero (or less), and the loan when no part needs one.
  RowSplit normalized() {
    final kept = [
      for (final p in parts)
        if (p.amountKobo > 0) p,
    ];
    final hasLoan = kept.any((p) => p.isLoanPart);
    return RowSplit(parts: kept, loanId: hasLoan ? loanId : null);
  }

  bool get hasLoan => parts.any((p) => p.isLoanPart);

  int get totalKobo => parts.fold<int>(0, (s, p) => s + p.amountKobo);

  int get principalKobo => parts
      .where((p) => p.kind == SplitPartKind.loanPrincipal)
      .fold<int>(0, (s, p) => s + p.amountKobo);

  int get interestKobo => parts
      .where((p) => p.kind == SplitPartKind.loanInterest)
      .fold<int>(0, (s, p) => s + p.amountKobo);

  int get loanKobo => principalKobo + interestKobo;

  List<SplitPart> get expenseParts =>
      [for (final p in parts) if (!p.isLoanPart) p];
}

/// An active loan the user can pick for a repayment. Settled and voided loans
/// are never offered.
class LoanChoice {
  final String id;
  final String lenderName;
  final String lenderType;
  final DateTime dateReceived;
  final int principalKobo;
  final int outstandingKobo;

  const LoanChoice({
    required this.id,
    required this.lenderName,
    required this.lenderType,
    required this.dateReceived,
    required this.principalKobo,
    required this.outstandingKobo,
  });
}

/// Plain number with thousands separators and two decimals, for messages.
String koboText(int kobo) {
  final neg = kobo < 0;
  final abs = kobo.abs();
  final whole = (abs ~/ 100).toString();
  final cents = (abs % 100).toString().padLeft(2, '0');
  final buf = StringBuffer();
  for (var i = 0; i < whole.length; i++) {
    if (i > 0 && (whole.length - i) % 3 == 0) buf.write(',');
    buf.write(whole[i]);
  }
  return '${neg ? '-' : ''}$buf.$cents';
}

const List<String> _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

String shortDate(DateTime d) => '${d.day} ${_months[d.month - 1]} ${d.year}';

/// What is wrong with [split] as a way to post a debit of [debitKobo] made on
/// [date], or null when it is fine. The cumulative principal check across
/// several rows is done by [principalOverruns].
String? splitProblem({
  required RowSplit split,
  required int debitKobo,
  required DateTime date,
  required List<LoanChoice> loans,
  required bool Function(String? categoryId) categoryUsable,
}) {
  final s = split.normalized();
  if (s.parts.isEmpty) return 'Add at least one part to the split.';
  if (s.totalKobo != debitKobo) {
    final diff = debitKobo - s.totalKobo;
    return 'The parts add up to ${koboText(s.totalKobo)} but the debit is '
        '${koboText(debitKobo)} (${diff > 0 ? '${koboText(diff)} left to assign' : '${koboText(-diff)} too much'}).';
  }
  for (final p in s.expenseParts) {
    if (!categoryUsable(p.categoryId)) {
      return 'Choose a category for every expense part.';
    }
  }
  if (s.hasLoan) {
    if (loans.isEmpty) {
      return 'Add the loan in the Loans section first.';
    }
    final id = s.loanId;
    if (id == null) return 'Choose which loan this repayment is for.';
    LoanChoice? loan;
    for (final l in loans) {
      if (l.id == id) loan = l;
    }
    if (loan == null) return 'That loan is settled or no longer available.';
    final day = DateTime(date.year, date.month, date.day);
    final received = DateTime(
        loan.dateReceived.year, loan.dateReceived.month, loan.dateReceived.day);
    if (day.isBefore(received)) {
      return 'Paid before the loan from ${loan.lenderName} was received '
          '(${shortDate(received)}).';
    }
  }
  return null;
}

/// One row's principal, for the cumulative check.
class PrincipalClaim {
  final String rowId;
  final DateTime date;
  final int order;
  final String loanId;
  final int principalKobo;

  const PrincipalClaim({
    required this.rowId,
    required this.date,
    required this.order,
    required this.loanId,
    required this.principalKobo,
  });
}

/// Row ids (with a message) whose principal, taken in date order after the
/// rows before it, is more than what is still owed on the loan.
Map<String, String> principalOverruns(
  List<PrincipalClaim> claims,
  List<LoanChoice> loans,
) {
  final left = <String, int>{for (final l in loans) l.id: l.outstandingKobo};
  final names = <String, String>{for (final l in loans) l.id: l.lenderName};
  final sorted = [...claims]..sort((a, b) {
      final c = a.date.compareTo(b.date);
      return c != 0 ? c : a.order.compareTo(b.order);
    });
  final out = <String, String>{};
  for (final c in sorted) {
    final remaining = left[c.loanId];
    if (remaining == null) continue;
    if (c.principalKobo > remaining) {
      out[c.rowId] = 'The principal (${koboText(c.principalKobo)}) is more '
          'than what is still owed to ${names[c.loanId]} '
          '(${koboText(remaining)}).';
    } else {
      left[c.loanId] = remaining - c.principalKobo;
    }
  }
  return out;
}
