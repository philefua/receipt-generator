import 'dart:convert';

/// Key prefix of a batch record in the import history box.
const String importBatchKeyPrefix = 'batch:';

/// One statement import that was posted, kept so the whole import can be
/// undone later. Plain data: no storage and no Flutter in here.
class ImportBatch {
  final String id;
  final DateTime postedAt;
  final String fileName;
  final String accountKey;

  /// Ids of the expenses this import saved.
  final List<String> expenseIds;

  /// Ids of the loan repayments this import saved (empty for older imports).
  final List<String> loanRepaymentIds;

  /// Ids of the petty cash top-ups this import saved, from rows marked as a
  /// cash withdrawal (empty for older imports).
  final List<String> pettyCashIds;

  /// Ids of the banked cash-outs this import saved, from credits marked as a
  /// cash deposit (empty for older imports).
  final List<String> cashOutIds;

  /// Ids of the Director/Shareholder Funds entries this import saved, from
  /// transfers to an owner the user classified (empty for older imports).
  final List<String> fundEntryIds;
  final double total;

  /// Set once the import was undone (its expenses voided).
  final DateTime? undoneAt;

  const ImportBatch({
    required this.id,
    required this.postedAt,
    required this.fileName,
    required this.accountKey,
    required this.expenseIds,
    this.loanRepaymentIds = const [],
    this.pettyCashIds = const [],
    this.cashOutIds = const [],
    this.fundEntryIds = const [],
    required this.total,
    this.undoneAt,
  });

  bool get undone => undoneAt != null;

  String get storageKey => '$importBatchKeyPrefix$id';

  ImportBatch markUndone(DateTime at) => ImportBatch(
        id: id,
        postedAt: postedAt,
        fileName: fileName,
        accountKey: accountKey,
        expenseIds: expenseIds,
        loanRepaymentIds: loanRepaymentIds,
        pettyCashIds: pettyCashIds,
        cashOutIds: cashOutIds,
        fundEntryIds: fundEntryIds,
        total: total,
        undoneAt: at,
      );

  String toJsonString() => jsonEncode({
        'id': id,
        'postedAt': postedAt.toIso8601String(),
        'fileName': fileName,
        'accountKey': accountKey,
        'expenseIds': expenseIds,
        if (loanRepaymentIds.isNotEmpty) 'loanRepaymentIds': loanRepaymentIds,
        if (pettyCashIds.isNotEmpty) 'pettyCashIds': pettyCashIds,
        if (cashOutIds.isNotEmpty) 'cashOutIds': cashOutIds,
        if (fundEntryIds.isNotEmpty) 'fundEntryIds': fundEntryIds,
        'total': total,
        if (undoneAt != null) 'undoneAt': undoneAt!.toIso8601String(),
      });

  /// Reads a stored batch. Returns null for anything that is not one, so a
  /// damaged record is skipped instead of stopping the screen.
  static ImportBatch? tryParse(Object? stored) {
    if (stored is! String) return null;
    try {
      final j = jsonDecode(stored);
      if (j is! Map) return null;
      final id = j['id'];
      final at = DateTime.tryParse('${j['postedAt']}');
      final ids = j['expenseIds'];
      final total = j['total'];
      if (id is! String || id.isEmpty || at == null) return null;
      if (ids is! List || total is! num) return null;
      final repayIds = j['loanRepaymentIds'];
      final pettyIds = j['pettyCashIds'];
      final outIds = j['cashOutIds'];
      final fundIds = j['fundEntryIds'];
      final undone = j['undoneAt'];
      return ImportBatch(
        id: id,
        postedAt: at,
        fileName: j['fileName'] is String ? j['fileName'] as String : 'Statement',
        accountKey: j['accountKey'] is String ? j['accountKey'] as String : '',
        expenseIds: [
          for (final e in ids)
            if (e is String) e,
        ],
        loanRepaymentIds: [
          if (repayIds is List)
            for (final e in repayIds)
              if (e is String) e,
        ],
        pettyCashIds: [
          if (pettyIds is List)
            for (final e in pettyIds)
              if (e is String) e,
        ],
        cashOutIds: [
          if (outIds is List)
            for (final e in outIds)
              if (e is String) e,
        ],
        fundEntryIds: [
          if (fundIds is List)
            for (final e in fundIds)
              if (e is String) e,
        ],
        total: total.toDouble(),
        undoneAt: undone is String ? DateTime.tryParse(undone) : null,
      );
    } catch (_) {
      return null;
    }
  }
}
