import 'dart:convert';

import '../petty_cash_math.dart';

/// Cash put into the petty cash float. Plain data kept as one JSON text per
/// record in the petty cash box, so it needs no Hive adapter and no typeId
/// (the same way the statement importer keeps its rules).
///
/// Amount, date and source are final. A mistake is corrected by voiding (reason
/// required) and adding a new top-up. Nothing is edited and nothing is deleted.
class PettyCashTopUp {
  final String id;

  /// The day the cash went in (date only).
  final DateTime date;

  /// When the record was saved.
  final DateTime createdAt;

  /// Whole minor units (amount x 100).
  final int amountMinor;

  /// One of [PettyCashSource.all].
  final String source;
  final String note;

  /// Set when the top-up came from a bank statement import.
  final bool fromImport;

  final DateTime? voidedAt;
  final String? voidReason;

  const PettyCashTopUp({
    required this.id,
    required this.date,
    required this.createdAt,
    required this.amountMinor,
    required this.source,
    this.note = '',
    this.fromImport = false,
    this.voidedAt,
    this.voidReason,
  });

  bool get isVoided => voidedAt != null;
  double get amount => amountMinor / 100.0;

  PettyCashTopUp voided(DateTime at, String reason) => PettyCashTopUp(
        id: id,
        date: date,
        createdAt: createdAt,
        amountMinor: amountMinor,
        source: source,
        note: note,
        fromImport: fromImport,
        voidedAt: at,
        voidReason: reason,
      );

  FloatEntry get floatEntry =>
      FloatEntry(date: date, amountMinor: amountMinor, voided: isVoided);

  static String _dateText(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  String toJsonString() => jsonEncode({
        'id': id,
        'date': _dateText(date),
        'createdAt': createdAt.toIso8601String(),
        'amountMinor': amountMinor,
        'source': source,
        if (note.isNotEmpty) 'note': note,
        if (fromImport) 'fromImport': true,
        if (voidedAt != null) 'voidedAt': voidedAt!.toIso8601String(),
        if (voidReason != null) 'voidReason': voidReason,
      });

  /// Reads a stored top-up. Returns null for anything that is not one, so a
  /// damaged record is skipped instead of stopping a screen or a report.
  static PettyCashTopUp? tryParse(Object? stored) {
    if (stored is! String) return null;
    try {
      final j = jsonDecode(stored);
      if (j is! Map) return null;
      // A cash-out record shares the box but is not a top-up.
      if (j.containsKey('kind')) return null;
      final id = j['id'];
      final date = DateTime.tryParse('${j['date']}');
      final created = DateTime.tryParse('${j['createdAt']}');
      final minor = j['amountMinor'];
      final source = j['source'];
      if (id is! String || id.isEmpty) return null;
      if (date == null || created == null) return null;
      if (minor is! int || minor <= 0) return null;
      if (source is! String || source.isEmpty) return null;
      final voidedAt = j['voidedAt'];
      final reason = j['voidReason'];
      return PettyCashTopUp(
        id: id,
        date: DateTime(date.year, date.month, date.day),
        createdAt: created,
        amountMinor: minor,
        source: source,
        note: j['note'] is String ? j['note'] as String : '',
        fromImport: j['fromImport'] == true,
        voidedAt: voidedAt is String ? DateTime.tryParse(voidedAt) : null,
        voidReason: reason is String ? reason : null,
      );
    } catch (_) {
      return null;
    }
  }
}
