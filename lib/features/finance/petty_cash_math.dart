// Petty cash rules in plain Dart: no storage, no Flutter. Money is whole minor
// units (amount x 100), like the report engine.

/// The "paid from" option that draws on the petty cash float. Expenses paid
/// from any other option never touch the float. The match ignores case and
/// surrounding spaces. This is the one place the name is decided.
const String pettyCashPaidFrom = 'Cash';

/// True when an expense paid from [paidFrom] is paid out of the float.
bool drawsOnPettyCash(String paidFrom) =>
    paidFrom.trim().toLowerCase() == pettyCashPaidFrom.toLowerCase();

/// True when a receipt paid by [paymentMethod] put cash in the till. Same
/// name and same rule as [drawsOnPettyCash].
bool isCashPayment(String paymentMethod) => drawsOnPettyCash(paymentMethod);

/// Where the cash put into petty cash came from.
class PettyCashSource {
  PettyCashSource._();

  static const String bankWithdrawal = 'bank_withdrawal';

  /// Cash sales now go into the float on their own. This stays valid so older
  /// top-ups made by hand with this source still read, but the form no longer
  /// offers it ([manualChoices]).
  static const String cashSales = 'cash_sales';
  static const String other = 'other';

  static const List<String> all = [bankWithdrawal, cashSales, other];

  /// What the "Add cash to petty cash" form offers.
  static const List<String> manualChoices = [bankWithdrawal, other];

  static bool isValid(String s) => all.contains(s);

  static String label(String s) {
    switch (s) {
      case bankWithdrawal:
        return 'Bank withdrawal';
      case cashSales:
        return 'Cash sales (added by hand)';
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

/// Why cash left the float without being an expense.
class CashOutReason {
  CashOutReason._();

  static const String banked = 'banked';
  static const String ownerTook = 'owner_took';
  static const String other = 'other';

  static const List<String> all = [banked, ownerTook, other];

  static bool isValid(String s) => all.contains(s);

  static String label(String s) {
    switch (s) {
      case banked:
        return 'Banked';
      case ownerTook:
        return 'Taken by owner';
      case other:
        return 'Other';
      default:
        return s;
    }
  }
}

/// The cash a receipt put in the till, in minor units. A sale counts what was
/// paid at the time (the deposit, or the whole total when it was paid in
/// full). A balance payment counts its whole amount. Anything not paid in Cash
/// counts nothing. This is the same figure the Cashflow reads.
int cashReceivedMinor({
  required String paymentMethod,
  required bool isBalancePayment,
  required int totalMinor,
  required int depositMinor,
}) {
  if (!isCashPayment(paymentMethod)) return 0;
  final v = isBalancePayment ? totalMinor : depositMinor;
  return v > 0 ? v : 0;
}

/// The cash sales that count towards the float: [cashReceipts] (one entry per
/// receipt, already worked out with [cashReceivedMinor]) dated on or after
/// [from]. Nothing counts while [from] is null, so a shop that never started
/// petty cash is unchanged.
List<FloatEntry> cashSalesSince(
    DateTime? from, Iterable<FloatEntry> cashReceipts) {
  if (from == null) return const [];
  final start = _day(from);
  return [
    for (final e in cashReceipts)
      if (e.amountMinor > 0 && !_day(e.date).isBefore(start)) e,
  ];
}

/// The float: every non-voided top-up, plus the cash sales ([cashSales], see
/// [cashSalesSince]), minus every non-voided cash-out, minus every non-voided
/// expense paid from Cash whoever logged it. All are counted up to [asOf] (a
/// whole day, inclusive), or in full when [asOf] is null. It can be negative.
int floatBalanceMinor({
  required Iterable<FloatEntry> topUps,
  required Iterable<FloatEntry> cashExpenses,
  Iterable<FloatEntry> cashSales = const [],
  Iterable<FloatEntry> cashOuts = const [],
  Iterable<FloatEntry> otherCashIn = const [],
  Iterable<FloatEntry> otherCashOut = const [],
  DateTime? asOf,
}) =>
    _sum(topUps, asOf) +
    _sum(cashSales, asOf) +
    _sum(otherCashIn, asOf) -
    _sum(otherCashOut, asOf) -
    _sum(cashOuts, asOf) -
    _sum(cashExpenses, asOf);

/// Loans and assets paid in Cash move the float too. Like cash sales, they
/// count from the automatic start day and not at all while there is none.
/// [otherCashIn] and [otherCashOut] of [floatBalanceMinor] take the result.
List<FloatEntry> floatEntriesSince(
        DateTime? from, Iterable<FloatEntry> entries) =>
    cashSalesSince(from, entries);

/// True when at least one top-up is not voided. Until then petty cash has not
/// been started, and a float figure would only be the cash expenses of the
/// past with a minus sign.
bool pettyCashStarted(Iterable<FloatEntry> topUps) =>
    topUps.any((t) => !t.voided);
