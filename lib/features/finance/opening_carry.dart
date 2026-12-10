import 'bank_ledger.dart';
import 'opening_balances.dart';
import 'report_inputs.dart';

// Carries every opening balance forward to today.
//
// The opening balances are the position at the start of the opening day. Each
// line is joined to the register that tracks it since then, so nothing is
// counted twice and nothing is dropped. A gap that cannot be joined is shown
// as its own line or reported in a warning; nothing is added to hide it.
//
// Pure: the caller reads the registers, so this can be tested without Hive.

/// One saved bank reconciliation that has not been voided.
class BankReading {
  final String account;
  final DateTime date;
  final int book;
  const BankReading(this.account, this.date, this.book);
}

class CarryInput {
  final OpeningBalances opening;

  /// The petty cash float today, and at the end of the day before the opening
  /// date. Null when the float cannot be read.
  final int? floatNow, floatBeforeOpening;

  /// The first day whose cash sales count towards the float. Null when petty
  /// cash was never started.
  final DateTime? cashSalesFrom;

  /// Every account other than Cash, by id, and the ids still active.
  final Map<String, String> bankNames;
  final Set<String> activeBanks;

  /// Money through the banks, from [bankMoves]. Moves dated before the opening
  /// date are left out here.
  final List<BankMove> bankMoves;

  /// Saved bank reconciliations. They check the bank figures; they do not
  /// replace them.
  final List<BankReading> reconciliations;

  /// The latest stock count dated on or after the opening date, up to today.
  final ({DateTime date, int value})? latestCount;

  /// Each register as it stood at the end of the day before the opening date,
  /// and today.
  final int receivablesAtOpening, receivablesNow;
  final int fixedAtOpening, fixedNow;
  final int payablesAtOpening, payablesNow;
  final int loansAtOpening, loansNow;

  /// Assets contributed in kind since the opening date (Owner funds), and
  /// assets entered in the register as already owned, dated since then.
  final int inKindSinceOpening, noCashAdditionsSinceOpening;

  /// Register balances at the opening date that have no opening line.
  final int prepaymentsAtOpening, taxPayableAtOpening;

  const CarryInput({
    required this.opening,
    this.floatNow,
    this.floatBeforeOpening,
    this.cashSalesFrom,
    this.bankNames = const {},
    this.activeBanks = const {},
    this.bankMoves = const [],
    this.reconciliations = const [],
    this.latestCount,
    this.receivablesAtOpening = 0,
    this.receivablesNow = 0,
    this.fixedAtOpening = 0,
    this.fixedNow = 0,
    this.payablesAtOpening = 0,
    this.payablesNow = 0,
    this.loansAtOpening = 0,
    this.loansNow = 0,
    this.inKindSinceOpening = 0,
    this.noCashAdditionsSinceOpening = 0,
    this.prepaymentsAtOpening = 0,
    this.taxPayableAtOpening = 0,
  });
}

class Carried {
  final Map<String, int> assets, liabilities;
  final List<String> warnings;
  const Carried(this.assets, this.liabilities, this.warnings);
}

DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);
String _date(DateTime d) => _day(d).toIso8601String().substring(0, 10);

/// Kobo as "1,234.50". No currency symbol, so it suits any shop.
String carryMoney(int kobo) {
  final a = kobo.abs();
  final whole = (a ~/ 100)
      .toString()
      .replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');
  return '${kobo < 0 ? '-' : ''}$whole.${(a % 100).toString().padLeft(2, '0')}';
}

Carried carryForward(CarryInput i) {
  final o = i.opening;
  final start = _day(o.date);
  final warnings = <String>[];
  final assets = <String, int>{};
  final liabilities = <String, int>{};
  int open(String k) => o.kobo[k] ?? 0;

  // ---- Cash: opening cash plus what went through the float since. ----------
  final openCash = open(OpeningBalances.cash);
  final now = i.floatNow, before = i.floatBeforeOpening;
  if (now == null || before == null) {
    assets['Cash'] = openCash;
    warnings.add('The petty cash float could not be read, so Cash shows the '
        'opening cash only.');
  } else {
    assets['Cash'] = openCash + now - before;
    final from = i.cashSalesFrom;
    if (from == null) {
      warnings.add('Petty cash has not been started, so cash sales since the '
          'opening date are not in Cash.');
    } else if (_day(from).isAfter(start)) {
      warnings.add('Cash sales count from ${_date(from)}, after the opening '
          'date ${_date(start)}. Cash sales between them are missing from '
          'Cash: move the petty cash start day back to ${_date(start)}.');
    }
    if (assets['Cash']! < 0) {
      warnings.add('Cash is below nil. Some cash in or out is not recorded, '
          'or the opening cash is too low.');
    }
  }

  // ---- Banks: opening balance plus everything recorded through them. --------
  final moves = [
    for (final m in i.bankMoves)
      if (!_day(m.date).isBefore(start)) m
  ];
  int moved(String id, [DateTime? upTo]) => moves
      .where((m) =>
          m.account == id && (upTo == null || !m.date.isAfter(_day(upTo))))
      .fold(0, (t, m) => t + m.amount);
  final latest = <String, BankReading>{};
  for (final r in i.reconciliations) {
    if (_day(r.date).isBefore(start)) continue;
    final old = latest[r.account];
    if (old == null || !r.date.isBefore(old.date)) latest[r.account] = r;
  }
  final ids = <String>{
    for (final k in o.kobo.keys)
      if (k.startsWith(OpeningBalances.bankPrefix))
        k.substring(OpeningBalances.bankPrefix.length),
    ...i.activeBanks,
    for (final m in moves)
      if (m.account.isNotEmpty) m.account,
  };
  for (final id in ids) {
    final name = i.bankNames[id] ?? id;
    final openBank = open('${OpeningBalances.bankPrefix}$id');
    final balance = openBank + moved(id);
    assets['Bank: $name'] = balance;
    if (balance < 0) {
      warnings.add('Bank: $name is below nil. Money into it may be missing, '
          'or the opening balance is too low.');
    }
    final r = latest[id];
    if (r != null) {
      final books = openBank + moved(id, r.date);
      if (books != r.book) {
        warnings.add('Your reconciliation of $name on ${_date(r.date)} gives '
            '${carryMoney(r.book)} in the books, but the records come to '
            '${carryMoney(books)}: ${carryMoney(r.book - books)} apart. '
            'Look for a missing or wrong entry.');
      }
    }
  }
  final unset = <String, int>{};
  for (final m in moves) {
    if (m.account.isEmpty) unset[m.via] = (unset[m.via] ?? 0) + m.amount;
  }
  for (final e in unset.entries) {
    if (e.value == 0) continue;
    assets['Bank not chosen: ${e.key}'] = e.value;
    warnings.add('${carryMoney(e.value)} went through "${e.key}" since the '
        'opening date, but no bank account is chosen for it. Choose one in '
        'Accounts, under Payment methods.');
  }

  // ---- Stock: a count since the opening date replaces it. -------------------
  final count = i.latestCount;
  if (count != null) {
    assets['Stock (count of ${_date(count.date)})'] = count.value;
  } else {
    assets['Stock (opening balance)'] = open(OpeningBalances.stock);
  }

  // ---- Lines kept in a register. --------------------------------------------
  // The register carries what it held at the opening date. Any part of the
  // opening figure it does not hold is shown as its own line.
  void split(Map<String, int> into, String label, String key, int atOpening,
      int now, String restLabel, String register, String hint) {
    into[label] = now;
    final rest = open(key) - atOpening;
    if (rest > 0) {
      into[restLabel] = rest;
      warnings.add('${carryMoney(rest)} of opening ${label.toLowerCase()} is '
          'not in the $register, so it shows as its own line. $hint');
    } else if (rest < 0) {
      warnings.add('The $register held ${carryMoney(atOpening)} on the '
          'opening date, ${carryMoney(-rest)} more than the opening balance '
          'of ${carryMoney(open(key))}. The sheet is out by that much: '
          'correct the opening balances or the register.');
    }
  }

  split(
      assets,
      'Receivables',
      OpeningBalances.receivables,
      i.receivablesAtOpening,
      i.receivablesNow,
      'Receivables from before the app',
      'receipts',
      'It stays until those debts are written off or collected.');
  split(
      assets,
      'Fixed assets',
      OpeningBalances.fixedAssets,
      i.fixedAtOpening,
      i.fixedNow,
      'Fixed assets not in the register',
      'asset register',
      'Add them to Assets as already owned, dated before the opening date.');

  final inKind = i.inKindSinceOpening - i.noCashAdditionsSinceOpening;
  if (inKind > 0) {
    assets['Assets contributed in kind, not in the register'] = inKind;
    warnings.add('${carryMoney(inKind)} of assets contributed in kind is not '
        'in the asset register. Add them to Assets as already owned, dated '
        'when they were contributed.');
  } else if (inKind < 0) {
    warnings.add('Assets marked as already owned and dated since the opening '
        'date come to ${carryMoney(-inKind)} more than the assets contributed '
        'in kind. Record the contribution in Owner funds, or include the '
        'asset in the opening fixed assets.');
  }

  split(
      liabilities,
      'Suppliers and accruals',
      OpeningBalances.payables,
      i.payablesAtOpening,
      i.payablesNow,
      'Payables from before the register',
      'bills register',
      'Enter those bills in Stock and bills, dated before the opening date, '
          'so paying them is not counted as a new expense.');
  split(
      liabilities,
      'Loans',
      OpeningBalances.loans,
      i.loansAtOpening,
      i.loansNow,
      'Loans not in the register',
      'Loans register',
      'Add them to Loans as existing loans, so repayments reduce them.');

  // ---- Register balances with no opening line. -------------------------------
  if (i.prepaymentsAtOpening != 0) {
    warnings.add('Prepayments of ${carryMoney(i.prepaymentsAtOpening)} were '
        'already in the register on the opening date but are not in the '
        'opening balances. The sheet is out by that much.');
  }
  if (i.taxPayableAtOpening != 0) {
    warnings.add('Tax payable of ${carryMoney(i.taxPayableAtOpening)} was '
        'already recorded before the opening date but is not in the opening '
        'balances. The sheet is out by that much.');
  }

  return Carried(assets, liabilities, warnings);
}

/// [input] with the opening stock as the stock count at the end of the day
/// before the opening date, so profit since then includes the change in stock.
/// Counts dated on or before that day are left out: the opening balance
/// replaces them.
ReportInput withOpeningStock(ReportInput input, OpeningBalances opening) {
  final d = _day(opening.date);
  final dayBefore = DateTime(d.year, d.month, d.day - 1);
  return ReportInput(
    settings: input.settings,
    receipts: input.receipts,
    expenses: input.expenses,
    writeoffs: input.writeoffs,
    stockCounts: [
      ReportStockCount(
          date: dayBefore,
          valueMinor: opening.kobo[OpeningBalances.stock] ?? 0),
      for (final c in input.stockCounts)
        if (_day(c.date).isAfter(dayBefore)) c,
    ],
    assets: input.assets,
    loans: input.loans,
    repayments: input.repayments,
    pettyCash: input.pettyCash,
    pettyCashOuts: input.pettyCashOuts,
    pettyCashAutoFrom: input.pettyCashAutoFrom,
    fundCashIn: input.fundCashIn,
    fundCashOut: input.fundCashOut,
    partnerShares: input.partnerShares,
    legacy: input.legacy,
  );
}
