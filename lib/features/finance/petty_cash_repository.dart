import 'package:hive/hive.dart';

import 'expense_repository.dart';
import 'expense_totals.dart';
import 'finance_boxes.dart';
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

/// Reads and writes petty cash top-ups. Uses only the `hive` package so it can
/// be tested directly. Rules enforced here, not only in the screens:
///  - amount above zero, rounded to 2 places
///  - the date cannot be in the future
///  - the source is Bank withdrawal, Cash sales or Other
///  - no edit and no delete; the only change allowed is voiding, with a reason
///
/// The float itself is never stored. It is worked out each time from the
/// top-ups and the expenses paid from Cash, so it can never drift.
class PettyCashRepository {
  PettyCashRepository._();
  static final PettyCashRepository instance = PettyCashRepository._();

  /// Ids of top-ups start with this (expenses are `exp_`, loan repayments
  /// `lt_`), so the import ledger can tell what a stored id points at.
  static const String idPrefix = 'pc_';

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
    try {
      await b.putAll({for (final t in built) t.id: t.toJsonString()});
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

  /// True while the top-up exists and is not voided.
  bool isLive(String id) {
    final t = byId(id);
    return t != null && !t.isVoided;
  }

  bool get hasStarted => pettyCashStarted([for (final t in all()) t.floatEntry]);

  /// The float now (or up to [asOf]). Null when petty cash or expenses cannot
  /// be read on this device.
  int? balanceMinor({DateTime? asOf}) {
    if (box == null) return null;
    final expenses = ExpenseRepository.instance.box;
    if (expenses == null) return null;
    return floatBalanceMinor(
      topUps: [for (final t in all()) t.floatEntry],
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
