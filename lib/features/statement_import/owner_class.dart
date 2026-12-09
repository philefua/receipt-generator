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

  const OwnerClass({
    required this.kind,
    required this.personId,
    this.loanId = '',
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

  /// What money received from an owner can be (a credit on the statement).
  static const List<String> incomingKinds = [
    FundKind.directorLoan,
    FundKind.shares,
    FundKind.capital,
    FundKind.ownerGrant,
    FundKind.undecided,
    FundKind.advanceReturned,
  ];

  @override
  bool operator ==(Object other) =>
      other is OwnerClass &&
      other.kind == kind &&
      other.personId == personId &&
      other.loanId == loanId;

  @override
  int get hashCode => Object.hash(kind, personId, loanId);
}
