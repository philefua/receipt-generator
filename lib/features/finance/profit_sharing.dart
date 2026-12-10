// Sharing a partnership's profit (or loss) for a year between the partners.
// Pure: the repository reads the register and saves the entries.

/// Prefix of the balance sheet lines that show each partner's current account.
const String partnerCurrentPrefix = 'Current account: ';

/// The financial year ends from [from] to [to], inclusive, oldest first, for a
/// year end on [day] of [month]. A day past the end of the month (29 to 31)
/// is taken as the last day of that month.
List<DateTime> yearEndsBetween({
  required int day,
  required int month,
  required DateTime from,
  required DateTime to,
}) {
  if (month < 1 || month > 12 || day < 1) return const [];
  final start = DateTime(from.year, from.month, from.day);
  final end = DateTime(to.year, to.month, to.day);
  final out = <DateTime>[];
  for (var y = start.year; y <= end.year; y++) {
    final last = DateTime(y, month + 1, 0).day;
    final d = DateTime(y, month, day > last ? last : day);
    if (!d.isBefore(start) && !d.isAfter(end)) out.add(d);
  }
  return out;
}

/// What is wrong with the partners' profit shares, or null when they can be
/// used. [basisPoints] is each partner's share on the day, in hundredths of a
/// percent (10000 is 100%). Partners with no share are left out by the caller.
String? profitShareProblem(Map<String, int> basisPoints) {
  if (basisPoints.isEmpty) {
    return 'No partner has a profit share on that date. Enter the profit '
        'shares in the people register first.';
  }
  final total = basisPoints.values.fold(0, (t, v) => t + v);
  if (total != 10000) {
    final pct = (total / 100).toStringAsFixed(total % 100 == 0 ? 0 : 2);
    return 'The profit shares total $pct% on that date. They must total 100%. '
        'Correct them in the people register first.';
  }
  return null;
}

typedef ProfitShareLine = ({String personId, int basisPoints, int amountMinor});

/// Splits [profitMinor] (negative for a loss) by share. Each partner gets the
/// whole minor units their share comes to, and the few left over go to the
/// partner with the largest share (the first of them), so the parts add up to
/// the whole exactly. Amounts carry the sign of [profitMinor]. Call
/// [profitShareProblem] first: shares that do not total 100% give a split that
/// does not add up.
List<ProfitShareLine> planProfitShares(
    int profitMinor, Map<String, int> basisPoints) {
  final sign = profitMinor < 0 ? -1 : 1;
  final whole = profitMinor.abs();
  final lines = <ProfitShareLine>[];
  var given = 0;
  String? largest;
  var largestBp = -1;
  for (final e in basisPoints.entries) {
    final part = whole * e.value ~/ 10000;
    given += part;
    lines.add((personId: e.key, basisPoints: e.value, amountMinor: part));
    if (e.value > largestBp) {
      largestBp = e.value;
      largest = e.key;
    }
  }
  final left = whole - given;
  return [
    for (final l in lines)
      (
        personId: l.personId,
        basisPoints: l.basisPoints,
        amountMinor:
            sign * (l.amountMinor + (l.personId == largest ? left : 0)),
      ),
  ];
}
