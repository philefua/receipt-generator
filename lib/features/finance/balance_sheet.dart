import 'models/fund_entry.dart';

/// Lines in kobo. The difference is reported, never filled in.
class BalanceSheet {
  final Map<String, int> assets, liabilities, equity;
  const BalanceSheet(this.assets, this.liabilities, this.equity);

  static int total(Map<String, int> m) => m.values.fold(0, (a, b) => a + b);

  int get difference =>
      total(assets) - total(liabilities) - total(equity);
}

/// Net movement of one kind of owner funds between two days, inclusive.
int fundTotal(Iterable<FundEntry> entries, String kind, DateTime from,
        DateTime to) =>
    entries
        .where((e) =>
            e.kind == kind &&
            !e.isVoided &&
            !e.date.isBefore(from) &&
            e.date.isBefore(DateTime(to.year, to.month, to.day + 1)))
        .fold(0, (t, e) => t + e.amountMinor);
