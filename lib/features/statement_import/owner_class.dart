import '../finance/models/fund_entry.dart';

/// How the user classified a transfer to an owner found on a bank statement.
///
/// A transfer from the business account to a director, shareholder, partner
/// or the owner is not a business expense. It is one of a few kinds of
/// Director/Shareholder Funds entry, chosen here and saved when the import is
/// posted. Plain data: no storage and no Flutter in here.
class OwnerClass {
  /// One of [kinds]: a [FundKind] value for money the company pays out.
  final String kind;

  /// The person from the people register who received the money.
  final String personId;

  /// For a loan repayment: the loan being paid back. Empty means the person's
  /// only outstanding loan.
  final String loanId;

  /// For a grant from outside the business: who gave the money, as text. An
  /// outside grant has no person. Empty for every other kind.
  final String sourceName;

  /// For a dividend paid: the tax withheld, in minor units. The statement
  /// shows the cash paid, so the dividend settled is that plus this. Zero
  /// when no tax was withheld, and for every other kind.
  final int withheldMinor;

  const OwnerClass({
    required this.kind,
    required this.personId,
    this.loanId = '',
    this.sourceName = '',
    this.withheldMinor = 0,
  });

  bool get isLoanRepayment => kind == FundKind.loanRepayment;

  /// What a transfer to an owner can be, in the order the screen offers them.
  /// Which of these a business can use depends on its type (a sole proprietor
  /// has drawings and no dividends; a limited company the other way round).
  static const List<String> kinds = [
    FundKind.loanRepayment,
    FundKind.dividend,
    FundKind.directorAdvance,
    FundKind.drawings,
  ];

  /// What a debit on a bank statement can be classified as: the kinds above,
  /// plus paying a dividend that was declared and paying a person back for an
  /// expense they paid. Only the statement importer offers these two, so
  /// [kinds] stays as the list the other screens use.
  static const List<String> statementKinds = [
    ...kinds,
    FundKind.dividendPaid,
    FundKind.expenseRepaid,
  ];

  /// What money received can be (a credit on the statement). A credit is
  /// never classified by the app on its own: the user marks it.
  static const List<String> incomingKinds = [
    FundKind.directorLoan,
    FundKind.shares,
    FundKind.depositForShares,
    FundKind.capital,
    FundKind.ownerGrant,
    FundKind.outsideGrant,
    FundKind.undecided,
    FundKind.advanceReturned,
  ];

  @override
  bool operator ==(Object other) =>
      other is OwnerClass &&
      other.kind == kind &&
      other.personId == personId &&
      other.loanId == loanId &&
      other.sourceName == sourceName &&
      other.withheldMinor == withheldMinor;

  @override
  int get hashCode =>
      Object.hash(kind, personId, loanId, sourceName, withheldMinor);
}
