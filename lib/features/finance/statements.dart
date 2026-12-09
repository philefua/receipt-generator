import 'balance_sheet.dart';
import 'models/fund_entry.dart';

/// Cash flow from the report figures plus what the report does not read:
/// owner funds, bills and taxes paid through their registers, and petty cash
/// marked "Other". Owner loans are already in the Loans register.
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
  int billsAndTaxPaid = 0,
  int notClassified = 0,
  int? cashAtOpening,
  int? cashToday,
}) {
  final op = operating - billsAndTaxPaid;
  final inv = investing -
      fund(FundKind.directorAdvance) +
      fund(FundKind.advanceReturned) -
      linkedAdvances;
  final fin = financing +
      fund(FundKind.shares) +
      fund(FundKind.capital) +
      fund(FundKind.ownerGrant) +
      fund(FundKind.outsideGrant) +
      fund(FundKind.undecided) -
      fund(FundKind.drawings) -
      fund(FundKind.dividend) +
      linkedAdvances;
  final net = op + inv + fin + notClassified;
  return {
    'Operating activities': op,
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

/// Each partner's capital: opening, money in, drawings and closing.
Map<String, int> partnerEquity(Iterable<FundEntry> funds, String id,
    int opening, DateTime from, DateTime to) {
  final own = funds.where((e) => e.personId == id);
  final added = fundTotal(own, FundKind.capital, from, to) +
      fundTotal(own, FundKind.ownerGrant, from, to) +
      fundTotal(own, FundKind.nonCashAsset, from, to);
  final drawn = fundTotal(own, FundKind.drawings, from, to);
  return {
    'At start': opening,
    'Money and assets put in': added,
    'Drawings': -drawn,
    'Today': opening + added - drawn,
  };
}
