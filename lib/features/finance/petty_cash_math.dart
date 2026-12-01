// Petty cash rules in plain Dart: no storage, no Flutter. Money is whole minor
// units (amount x 100), like the report engine.

/// The "paid from" option that draws on the petty cash float. Expenses paid
/// from any other option never touch the float. The match ignores case and
/// surrounding spaces. This is the one place the name is decided.
const String pettyCashPaidFrom = 'Cash';

/// True when an expense paid from [paidFrom] is paid out of the float.
bool drawsOnPettyCash(String paidFrom) =>
    paidFrom.trim().toLowerCase() == pettyCashPaidFrom.toLowerCase();

/// Where the cash put into petty cash came from.
class PettyCashSource {
  PettyCashSource._();

  static const String bankWithdrawal = 'bank_withdrawal';
  static const String cashSales = 'cash_sales';
  static const String other = 'other';

  static const List<String> all = [bankWithdrawal, cashSales, other];

  static bool isValid(String s) => all.contains(s);

  static String label(String s) {
    switch (s) {
      case bankWithdrawal:
        return 'Bank withdrawal';
      case cashSales:
        return 'Cash sales';
      case other:
        return 'Other';
      default:
        return s;
    }
  }
}

/// One money movement that feeds the float, for [floatBalanceMinor].
class FloatEntry {
  final DateTime date;
  final int amountMinor;
  final bool voided;

  const FloatEntry({
    required this.date,
    required this.amountMinor,
    this.voided = false,
  });
}

DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

int _sum(Iterable<FloatEntry> entries, DateTime? asOf) {
  final limit = asOf == null ? null : _day(asOf);
  var total = 0;
  for (final e in entries) {
    if (e.voided) continue;
    if (limit != null && _day(e.date).isAfter(limit)) continue;
    total += e.amountMinor;
  }
  return total;
}

/// The float: every non-voided top-up minus every non-voided expense paid from
/// Cash, whoever logged it. Both are counted up to [asOf] (a whole day,
/// inclusive), or in full when [asOf] is null. It can be negative.
int floatBalanceMinor({
  required Iterable<FloatEntry> topUps,
  required Iterable<FloatEntry> cashExpenses,
  DateTime? asOf,
}) =>
    _sum(topUps, asOf) - _sum(cashExpenses, asOf);

/// True when at least one top-up is not voided. Until then petty cash has not
/// been started, and a float figure would only be the cash expenses of the
/// past with a minus sign.
bool pettyCashStarted(Iterable<FloatEntry> topUps) =>
    topUps.any((t) => !t.voided);
