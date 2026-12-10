import 'dart:convert';

import '../petty_cash_math.dart';

/// Cash that left the petty cash float without being an expense: banked, taken
/// by the owner, or something else. Plain data kept as one JSON text per record
/// in the petty cash box (no Hive adapter, no typeId), told apart from a top-up
/// by its `kind` field.
///
/// Amount, date and reason are final. A mistake is corrected by voiding (reason
/// required) and adding a new entry. Nothing is edited and nothing is deleted.
/// An expense is never entered here: it goes on the Expenses page, so it
/// reaches the reports.
class PettyCashCashOut {
  static const String kind = 'out';

  final String id;

  /// The day the cash left (date only).
  final DateTime date;

  /// When the record was saved.
  final DateTime createdAt;

  /// Whole minor units (amount x 100).
  final int amountMinor;

  /// One of [CashOutReason.all].
  final String reason;
  final String note;

  /// For cash banked ([CashOutReason.banked]): the "paid from" option the cash
  /// went into (for example Bank transfer), so the Cashflow can show the
  /// banking as a move between two methods. Empty when not recorded.
  final String toMethod;

  /// Set when the cash-out came from a bank statement import (a credit marked
  /// as a cash deposit).
  final bool fromImport;

  final DateTime? voidedAt;
  final String? voidReason;

  const PettyCashCashOut({
    required this.id,
    required this.date,
    required this.createdAt,
    required this.amountMinor,
    required this.reason,
    this.note = '',
    this.toMethod = '',
    this.fromImport = false,
    this.voidedAt,
    this.voidReason,
  });

  bool get isVoided => voidedAt != null;
  double get amount => amountMinor / 100.0;

  PettyCashCashOut voided(DateTime at, String why) => PettyCashCashOut(
        id: id,
        date: date,
        createdAt: createdAt,
        amountMinor: amountMinor,
        reason: reason,
        note: note,
        toMethod: toMethod,
        fromImport: fromImport,
        voidedAt: at,
        voidReason: why,
      );

  FloatEntry get floatEntry =>
      FloatEntry(date: date, amountMinor: amountMinor, voided: isVoided);

  static String _dateText(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  String toJsonString() => jsonEncode({
        'kind': kind,
        'id': id,
        'date': _dateText(date),
        'createdAt': createdAt.toIso8601String(),
        'amountMinor': amountMinor,
        'reason': reason,
        if (note.isNotEmpty) 'note': note,
        if (toMethod.isNotEmpty) 'toMethod': toMethod,
        if (fromImport) 'fromImport': true,
        if (voidedAt != null) 'voidedAt': voidedAt!.toIso8601String(),
        if (voidReason != null) 'voidReason': voidReason,
      });

  /// Reads a stored cash-out. Returns null for anything that is not one, so a
  /// damaged record (or a top-up) is skipped instead of stopping a screen.
  static PettyCashCashOut? tryParse(Object? stored) {
    if (stored is! String) return null;
    try {
      final j = jsonDecode(stored);
      if (j is! Map) return null;
      if (j['kind'] != kind) return null;
      final id = j['id'];
      final date = DateTime.tryParse('${j['date']}');
      final created = DateTime.tryParse('${j['createdAt']}');
      final minor = j['amountMinor'];
      final reason = j['reason'];
      if (id is! String || id.isEmpty) return null;
      if (date == null || created == null) return null;
      if (minor is! int || minor <= 0) return null;
      if (reason is! String || reason.isEmpty) return null;
      final voidedAt = j['voidedAt'];
      final why = j['voidReason'];
      return PettyCashCashOut(
        id: id,
        date: DateTime(date.year, date.month, date.day),
        createdAt: created,
        amountMinor: minor,
        reason: reason,
        note: j['note'] is String ? j['note'] as String : '',
        toMethod: j['toMethod'] is String ? j['toMethod'] as String : '',
        fromImport: j['fromImport'] == true,
        voidedAt: voidedAt is String ? DateTime.tryParse(voidedAt) : null,
        voidReason: why is String ? why : null,
      );
    } catch (_) {
      return null;
    }
  }
}
