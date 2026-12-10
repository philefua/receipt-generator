import 'package:hive/hive.dart';

import '../../models/receipt.dart';
import 'balance_repository.dart';
import 'cash_settlements.dart';
import 'expense_repository.dart';
import 'expense_totals.dart';
import 'finance_boxes.dart';
import 'fund_math.dart' show fundFloatEntries;
import 'models/asset.dart';
import 'models/fund_entry.dart';
import 'models/loan.dart';
import 'models/loan_transaction.dart';
import 'models/petty_cash_out.dart';
import 'models/petty_cash_topup.dart';
import 'petty_cash_math.dart';

/// One top-up to be saved, for [PettyCashRepository.addTopUpsBatch].
class TopUpDraft {
  final DateTime date;
  final double amount;
  final String source;
  final String note;

  /// True for a top-up made by the statement importer.
  final bool fromImport;

  const TopUpDraft({
    required this.date,
    required this.amount,
    required this.source,
    this.note = '',
    this.fromImport = false,
  });
}

/// The outcome of [PettyCashRepository.addTopUpsBatch].
class TopUpBatchResult {
  /// A message for the user, or null when everything was saved.
  final String? error;

  /// Ids of the saved top-ups, in the same order as the drafts.
  final List<String> ids;

  const TopUpBatchResult.failed(String message)
      : error = message,
        ids = const [];

  const TopUpBatchResult.saved(this.ids) : error = null;

  bool get ok => error == null;
}

/// One cash-out to be saved in a batch, for
/// [PettyCashRepository.addCashOutsBatch].
class CashOutDraft {
  final DateTime date;
  final double amount;
  final String reason;
  final String note;

  /// For banked cash: the "paid from" option the cash went into.
  final String toMethod;

  /// True for a cash-out made by the statement importer.
  final bool fromImport;

  const CashOutDraft({
    required this.date,
    required this.amount,
    required this.reason,
    this.note = '',
    this.toMethod = '',
    this.fromImport = false,
  });
}

/// The outcome of [PettyCashRepository.addCashOutsBatch].
class CashOutBatchResult {
  /// A message for the user, or null when everything was saved.
  final String? error;

  /// Ids of the saved cash-outs, in the same order as the drafts.
  final List<String> ids;

  const CashOutBatchResult.failed(String message)
      : error = message,
        ids = const [];

  const CashOutBatchResult.saved(this.ids) : error = null;

  bool get ok => error == null;
}

/// Reads and writes petty cash top-ups. Uses only the `hive` package so it can
/// be tested directly. Rules enforced here, not only in the screens:
///  - amount above zero, rounded to 2 places
///  - the date cannot be in the future
///  - the source is Bank withdrawal, Cash sales or Other
///  - no edit and no delete; the only change allowed is voiding, with a reason
///
/// Cash-outs (banked, taken by the owner, other) are kept in the same box under
/// ids starting `po_`, with the same rules: no edit, no delete, void with a
/// reason.
///
/// The float itself is never stored. It is worked out each time from the
/// top-ups, the cash sales (read from the receipts), the cash-outs and the
/// expenses paid from Cash, so it can never drift. Cash sales count from the
/// day kept under [autoSalesFromKey], which the manager can change.
class PettyCashRepository {
  PettyCashRepository._();
  static final PettyCashRepository instance = PettyCashRepository._();

  /// Ids of top-ups start with this (expenses are `exp_`, loan repayments
  /// `lt_`), so the import ledger can tell what a stored id points at.
  static const String idPrefix = 'pc_';

  /// Ids of cash-outs start with this.
  static const String outIdPrefix = 'po_';

  /// The one setting kept in this box: the first day whose cash sales count
  /// towards the float, as `yyyy-MM-dd`. Not a top-up and not a cash-out, so
  /// the readers skip it.
  static const String autoSalesFromKey = 'cfg_auto_sales_from';

  static const int maxNoteLength = 200;

  Box<dynamic>? get box {
    try {
      return Hive.isBoxOpen(FinanceBoxes.pettyCashBox)
          ? Hive.box<dynamic>(FinanceBoxes.pettyCashBox)
          : null;
    } catch (_) {
      return null;
    }
  }

  bool get isReady => box != null;

  static DateTime dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

  static String _dateText(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  /// What is wrong with [d], or null when it can be saved.
  static String? problemWith(TopUpDraft d, DateTime today) {
    if (d.amount.isNaN || d.amount.isInfinite || d.amount <= 0) {
      return 'Enter an amount above zero.';
    }
    final rounded = double.parse(d.amount.toStringAsFixed(2));
    if (rounded <= 0) return 'Enter an amount above zero.';
    if (dateOnly(d.date).isAfter(dateOnly(today))) {
      return 'The date cannot be in the future.';
    }
    if (!PettyCashSource.isValid(d.source)) return 'Choose where the cash came from.';
    if (d.note.trim().length > maxNoteLength) {
      return 'The note is too long (at most $maxNoteLength characters).';
    }
    return null;
  }

  /// Saves one top-up. Returns an error message, or null on success.
  Future<String?> addTopUp({
    required DateTime date,
    required double amount,
    required String source,
    String note = '',
    DateTime? now,
  }) async {
    final r = await addTopUpsBatch(
      [TopUpDraft(date: date, amount: amount, source: source, note: note)],
      now: now,
    );
    return r.error;
  }

  /// Saves several top-ups at once, all or none: every draft is checked first,
  /// and when any one fails nothing is saved.
  Future<TopUpBatchResult> addTopUpsBatch(
    List<TopUpDraft> drafts, {
    DateTime? now,
  }) async {
    final b = box;
    if (b == null) {
      return const TopUpBatchResult.failed(
          'Petty cash is not available on this device.');
    }
    if (drafts.isEmpty) {
      return const TopUpBatchResult.failed('There is nothing to post.');
    }
    final clock = now ?? DateTime.now();
    var stamp = clock.microsecondsSinceEpoch;
    final alreadyStarted = hasStarted;
    final built = <PettyCashTopUp>[];
    for (final d in drafts) {
      final problem = problemWith(d, clock);
      if (problem != null) {
        return TopUpBatchResult.failed(
            drafts.length > 1 ? 'Nothing was posted. $problem' : problem);
      }
      while (b.containsKey('$idPrefix$stamp') ||
          built.any((t) => t.id == '$idPrefix$stamp')) {
        stamp++;
      }
      final id = '$idPrefix$stamp';
      stamp++;
      built.add(PettyCashTopUp(
        id: id,
        date: dateOnly(d.date),
        createdAt: clock,
        amountMinor: toMinor(double.parse(d.amount.toStringAsFixed(2))),
        source: d.source,
        note: d.note.trim(),
        fromImport: d.fromImport,
      ));
    }
    final records = <String, String>{
      for (final t in built) t.id: t.toJsonString(),
    };
    if (autoSalesFrom == null) {
      // Petty cash is being started: cash sales count from the first top-up's
      // day. When it was started before this setting existed, from today.
      var first = dateOnly(clock);
      if (!alreadyStarted) {
        first = built.map((t) => t.date).reduce((a, c) => a.isBefore(c) ? a : c);
      }
      records[autoSalesFromKey] = _dateText(first);
    }
    try {
      await b.putAll(records);
    } catch (_) {
      return const TopUpBatchResult.failed(
          'Nothing was posted. The top-up could not be saved on this device.');
    }
    return TopUpBatchResult.saved([for (final t in built) t.id]);
  }

  /// Voids a top-up. The reason is required. The record stays in storage and
  /// leaves the float. Returns an error or null.
  Future<String?> voidTopUp(String id, String reason, {DateTime? now}) async {
    final r = reason.trim();
    if (r.isEmpty) return 'Enter a reason for voiding.';
    final b = box;
    if (b == null) return 'Petty cash is not available on this device.';
    final t = PettyCashTopUp.tryParse(b.get(id));
    if (t == null) return 'That top-up could not be found.';
    if (t.isVoided) return 'This top-up is already voided.';
    try {
      await b.put(id, t.voided(now ?? DateTime.now(), r).toJsonString());
    } catch (_) {
      return 'Could not void the top-up. Please try again.';
    }
    return null;
  }

  /// Removes top-ups that were saved a moment ago, when the rest of the same
  /// statement posting then failed. Only for undoing a posting that was never
  /// finished; a finished top-up is only ever voided.
  Future<bool> discardBatch(List<String> ids) async {
    final b = box;
    if (b == null) return false;
    try {
      await b.deleteAll(ids);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Every top-up, newest day first. Damaged records are skipped.
  List<PettyCashTopUp> all() {
    final b = box;
    if (b == null) return const [];
    final list = <PettyCashTopUp>[];
    try {
      for (final key in b.keys) {
        final t = PettyCashTopUp.tryParse(b.get(key));
        if (t != null) list.add(t);
      }
    } catch (_) {
      return const [];
    }
    list.sort((a, c) {
      final d = c.date.compareTo(a.date);
      return d != 0 ? d : c.createdAt.compareTo(a.createdAt);
    });
    return list;
  }

  PettyCashTopUp? byId(String id) {
    try {
      return PettyCashTopUp.tryParse(box?.get(id));
    } catch (_) {
      return null;
    }
  }

  /// True while the top-up or cash-out exists and is not voided.
  bool isLive(String id) {
    if (id.startsWith(outIdPrefix)) {
      try {
        final o = PettyCashCashOut.tryParse(box?.get(id));
        return o != null && !o.isVoided;
      } catch (_) {
        return false;
      }
    }
    final t = byId(id);
    return t != null && !t.isVoided;
  }

  bool get hasStarted => pettyCashStarted([for (final t in all()) t.floatEntry]);

  // ---- cash sales (read from the receipts) ------------------------------------

  /// The first day whose cash sales count towards the float, or null when petty
  /// cash has not been started.
  DateTime? get autoSalesFrom {
    final v = box?.get(autoSalesFromKey);
    if (v is! String) return null;
    final d = DateTime.tryParse(v);
    return d == null ? null : dateOnly(d);
  }

  /// Changes the first day whose cash sales count. Cash sales before it stay
  /// out of the float (for example, ones already moved in by hand). Returns an
  /// error message, or null on success.
  Future<String?> setAutoSalesFrom(DateTime day, {DateTime? now}) async {
    final b = box;
    if (b == null) return 'Petty cash is not available on this device.';
    final d = dateOnly(day);
    if (d.isAfter(dateOnly(now ?? DateTime.now()))) {
      return 'The date cannot be in the future.';
    }
    try {
      await b.put(autoSalesFromKey, _dateText(d));
    } catch (_) {
      return 'Could not save the date. Please try again.';
    }
    return null;
  }

  /// For a shop that started petty cash before cash sales were automatic: the
  /// count begins today, so cash sales already moved in by hand are not added
  /// twice. Does nothing when it is already set or petty cash has not been
  /// started. Never throws.
  Future<void> ensureAutoSalesStart({DateTime? now}) async {
    try {
      if (box == null || autoSalesFrom != null || !hasStarted) return;
      await setAutoSalesFrom(dateOnly(now ?? DateTime.now()), now: now);
    } catch (_) {}
  }

  Box<Receipt>? get _receiptBox {
    try {
      return Hive.isBoxOpen(BalanceRepository.receiptsBoxName)
          ? Hive.box<Receipt>(BalanceRepository.receiptsBoxName)
          : null;
    } catch (_) {
      return null;
    }
  }

  /// The cash a receipt put in the till, in minor units. A sale made before
  /// deposits existed (zero deposit and zero balance owed) was paid in full,
  /// the same tidy-up the reports use.
  static int cashReceivedOf(Receipt r) {
    final total = toMinor(r.totalPayable);
    var deposit = toMinor(r.depositPaid);
    final balance = toMinor(r.balanceOwed);
    if (!r.isBalancePayment && deposit == 0 && balance == 0 && total > 0) {
      deposit = total;
    }
    return cashReceivedMinor(
      paymentMethod: r.paymentMethod,
      isBalancePayment: r.isBalancePayment,
      totalMinor: total,
      depositMinor: deposit,
    );
  }

  /// The cash sales that count towards the float. Empty while petty cash has
  /// not been started or the receipts cannot be read.
  List<FloatEntry> cashSales() {
    final receipts = _receiptBox;
    if (receipts == null) return const [];
    try {
      return cashSalesSince(autoSalesFrom, [
        for (final r in receipts.values)
          FloatEntry(date: r.issuedAt, amountMinor: cashReceivedOf(r)),
      ]);
    } catch (_) {
      return const [];
    }
  }

  // ---- cash-outs ----------------------------------------------------------------

  /// What is wrong with a cash-out, or null when it can be saved.
  static String? problemWithCashOut({
    required DateTime date,
    required double amount,
    required String reason,
    String note = '',
    required DateTime today,
  }) {
    if (amount.isNaN || amount.isInfinite || amount <= 0) {
      return 'Enter an amount above zero.';
    }
    if (double.parse(amount.toStringAsFixed(2)) <= 0) {
      return 'Enter an amount above zero.';
    }
    if (dateOnly(date).isAfter(dateOnly(today))) {
      return 'The date cannot be in the future.';
    }
    if (!CashOutReason.isValid(reason)) return 'Choose where the cash went.';
    if (note.trim().length > maxNoteLength) {
      return 'The note is too long (at most $maxNoteLength characters).';
    }
    return null;
  }

  /// Saves one cash-out. Returns an error message, or null on success.
  Future<String?> addCashOut({
    required DateTime date,
    required double amount,
    required String reason,
    String note = '',
    String toMethod = '',
    DateTime? now,
  }) async {
    final r = await addCashOutsBatch(
      [
        CashOutDraft(
          date: date,
          amount: amount,
          reason: reason,
          note: note,
          toMethod: toMethod,
        ),
      ],
      now: now,
    );
    return r.error;
  }

  /// Saves several cash-outs at once, all or none: every draft is checked
  /// first, and when any one fails nothing is saved.
  Future<CashOutBatchResult> addCashOutsBatch(
    List<CashOutDraft> drafts, {
    DateTime? now,
  }) async {
    final b = box;
    if (b == null) {
      return const CashOutBatchResult.failed(
          'Petty cash is not available on this device.');
    }
    if (drafts.isEmpty) {
      return const CashOutBatchResult.failed('There is nothing to post.');
    }
    final clock = now ?? DateTime.now();
    var stamp = clock.microsecondsSinceEpoch;
    final built = <PettyCashCashOut>[];
    for (final d in drafts) {
      final problem = problemWithCashOut(
        date: d.date,
        amount: d.amount,
        reason: d.reason,
        note: d.note,
        today: clock,
      );
      if (problem != null) {
        return CashOutBatchResult.failed(
            drafts.length > 1 ? 'Nothing was posted. $problem' : problem);
      }
      while (b.containsKey('$outIdPrefix$stamp') ||
          built.any((o) => o.id == '$outIdPrefix$stamp')) {
        stamp++;
      }
      final id = '$outIdPrefix$stamp';
      stamp++;
      built.add(PettyCashCashOut(
        id: id,
        date: dateOnly(d.date),
        createdAt: clock,
        amountMinor: toMinor(double.parse(d.amount.toStringAsFixed(2))),
        reason: d.reason,
        note: d.note.trim(),
        toMethod: d.toMethod.trim(),
        fromImport: d.fromImport,
      ));
    }
    try {
      await b.putAll({for (final o in built) o.id: o.toJsonString()});
    } catch (_) {
      return const CashOutBatchResult.failed(
          'Nothing was posted. The cash-out could not be saved on this device.');
    }
    return CashOutBatchResult.saved([for (final o in built) o.id]);
  }

  /// Voids a cash-out. The reason is required. The record stays in storage and
  /// leaves the float. Returns an error or null.
  Future<String?> voidCashOut(String id, String reason, {DateTime? now}) async {
    final r = reason.trim();
    if (r.isEmpty) return 'Enter a reason for voiding.';
    final b = box;
    if (b == null) return 'Petty cash is not available on this device.';
    final o = PettyCashCashOut.tryParse(b.get(id));
    if (o == null) return 'That entry could not be found.';
    if (o.isVoided) return 'This entry is already voided.';
    try {
      await b.put(id, o.voided(now ?? DateTime.now(), r).toJsonString());
    } catch (_) {
      return 'Could not void the entry. Please try again.';
    }
    return null;
  }

  /// Every cash-out, newest day first. Damaged records are skipped.
  List<PettyCashCashOut> allCashOuts() {
    final b = box;
    if (b == null) return const [];
    final list = <PettyCashCashOut>[];
    try {
      for (final key in b.keys) {
        final o = PettyCashCashOut.tryParse(b.get(key));
        if (o != null) list.add(o);
      }
    } catch (_) {
      return const [];
    }
    list.sort((a, c) {
      final d = c.date.compareTo(a.date);
      return d != 0 ? d : c.createdAt.compareTo(a.createdAt);
    });
    return list;
  }

  Iterable<T> _values<T>(String name) {
    try {
      return Hive.isBoxOpen(name) ? Hive.box<T>(name).values : <T>[];
    } catch (_) {
      return <T>[];
    }
  }

  /// Director/Shareholder Funds entries, read straight from their box so this
  /// repository does not depend on the funds repository. Empty when the box is
  /// not open.
  List<FundEntry> _fundEntries() {
    try {
      if (!Hive.isBoxOpen(FinanceBoxes.fundsBox)) return const [];
      final out = <FundEntry>[];
      for (final v in Hive.box<dynamic>(FinanceBoxes.fundsBox).values) {
        final e = FundEntry.tryParse(v);
        if (e != null) out.add(e);
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  /// Loans received in Cash.
  List<FloatEntry> _cashLoansReceived() => [
        for (final l in _values<Loan>(FinanceBoxes.loansBox))
          if (l.voidedAt == null &&
              !l.isOpeningBalance &&
              isCashPayment(l.receivedInto))
            FloatEntry(date: l.dateReceived, amountMinor: toMinor(l.principal)),
      ];

  /// Assets bought and loan repayments made in Cash.
  List<FloatEntry> _cashAssetsAndRepayments() {
    final voidedLoans = {
      for (final l in _values<Loan>(FinanceBoxes.loansBox))
        if (l.voidedAt != null) l.id,
    };
    return [
      for (final a in _values<Asset>(FinanceBoxes.assetsBox))
        if (a.voidedAt == null &&
            !a.isOpeningBalance &&
            drawsOnPettyCash(a.paymentMethod))
          FloatEntry(date: a.purchaseDate, amountMinor: toMinor(a.cost)),
      for (final t
          in _values<LoanTransaction>(FinanceBoxes.loanTransactionsBox))
        if (t.voidedAt == null &&
            !voidedLoans.contains(t.loanId) &&
            drawsOnPettyCash(t.paymentMethod))
          FloatEntry(
              date: t.date,
              amountMinor:
                  toMinor(t.principalAmount) + toMinor(t.interestAmount)),
    ];
  }

  /// The float now (or up to [asOf]). Null when petty cash or expenses cannot
  /// be read on this device.
  int? balanceMinor({DateTime? asOf}) {
    if (box == null) return null;
    final expenses = ExpenseRepository.instance.box;
    if (expenses == null) return null;
    final fundEntries = _fundEntries();
    return floatBalanceMinor(
      topUps: [for (final t in all()) t.floatEntry],
      cashSales: cashSales(),
      cashOuts: [for (final o in allCashOuts()) o.floatEntry],
      otherCashIn: floatEntriesSince(autoSalesFrom, [
        ..._cashLoansReceived(),
        ...fundFloatEntries(fundEntries, moneyIn: true),
      ]),
      otherCashOut: floatEntriesSince(autoSalesFrom, [
        ..._cashAssetsAndRepayments(),
        ...cashSettlementEntries(),
        ...fundFloatEntries(fundEntries, moneyIn: false),
      ]),
      cashExpenses: [
        for (final e in expenses.values)
          if (drawsOnPettyCash(e.paidFrom))
            FloatEntry(
              date: e.date,
              amountMinor: toMinor(e.amount),
              voided: e.isVoided,
            ),
      ],
      asOf: asOf,
    );
  }
}
