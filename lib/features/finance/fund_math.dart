// Director/Shareholder Funds balance rules in plain Dart: no storage, no
// Flutter. Money is whole minor units (amount x 100), like the report engine.
//
// Voided entries never count. An entry counts on its own date, so a figure
// "as of" a day includes that day.

import 'models/date_text.dart';
import 'models/fund_account.dart';
import 'models/fund_entry.dart';
import 'petty_cash_math.dart';

/// The entries that count: everything not voided.
List<FundEntry> liveFundEntries(Iterable<FundEntry> entries) =>
    [for (final e in entries) if (!e.isVoided) e];

bool _countsBy(FundEntry e, DateTime? asOf) =>
    !e.isVoided && (asOf == null || !e.date.isAfter(onlyDate(asOf)));

/// What the company owes [personId] on [asOf] (all time when null): loans from
/// the person minus repayments to the person. Can be negative only when the
/// records are inconsistent; the repository refuses to save such a state.
int loanBalanceMinor(Iterable<FundEntry> entries, String personId,
    {DateTime? asOf}) {
  var balance = 0;
  for (final e in entries) {
    if (e.personId != personId || !_countsBy(e, asOf)) continue;
    if (e.kind == FundKind.directorLoan) balance += e.amountMinor;
    if (e.kind == FundKind.loanRepayment) balance -= e.amountMinor;
  }
  return balance;
}

/// The first day on which [personId]'s running balance of [increase] minus
/// [decrease] entries would be below zero, or null when it never is. On one
/// day, increases are applied before decreases.
DateTime? _firstNegativeDate(Iterable<FundEntry> entries, String personId,
    String increase, String decrease) {
  final rows = [
    for (final e in entries)
      if (!e.isVoided &&
          e.personId == personId &&
          (e.kind == increase || e.kind == decrease))
        e,
  ];
  rows.sort((a, b) {
    final d = a.date.compareTo(b.date);
    if (d != 0) return d;
    final ar = a.kind == decrease ? 1 : 0;
    final br = b.kind == decrease ? 1 : 0;
    if (ar != br) return ar - br;
    return a.createdAt.compareTo(b.createdAt);
  });
  var balance = 0;
  for (final e in rows) {
    balance += e.kind == increase ? e.grossMinor : -e.grossMinor;
    if (balance < 0) return e.date;
  }
  return null;
}

/// The first day on which what the business owes [personId] on loans would be
/// below zero, or null when it never is. On one day, loans are applied before
/// repayments.
DateTime? firstNegativeLoanDate(Iterable<FundEntry> entries, String personId) =>
    _firstNegativeDate(
        entries, personId, FundKind.directorLoan, FundKind.loanRepayment);

/// What [personId] still owes the business on director advances on [asOf]
/// (all time when null): advances minus advances returned.
int advanceBalanceMinor(Iterable<FundEntry> entries, String personId,
    {DateTime? asOf}) {
  var balance = 0;
  for (final e in entries) {
    if (e.personId != personId || !_countsBy(e, asOf)) continue;
    if (e.kind == FundKind.directorAdvance) balance += e.amountMinor;
    if (e.kind == FundKind.advanceReturned) balance -= e.amountMinor;
  }
  return balance;
}

/// The first day on which an advance returned would take what [personId] owes
/// below zero, or null when it never does.
DateTime? firstNegativeAdvanceDate(
        Iterable<FundEntry> entries, String personId) =>
    _firstNegativeDate(
        entries, personId, FundKind.directorAdvance, FundKind.advanceReturned);

/// Net money moved through [accountId] by owner-fund entries on [asOf]: money
/// in minus money out. This is the movement of owner funds only, not the
/// account's whole balance.
int accountMovementMinor(Iterable<FundEntry> entries, String accountId,
    {DateTime? asOf}) {
  var net = 0;
  for (final e in entries) {
    if (e.accountId != accountId || !_countsBy(e, asOf)) continue;
    if (FundKind.isMoneyIn(e.kind)) net += e.amountMinor;
    if (FundKind.isMoneyOut(e.kind)) net -= e.amountMinor;
  }
  return net;
}

/// One person's owner-fund figures on a day.
class PersonFundSummary {
  final String personId;
  final int loansMinor;
  final int repaidMinor;
  final int sharesPaidMinor;
  final int ownerGrantsMinor;
  final int dividendsMinor;
  final int advancesMinor;
  final int advancesReturnedMinor;
  final int capitalMinor;
  final int drawingsMinor;
  final int nonCashMinor;

  /// Expenses the person paid that the business owes back, expenses taken as
  /// capital, and what the business has paid back for them.
  final int expensesOwedMinor;
  final int expensesCapitalMinor;
  final int expensesRepaidMinor;

  /// Share deposits received, what has been allotted from them (and how it
  /// splits into share capital and share premium), and dividends declared and
  /// paid in the two-step way.
  final int depositsMinor;
  final int allottedMinor;
  final int allottedCapitalMinor;
  final int allottedPremiumMinor;
  final int dividendsDeclaredMinor;
  final int dividendsPaidMinor;

  const PersonFundSummary({
    required this.personId,
    this.loansMinor = 0,
    this.repaidMinor = 0,
    this.sharesPaidMinor = 0,
    this.ownerGrantsMinor = 0,
    this.dividendsMinor = 0,
    this.advancesMinor = 0,
    this.advancesReturnedMinor = 0,
    this.capitalMinor = 0,
    this.drawingsMinor = 0,
    this.nonCashMinor = 0,
    this.expensesOwedMinor = 0,
    this.expensesCapitalMinor = 0,
    this.expensesRepaidMinor = 0,
    this.depositsMinor = 0,
    this.allottedMinor = 0,
    this.allottedCapitalMinor = 0,
    this.allottedPremiumMinor = 0,
    this.dividendsDeclaredMinor = 0,
    this.dividendsPaidMinor = 0,
  });

  /// What the person has deposited for shares that is not yet allotted.
  int get depositBalanceMinor => depositsMinor - allottedMinor;

  /// What the business still owes the person on declared dividends.
  int get dividendPayableMinor => dividendsDeclaredMinor - dividendsPaidMinor;

  /// What the business still owes the person for expenses they paid.
  int get expenseBalanceMinor => expensesOwedMinor - expensesRepaidMinor;

  /// What the business still owes the person on loans.
  int get loanBalanceMinor => loansMinor - repaidMinor;

  /// What the person still owes the business on advances.
  int get advanceBalanceMinor => advancesMinor - advancesReturnedMinor;

  bool get isEmpty =>
      loansMinor == 0 &&
      repaidMinor == 0 &&
      sharesPaidMinor == 0 &&
      ownerGrantsMinor == 0 &&
      dividendsMinor == 0 &&
      advancesMinor == 0 &&
      advancesReturnedMinor == 0 &&
      capitalMinor == 0 &&
      drawingsMinor == 0 &&
      nonCashMinor == 0 &&
      expensesOwedMinor == 0 &&
      expensesCapitalMinor == 0 &&
      expensesRepaidMinor == 0 &&
      depositsMinor == 0 &&
      allottedMinor == 0 &&
      dividendsDeclaredMinor == 0 &&
      dividendsPaidMinor == 0;
}

PersonFundSummary summarisePerson(Iterable<FundEntry> entries, String personId,
    {DateTime? asOf}) {
  var loans = 0, repaid = 0, shares = 0, grants = 0, divs = 0, adv = 0;
  var advBack = 0, cap = 0, draw = 0, nc = 0;
  var exOwed = 0, exCap = 0, exPaid = 0;
  var dep = 0, allot = 0, allotCap = 0, allotPrem = 0;
  var declared = 0, divPaid = 0;
  for (final e in entries) {
    if (e.personId != personId || !_countsBy(e, asOf)) continue;
    switch (e.kind) {
      case FundKind.directorLoan:
        loans += e.amountMinor;
        break;
      case FundKind.loanRepayment:
        repaid += e.amountMinor;
        break;
      case FundKind.shares:
        shares += e.amountMinor;
        break;
      case FundKind.ownerGrant:
        grants += e.amountMinor;
        break;
      case FundKind.dividend:
        divs += e.amountMinor;
        break;
      case FundKind.directorAdvance:
        adv += e.amountMinor;
        break;
      case FundKind.advanceReturned:
        advBack += e.amountMinor;
        break;
      case FundKind.capital:
        cap += e.amountMinor;
        break;
      case FundKind.drawings:
        draw += e.amountMinor;
        break;
      case FundKind.nonCashAsset:
        nc += e.amountMinor;
        break;
      case FundKind.paidForBusiness:
        if (e.treatment == FundKind.treatmentLoan) {
          exOwed += e.amountMinor;
        } else {
          exCap += e.amountMinor;
        }
        break;
      case FundKind.expenseRepaid:
        exPaid += e.amountMinor;
        break;
      case FundKind.depositForShares:
        dep += e.amountMinor;
        break;
      case FundKind.allotDeposit:
        allot += e.amountMinor;
        allotCap += shareCapitalPartMinor(e);
        allotPrem += sharePremiumPartMinor(e);
        break;
      case FundKind.dividendDeclared:
        declared += e.amountMinor;
        break;
      case FundKind.dividendPaid:
        divPaid += e.grossMinor;
        break;
      default:
        break;
    }
  }
  return PersonFundSummary(
    personId: personId,
    loansMinor: loans,
    repaidMinor: repaid,
    sharesPaidMinor: shares,
    ownerGrantsMinor: grants,
    dividendsMinor: divs,
    advancesMinor: adv,
    advancesReturnedMinor: advBack,
    capitalMinor: cap,
    drawingsMinor: draw,
    nonCashMinor: nc,
    expensesOwedMinor: exOwed,
    expensesCapitalMinor: exCap,
    expensesRepaidMinor: exPaid,
    depositsMinor: dep,
    allottedMinor: allot,
    allottedCapitalMinor: allotCap,
    allottedPremiumMinor: allotPrem,
    dividendsDeclaredMinor: declared,
    dividendsPaidMinor: divPaid,
  );
}

bool _isOwedExpense(FundEntry e) =>
    e.kind == FundKind.paidForBusiness &&
    e.treatment == FundKind.treatmentLoan;

/// What the business owes people for expenses they paid and it has not paid
/// back, on [asOf] (all time when null). Limited to one person with
/// [personId]. Expenses taken as capital are not owed.
int expenseOwedMinor(Iterable<FundEntry> entries,
    {String? personId, DateTime? asOf}) {
  var owed = 0;
  for (final e in entries) {
    if (!_countsBy(e, asOf) || (personId != null && e.personId != personId)) {
      continue;
    }
    if (_isOwedExpense(e)) owed += e.amountMinor;
    if (e.kind == FundKind.expenseRepaid) owed -= e.amountMinor;
  }
  return owed;
}

/// The total of expenses people paid that the business took as [treatment]
/// ([FundKind.treatmentLoan] or [FundKind.treatmentCapital]) on [asOf].
int expensePaidMinor(Iterable<FundEntry> entries, String treatment,
    {DateTime? asOf}) {
  var total = 0;
  for (final e in entries) {
    if (e.kind == FundKind.paidForBusiness &&
        e.treatment == treatment &&
        _countsBy(e, asOf)) {
      total += e.amountMinor;
    }
  }
  return total;
}

/// The first day on which paying [personId] back for expenses would take what
/// the business owes them below zero, or null when it never does. On one day,
/// expenses are applied before repayments.
DateTime? firstNegativeExpenseOwedDate(
    Iterable<FundEntry> entries, String personId) {
  final rows = [
    for (final e in entries)
      if (!e.isVoided &&
          e.personId == personId &&
          (_isOwedExpense(e) || e.kind == FundKind.expenseRepaid))
        e,
  ]..sort((a, b) {
      final d = a.date.compareTo(b.date);
      if (d != 0) return d;
      final ar = a.kind == FundKind.expenseRepaid ? 1 : 0;
      final br = b.kind == FundKind.expenseRepaid ? 1 : 0;
      if (ar != br) return ar - br;
      return a.createdAt.compareTo(b.createdAt);
    });
  var balance = 0;
  for (final e in rows) {
    balance += e.kind == FundKind.expenseRepaid ? -e.amountMinor : e.amountMinor;
    if (balance < 0) return e.date;
  }
  return null;
}

/// The total of every counted entry of [kind] on [asOf].
int totalOfKindMinor(Iterable<FundEntry> entries, String kind,
    {DateTime? asOf}) {
  var total = 0;
  for (final e in entries) {
    if (e.kind == kind && _countsBy(e, asOf)) total += e.amountMinor;
  }
  return total;
}

/// What the business owes all owners, partners, directors and shareholders on
/// loans, on [asOf].
int totalLoanOwedMinor(Iterable<FundEntry> entries, {DateTime? asOf}) =>
    totalOfKindMinor(entries, FundKind.directorLoan, asOf: asOf) -
    totalOfKindMinor(entries, FundKind.loanRepayment, asOf: asOf);

/// What directors still owe the business on advances, on [asOf].
int totalAdvanceOutstandingMinor(Iterable<FundEntry> entries,
        {DateTime? asOf}) =>
    totalOfKindMinor(entries, FundKind.directorAdvance, asOf: asOf) -
    totalOfKindMinor(entries, FundKind.advanceReturned, asOf: asOf);

/// Share money received in total on [asOf].
int totalSharesPaidMinor(Iterable<FundEntry> entries, {DateTime? asOf}) =>
    totalOfKindMinor(entries, FundKind.shares, asOf: asOf);

// ---- share deposits, allotments and declared dividends -----------------------

/// The share capital part of a money-for-shares entry or an allotment: shares
/// x nominal value when the entry has them, otherwise the whole amount (money
/// for shares saved without a share count is all capital, as it always was).
/// Never more than the amount.
int shareCapitalPartMinor(FundEntry e) {
  if (e.shareCount > 0 && e.nominalMinor > 0) {
    final capital = e.shareCount * e.nominalMinor;
    return capital > e.amountMinor ? e.amountMinor : capital;
  }
  return e.amountMinor;
}

/// The share premium part: what was paid or allotted above the nominal value.
int sharePremiumPartMinor(FundEntry e) =>
    e.amountMinor - shareCapitalPartMinor(e);

/// What [personId] has deposited for shares that is not yet allotted, on
/// [asOf] (all time when null).
int depositBalanceMinor(Iterable<FundEntry> entries, String personId,
    {DateTime? asOf}) {
  var balance = 0;
  for (final e in entries) {
    if (e.personId != personId || !_countsBy(e, asOf)) continue;
    if (e.kind == FundKind.depositForShares) balance += e.amountMinor;
    if (e.kind == FundKind.allotDeposit) balance -= e.amountMinor;
  }
  return balance;
}

/// The first day on which allotting would take what [personId] has deposited
/// below zero, or null when it never does. On one day, deposits are applied
/// before allotments.
DateTime? firstNegativeDepositDate(
        Iterable<FundEntry> entries, String personId) =>
    _firstNegativeDate(
        entries, personId, FundKind.depositForShares, FundKind.allotDeposit);

/// Deposits for shares held by everyone and not yet allotted, on [asOf].
int totalDepositsHeldMinor(Iterable<FundEntry> entries, {DateTime? asOf}) =>
    totalOfKindMinor(entries, FundKind.depositForShares, asOf: asOf) -
    totalOfKindMinor(entries, FundKind.allotDeposit, asOf: asOf);

/// Everything allotted from deposits on [asOf].
int totalAllottedMinor(Iterable<FundEntry> entries, {DateTime? asOf}) =>
    totalOfKindMinor(entries, FundKind.allotDeposit, asOf: asOf);

/// Share capital added by money for shares and by allotments on [asOf].
int shareCapitalAddedMinor(Iterable<FundEntry> entries, {DateTime? asOf}) {
  var total = 0;
  for (final e in entries) {
    if ((e.kind == FundKind.shares || e.kind == FundKind.allotDeposit) &&
        _countsBy(e, asOf)) {
      total += shareCapitalPartMinor(e);
    }
  }
  return total;
}

/// Share premium added by money for shares and by allotments on [asOf].
int sharePremiumAddedMinor(Iterable<FundEntry> entries, {DateTime? asOf}) {
  var total = 0;
  for (final e in entries) {
    if ((e.kind == FundKind.shares || e.kind == FundKind.allotDeposit) &&
        _countsBy(e, asOf)) {
      total += sharePremiumPartMinor(e);
    }
  }
  return total;
}

/// What the business still owes [personId] on declared dividends on [asOf]
/// (all time when null): declared minus paid.
int dividendPayableMinor(Iterable<FundEntry> entries, String personId,
    {DateTime? asOf}) {
  var balance = 0;
  for (final e in entries) {
    if (e.personId != personId || !_countsBy(e, asOf)) continue;
    if (e.kind == FundKind.dividendDeclared) balance += e.amountMinor;
    if (e.kind == FundKind.dividendPaid) balance -= e.grossMinor;
  }
  return balance;
}

/// The first day on which paying a dividend would take what is declared for
/// [personId] below zero, or null when it never does. On one day, declarations
/// are applied before payments.
DateTime? firstNegativeDividendPayableDate(
        Iterable<FundEntry> entries, String personId) =>
    _firstNegativeDate(
        entries, personId, FundKind.dividendDeclared, FundKind.dividendPaid);

/// Dividends declared and not yet paid, for everyone, on [asOf]. A payment
/// settles the cash paid plus any tax withheld.
int totalDividendPayableMinor(Iterable<FundEntry> entries, {DateTime? asOf}) {
  var balance = 0;
  for (final e in entries) {
    if (!_countsBy(e, asOf)) continue;
    if (e.kind == FundKind.dividendDeclared) balance += e.amountMinor;
    if (e.kind == FundKind.dividendPaid) balance -= e.grossMinor;
  }
  return balance;
}

/// Soft check, never blocks: share money received beyond the share capital in
/// the people register on [asOf]. Returns a message, or null.
String? sharesOverCapitalWarning(
    {required int paidMinor, required int capitalMinor}) {
  if (paidMinor <= capitalMinor) return null;
  return 'Money received for shares is more than the share capital in the '
      'people register. Check the shareholdings.';
}

/// True when [e] moves the petty cash float by itself: money that went into or
/// out of the built-in Cash account.
///
/// Loans from an owner and their repayments are left out on purpose. They go
/// through the Loans register, and the register already moves the float for
/// loans received and repaid in Cash, so counting them here too would move the
/// float twice. An entry that classifies a "Taken by owner" cash-out is left
/// out too: the cash-out already moved the float. An entry on a bank account
/// never moves the float, and a non-cash asset has no account.
bool movesPettyCashFloat(FundEntry e) =>
    e.accountId == FundAccount.cashId &&
    e.cashOutId.isEmpty &&
    e.kind != FundKind.directorLoan &&
    e.kind != FundKind.loanRepayment &&
    (FundKind.isMoneyIn(e.kind) || FundKind.isMoneyOut(e.kind));

/// The petty cash movements made by owner-fund entries: money in when
/// [moneyIn] is true, money out when it is false. Voided entries are returned
/// with their voided flag set, so the float skips them. Take the result to
/// `otherCashIn` or `otherCashOut` of `floatBalanceMinor`, through
/// `floatEntriesSince`.
List<FloatEntry> fundFloatEntries(
  Iterable<FundEntry> entries, {
  required bool moneyIn,
}) =>
    [
      for (final e in entries)
        if (movesPettyCashFloat(e) &&
            (moneyIn ? FundKind.isMoneyIn(e.kind) : FundKind.isMoneyOut(e.kind)))
          FloatEntry(date: e.date, amountMinor: e.amountMinor, voided: e.isVoided),
    ];

// ---- declaring one dividend to every shareholder ------------------------------

/// Splits [totalMinor] between people in proportion to the shares each holds
/// ([sharesByPerson], person id to shares). Each person first gets the whole
/// kobo below their exact part; the kobo left over then go one each to the
/// largest remainders, ties to the person listed first. The parts always add
/// up to [totalMinor] exactly. People with no shares are left out. Returns an
/// empty map when no one holds shares or [totalMinor] is not above zero. The
/// result keeps the order of [sharesByPerson].
Map<String, int> splitByShares(int totalMinor, Map<String, int> sharesByPerson) {
  final holders = <String, int>{
    for (final e in sharesByPerson.entries)
      if (e.value > 0) e.key: e.value,
  };
  if (totalMinor <= 0 || holders.isEmpty) return {};
  // BigInt: kobo x shares can pass the 64-bit limit for large figures.
  final total = BigInt.from(totalMinor);
  final allShares =
      holders.values.fold<BigInt>(BigInt.zero, (a, s) => a + BigInt.from(s));
  final parts = <String, int>{};
  final remainders = <String, BigInt>{};
  var given = 0;
  for (final e in holders.entries) {
    final scaled = total * BigInt.from(e.value);
    final part = (scaled ~/ allShares).toInt();
    parts[e.key] = part;
    remainders[e.key] = scaled.remainder(allShares);
    given += part;
  }
  final order = holders.keys.toList();
  final byRemainder = [...order]..sort((a, b) {
      final c = remainders[b]!.compareTo(remainders[a]!);
      return c != 0 ? c : order.indexOf(a).compareTo(order.indexOf(b));
    });
  var left = totalMinor - given;
  for (var i = 0; left > 0; i++, left--) {
    final id = byRemainder[i % byRemainder.length];
    parts[id] = parts[id]! + 1;
  }
  return parts;
}

/// A partner's share of profit less share of loss for entries dated from
/// [from] to [to], inclusive, voided entries left out.
int partnerProfitShareMinor(
    Iterable<FundEntry> entries, String personId, DateTime from, DateTime to) {
  final end = DateTime(to.year, to.month, to.day + 1);
  var total = 0;
  for (final e in entries) {
    if (e.personId != personId ||
        e.isVoided ||
        e.date.isBefore(from) ||
        !e.date.isBefore(end)) {
      continue;
    }
    if (e.kind == FundKind.profitShare) total += e.amountMinor;
    if (e.kind == FundKind.lossShare) total -= e.amountMinor;
  }
  return total;
}
