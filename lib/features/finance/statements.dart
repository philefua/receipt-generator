import 'balance_sheet.dart';
import 'fund_math.dart';
import 'models/fund_entry.dart';

/// Cash flow from the report figures plus what the report does not read:
/// owner funds and petty cash marked "Other". Deposits for shares are
/// financing inflows and dividends paid are financing outflows. Allotments and
/// dividends declared move no cash, so they are not here. Owner loans are already in the
/// Loans register, and bill and tax payments are already in [operating].
///
/// [fund] must leave out entries that classify a petty cash cash-out: the
/// report already counts that cash-out as drawings. [linkedAdvances] is the
/// part of those classified as an advance to a director, moved from financing
/// to investing.
///
/// With [cashAtOpening] and [cashToday] (cash and banks on the balance sheet),
/// any part of the change the records do not explain is shown, never hidden.
Map<String, int> cashFlow({
  required int operating,
  required int investing,
  required int financing,
  required int Function(String kind) fund,
  int linkedAdvances = 0,
  int notClassified = 0,
  int? cashAtOpening,
  int? cashToday,
}) {
  final inv = investing -
      fund(FundKind.directorAdvance) +
      fund(FundKind.advanceReturned) -
      linkedAdvances;
  final fin = financing +
      fund(FundKind.shares) +
      fund(FundKind.depositForShares) +
      fund(FundKind.capital) +
      fund(FundKind.ownerGrant) +
      fund(FundKind.outsideGrant) +
      fund(FundKind.undecided) -
      fund(FundKind.expenseRepaid) -
      fund(FundKind.drawings) -
      fund(FundKind.dividend) -
      fund(FundKind.dividendPaid) +
      linkedAdvances;
  final net = operating + inv + fin + notClassified;
  return {
    'Operating activities': operating,
    'Investing activities': inv,
    'Financing activities': fin,
    if (notClassified != 0) 'Petty cash "Other", not yet classified':
        notClassified,
    'Net change in cash': net,
    if (cashAtOpening != null && cashToday != null) ...{
      'Cash and banks at opening': cashAtOpening,
      'Cash and banks today': cashToday,
      'Not explained by the records': cashToday - cashAtOpening - net,
    },
  };
}

/// Each partner's capital and current account: opening, money in, drawings,
/// the share of profit or loss and closing.
Map<String, int> partnerEquity(Iterable<FundEntry> funds, String id,
    int opening, DateTime from, DateTime to) {
  final own = funds.where((e) => e.personId == id);
  final added = fundTotal(own, FundKind.capital, from, to) +
      fundTotal(own, FundKind.ownerGrant, from, to) +
      fundTotal(own, FundKind.nonCashAsset, from, to) +
      expensePaidMinor(
          own.where((e) =>
              !e.date.isBefore(from) &&
              e.date.isBefore(DateTime(to.year, to.month, to.day + 1))),
          FundKind.treatmentCapital);
  final drawn = fundTotal(own, FundKind.drawings, from, to);
  // Profit (or loss) shared with the partner. Left out until a year is shared,
  // so a partnership that has not shared any profit reads as before.
  final shared = partnerProfitShareMinor(own, id, from, to);
  return {
    'At start': opening,
    'Money and assets put in': added,
    'Drawings': -drawn,
    if (shared != 0) 'Share of profit (or loss)': shared,
    'Today': opening + added - drawn + shared,
  };
}
