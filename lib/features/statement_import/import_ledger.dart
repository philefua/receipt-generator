import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:hive/hive.dart';

import '../finance/expense_repository.dart';
import '../finance/finance_boxes.dart';
import '../finance/funds_repository.dart';
import '../finance/loan_repository.dart';
import '../finance/petty_cash_repository.dart';
import 'import_batch.dart';
import 'models/parsed_txn.dart';

String _sha(String text) => sha256.convert(utf8.encode(text)).toString();

/// Remembers which statement rows were already posted as expenses, so the
/// same statement (or an overlapping one) is never posted twice.
///
/// Every posted row is stored under a fingerprint (a hash, so a key is always
/// plain ASCII and short, whatever the account is called) and, when the bank
/// printed a reference, under a second key made from the reference and the
/// amount. The value is the id of the record that was created, or several ids
/// joined by commas when one debit was split into several records (expenses
/// `exp_...` and a loan repayment `lt_...`). A cash withdrawal posted to
/// petty cash is a top-up `pc_...` and makes no expense. A bank credit marked
/// as a cash deposit is a banked cash-out `po_...` and makes no income. A
/// transfer to an owner the user classified is a Director/Shareholder Funds
/// entry `fnd_...` and makes no expense.
///
/// A row counts as "already posted" while at least one of its records still
/// exists and is not voided. Voiding all of them frees the statement row to
/// be imported again.
///
/// Lives in the `import_ledger_box` Hive box (no adapter), which is part of
/// every backup. Nothing here throws: a box that is not open simply finds
/// nothing and saves nothing.
class ImportLedger {
  ImportLedger({
    @visibleForTesting Box<dynamic>? box,
    @visibleForTesting bool Function(String recordId)? isLive,
  })  : _boxOverride = box,
        _isLive = isLive ?? _recordIsLive;

  final Box<dynamic>? _boxOverride;
  final bool Function(String recordId) _isLive;

  /// Ids of the loan repayments start with this.
  static const String loanRepaymentPrefix = 'lt_';

  static bool _recordIsLive(String id) {
    if (id.startsWith(PettyCashRepository.idPrefix) ||
        id.startsWith(PettyCashRepository.outIdPrefix)) {
      return PettyCashRepository.instance.isLive(id);
    }
    if (id.startsWith(loanRepaymentPrefix)) {
      final t = LoanRepository.instance.transactionBox?.get(id);
      return t != null && t.voidedAt == null;
    }
    if (id.startsWith(FundsRepository.idPrefix)) {
      final f = FundsRepository.instance.byId(id);
      return f != null && !f.isVoided;
    }
    final e = ExpenseRepository.instance.box?.get(id);
    return e != null && !e.isVoided;
  }

  /// Several record ids stored as one value.
  static String joinIds(Iterable<String> ids) => ids.join(',');

  static List<String> splitIds(String stored) => [
        for (final s in stored.split(','))
          if (s.trim().isNotEmpty) s.trim(),
      ];

  Box<dynamic>? get _box {
    if (_boxOverride != null) return _boxOverride;
    if (!Hive.isBoxOpen(FinanceBoxes.importLedgerBox)) return null;
    try {
      return Hive.box<dynamic>(FinanceBoxes.importLedgerBox);
    } catch (_) {
      return null;
    }
  }

  /// False when the ledger storage is not open on this device.
  bool get isAvailable => _box != null;

  /// The key a row is stored under. Built from the account, the time to the
  /// second, the signed amount, the cleaned-up description and the running
  /// balance (see [ParsedTxn.fingerprintSource]).
  static String fingerprintKey(String accountKey, ParsedTxn t) =>
      'fp:${_sha(t.fingerprintSource(accountKey))}';

  /// The second key, or null when the bank printed no reference. The amount
  /// is part of it because some banks print one reference on a transfer and
  /// on the fee rows that belong to it.
  static String? referenceKey(String accountKey, ParsedTxn t) {
    final ref = t.bankRef?.trim();
    if (ref == null || ref.isEmpty) return null;
    final amount = t.signedAmount.toStringAsFixed(2);
    return 'ref:${_sha('$accountKey|$ref|$amount')}';
  }

  static List<String> keysFor(String accountKey, ParsedTxn t) {
    final ref = referenceKey(accountKey, t);
    return [fingerprintKey(accountKey, t), if (ref != null) ref];
  }

  /// The [ParsedTxn.index] of every transaction in [txns] that was posted
  /// before and whose expense is still there and not voided.
  Set<int> postedIndexes(String accountKey, Iterable<ParsedTxn> txns) {
    final box = _box;
    final found = <int>{};
    if (box == null) return found;
    try {
      for (final t in txns) {
        for (final key in keysFor(accountKey, t)) {
          final id = box.get(key);
          if (id is String && splitIds(id).any(_isLive)) {
            found.add(t.index);
            break;
          }
        }
      }
    } catch (_) {
      // Storage that cannot be read finds nothing rather than stopping the
      // review.
      return <int>{};
    }
    return found;
  }

  /// Remembers that each transaction was posted as the expense it is paired
  /// with. Returns false when this could not be saved on this device.
  Future<bool> record(
    String accountKey,
    List<MapEntry<ParsedTxn, String>> entries,
  ) async {
    final box = _box;
    if (box == null) return false;
    final data = <String, String>{};
    for (final e in entries) {
      for (final key in keysFor(accountKey, e.key)) {
        data[key] = e.value;
      }
    }
    if (data.isEmpty) return true;
    try {
      await box.putAll(data);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Every import that was posted, newest first. Damaged records are skipped.
  List<ImportBatch> batches() {
    final box = _box;
    if (box == null) return const [];
    final list = <ImportBatch>[];
    try {
      for (final key in box.keys) {
        if (key is! String || !key.startsWith(importBatchKeyPrefix)) continue;
        final b = ImportBatch.tryParse(box.get(key));
        if (b != null) list.add(b);
      }
    } catch (_) {
      return const [];
    }
    list.sort((a, b) => b.postedAt.compareTo(a.postedAt));
    return list;
  }

  /// Keeps a record of a posted import so it can be undone later. Returns
  /// false when this could not be saved on this device.
  Future<bool> recordBatch(ImportBatch batch) async {
    final box = _box;
    if (box == null) return false;
    try {
      await box.put(batch.storageKey, batch.toJsonString());
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Marks an import as undone. Returns false when that could not be saved.
  Future<bool> markBatchUndone(String batchId, DateTime at) async {
    final box = _box;
    if (box == null) return false;
    try {
      final key = '$importBatchKeyPrefix$batchId';
      final b = ImportBatch.tryParse(box.get(key));
      if (b == null) return false;
      await box.put(key, b.markUndone(at).toJsonString());
      return true;
    } catch (_) {
      return false;
    }
  }

  String _paidFromKey(String accountKey) => 'paidfrom:${_sha(accountKey)}';

  /// The "paid from" choice last used for this account, if any.
  String? lastPaidFrom(String accountKey) {
    try {
      final v = _box?.get(_paidFromKey(accountKey));
      return v is String && v.isNotEmpty ? v : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> rememberPaidFrom(String accountKey, String paidFrom) async {
    final box = _box;
    if (box == null) return;
    try {
      await box.put(_paidFromKey(accountKey), paidFrom);
    } catch (_) {
      // Only a convenience; posting has already succeeded.
    }
  }

  /// Keys of expenses the manager said are not owner payments, so the review
  /// of past entries stops listing them.
  static const String reviewDismissPrefix = 'pastreview:';

  /// The ids of expenses dismissed from the review of past owner payments.
  Set<String> dismissedReviews() {
    final box = _box;
    if (box == null) return <String>{};
    try {
      return {
        for (final k in box.keys)
          if (k is String && k.startsWith(reviewDismissPrefix))
            k.substring(reviewDismissPrefix.length),
      };
    } catch (_) {
      return <String>{};
    }
  }

  /// Marks an expense as "not an owner payment". Returns false when this could
  /// not be saved on this device.
  Future<bool> dismissReview(String expenseId) async {
    final box = _box;
    if (box == null) return false;
    try {
      await box.put('$reviewDismissPrefix$expenseId', true);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Brings every dismissed expense back into the review.
  Future<bool> clearReviewDismissals() async {
    final box = _box;
    if (box == null) return false;
    try {
      final keys = [
        for (final k in box.keys)
          if (k is String && k.startsWith(reviewDismissPrefix)) k,
      ];
      await box.deleteAll(keys);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// After an expense is reclassified, points the statement rows that made it
  /// at the new record, so the same statement row cannot be posted again as a
  /// second expense. Returns how many keys were changed.
  Future<int> replaceRecordId(String oldId, String newId) async {
    final box = _box;
    if (box == null) return 0;
    try {
      final changes = <String, String>{};
      for (final k in box.keys) {
        if (k is! String || !(k.startsWith('fp:') || k.startsWith('ref:'))) {
          continue;
        }
        final v = box.get(k);
        if (v is! String) continue;
        final ids = splitIds(v);
        if (!ids.contains(oldId)) continue;
        changes[k] = joinIds([for (final id in ids) id == oldId ? newId : id]);
      }
      if (changes.isNotEmpty) await box.putAll(changes);
      return changes.length;
    } catch (_) {
      return 0;
    }
  }
}
