import 'dart:convert';

/// The date the return of allotment for one allotment was filed with the CAC.
///
/// Fund entries are never edited, so the filing date is a separate small
/// record kept in the owner funds box (and so in the backup) under its own key.
/// [FundEntry.tryParse] skips it because it has no `kind`.
class CacFiling {
  CacFiling._();

  static const String keyPrefix = 'cac_';
  static const String recordType = 'cac_filing';

  static String keyFor(String allotmentId) => '$keyPrefix$allotmentId';

  static String encode(
          {required String allotmentId,
          required DateTime filedOn,
          required DateTime recordedAt}) =>
      jsonEncode({
        'record': recordType,
        'allotmentId': allotmentId,
        'filedOn': _ymd(filedOn),
        'recordedAt': recordedAt.toIso8601String(),
      });

  static String _ymd(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  /// The allotment id and filing date in a stored record, or null when [stored]
  /// is anything else (an entry, damaged text, nothing).
  static ({String allotmentId, DateTime filedOn})? tryParse(Object? stored) {
    if (stored is! String) return null;
    try {
      final j = jsonDecode(stored);
      if (j is! Map || j['record'] != recordType) return null;
      final id = j['allotmentId'];
      final on = DateTime.tryParse('${j['filedOn']}');
      if (id is! String || id.isEmpty || on == null) return null;
      return (
        allotmentId: id,
        filedOn: DateTime(on.year, on.month, on.day),
      );
    } catch (_) {
      return null;
    }
  }
}
