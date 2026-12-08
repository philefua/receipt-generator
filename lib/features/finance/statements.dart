import 'balance_sheet.dart';
import 'models/fund_entry.dart';

/// Cash flow from the report figures plus owner funds, which the report does
/// not include. Owner loans are already in the Loans register.
Map<String, int> cashFlow({
  required int operating,
  required int investing,
  required int financing,
  required int Function(String kind) fund,
}) {
  final inv = investing -
      fund(FundKind.directorAdvance) +
      fund(FundKind.advanceReturned);
  final fin = financing +
      fund(FundKind.shares) +
      fund(FundKind.capital) +
      fund(FundKind.ownerGrant) +
      fund(FundKind.outsideGrant) +
      fund(FundKind.undecided) -
      fund(FundKind.drawings) -
      fund(FundKind.dividend);
  return {
    'Operating activities': operating,
    'Investing activities': inv,
    'Financing activities': fin,
    'Net change in cash': operating + inv + fin,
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
