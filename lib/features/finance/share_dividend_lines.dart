// Share deposits, allotments and declared dividends as balance sheet lines.
// Pure: the caller reads the registers, so this can be tested without Hive.
//
// Every figure counts entries dated from [from] to [to], inclusive, the same
// window the rest of the balance sheet uses. Voided entries never count.

import 'fund_math.dart';
import 'models/fund_entry.dart';

class ShareDividendLines {
  /// Deposits received for shares and not yet allotted.
  final int depositsHeldMinor;

  /// Share capital and share premium added by money for shares and by
  /// allotments.
  final int capitalAddedMinor, premiumAddedMinor;

  /// Dividends declared (two-step) and what is still unpaid, gross.
  final int dividendsDeclaredMinor, dividendPayableMinor;

  const ShareDividendLines({
    required this.depositsHeldMinor,
    required this.capitalAddedMinor,
    required this.premiumAddedMinor,
    required this.dividendsDeclaredMinor,
    required this.dividendPayableMinor,
  });

  /// True when the window holds no deposit, allotment or declared dividend.
  bool get isEmpty =>
      depositsHeldMinor == 0 &&
      premiumAddedMinor == 0 &&
      dividendsDeclaredMinor == 0 &&
      dividendPayableMinor == 0;
}

ShareDividendLines shareDividendLines(
    Iterable<FundEntry> entries, DateTime from, DateTime to) {
  final start = DateTime(from.year, from.month, from.day);
  final end = DateTime(to.year, to.month, to.day);
  final inWindow = [
    for (final e in entries)
      if (!e.isVoided && !e.date.isBefore(start) && !e.date.isAfter(end)) e
  ];
  return ShareDividendLines(
    depositsHeldMinor: totalDepositsHeldMinor(inWindow),
    capitalAddedMinor: shareCapitalAddedMinor(inWindow),
    premiumAddedMinor: sharePremiumAddedMinor(inWindow),
    dividendsDeclaredMinor:
        totalOfKindMinor(inWindow, FundKind.dividendDeclared),
    dividendPayableMinor: totalDividendPayableMinor(inWindow),
  );
}

/// Soft check, never blocks: dividends and drawings taken out of retained
/// earnings leave them below nil. [retainedAfterMinor] is retained earnings at
/// the start plus profit, less tax charges, undelivered jobs, drawings and
/// every dividend. Returns a message, or null.
String? dividendOverRetainedWarning({
  required int retainedAfterMinor,
  required int dividendsMinor,
  required String Function(int minor) money,
}) {
  if (dividendsMinor <= 0 || retainedAfterMinor >= 0) return null;
  return 'Dividends and drawings are ${money(-retainedAfterMinor)} more than '
      'the retained earnings available. A company should pay dividends only '
      'out of profits. Check with your accountant.';
}

/// Soft check, never blocks: share capital in the books differs from shares x
/// nominal value in the people register. An allotment does not change the
/// register by itself, so this reminds the manager to update it. Returns a
/// message, or null.
String? shareCapitalRegisterWarning({
  required int booksMinor,
  required int registerMinor,
  required String Function(int minor) money,
}) {
  if (booksMinor == registerMinor) return null;
  return 'Share capital in the books is ${money(booksMinor)}, but the people '
      'register gives ${money(registerMinor)} (shares x nominal value). '
      'Update the shareholdings in the people register, or check the entries.';
}

/// Soft check, never blocks: people with money for shares, a deposit or an
/// allotment in the books who are not shareholders in the people register.
/// [isShareholder] says whether a person id is a shareholder there (a
/// shareholder role or shares held); [nameOf] gives the name to show.
List<String> shareholderRegisterWarnings(
  Iterable<FundEntry> entries, {
  required bool Function(String personId) isShareholder,
  required String Function(String personId) nameOf,
}) {
  const kinds = {
    FundKind.shares,
    FundKind.depositForShares,
    FundKind.allotDeposit,
  };
  final seen = <String>{};
  final out = <String>[];
  for (final e in entries) {
    if (e.isVoided || !kinds.contains(e.kind) || e.personId.isEmpty) continue;
    if (!seen.add(e.personId) || isShareholder(e.personId)) continue;
    out.add('Money for shares is recorded for ${nameOf(e.personId)}, but the '
        'people register does not show them as a shareholder.');
  }
  return out;
}
