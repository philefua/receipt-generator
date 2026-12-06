import 'dart:convert';

import 'date_text.dart';

/// The legal form of the business. Kept as text so no Hive adapter is needed.
class BusinessType {
  BusinessType._();

  static const String unset = 'unset';
  static const String sole = 'sole';
  static const String partnership = 'partnership';
  static const String limited = 'limited';

  static const List<String> choices = [sole, partnership, limited];

  static bool isValid(String t) => choices.contains(t);

  static String label(String t) {
    switch (t) {
      case sole:
        return 'Sole Proprietorship';
      case partnership:
        return 'Partnership';
      case limited:
        return 'Limited Company';
      default:
        return 'Not set';
    }
  }

  /// The name of the owner-funds screen for this type (built in Phase 2).
  static String fundsTitle(String t) {
    switch (t) {
      case sole:
        return 'Owner Funds';
      case partnership:
        return 'Partner Funds';
      case limited:
        return 'Director/Shareholder Funds';
      default:
        return 'Owner Funds';
    }
  }
}

/// One earlier business type, kept when the type is changed.
class BusinessTypeChange {
  final String type;
  final DateTime? effectiveDate;
  final DateTime changedAt;

  const BusinessTypeChange({
    required this.type,
    required this.effectiveDate,
    required this.changedAt,
  });

  Map<String, dynamic> toMap() => {
        'type': type,
        if (effectiveDate != null) 'effectiveDate': ymd(effectiveDate!),
        'changedAt': changedAt.toIso8601String(),
      };

  static BusinessTypeChange? fromMap(Object? m) {
    if (m is! Map) return null;
    final t = m['type'];
    final changed = DateTime.tryParse('${m['changedAt']}');
    if (t is! String || !BusinessType.isValid(t) || changed == null) {
      return null;
    }
    return BusinessTypeChange(
      type: t,
      effectiveDate: parseYmd(m['effectiveDate']),
      changedAt: changed,
    );
  }
}

/// The business type setting. One JSON text record in the business profile box.
class BusinessProfile {
  static const String recordKey = 'profile';

  /// One of [BusinessType.choices], or [BusinessType.unset].
  final String type;

  /// The day the current type takes effect.
  final DateTime? effectiveDate;

  /// Year-end day and month as in the accounts filed with the CAC annual
  /// return. 0 when not set.
  final int yearEndDay;
  final int yearEndMonth;

  /// Limited company only: whether deposit for shares sits in liabilities
  /// (true) or equity (false). The accountant decides.
  final bool depositForSharesAsLiability;

  /// Earlier types, oldest first.
  final List<BusinessTypeChange> history;

  const BusinessProfile({
    this.type = BusinessType.unset,
    this.effectiveDate,
    this.yearEndDay = 0,
    this.yearEndMonth = 0,
    this.depositForSharesAsLiability = false,
    this.history = const [],
  });

  static const BusinessProfile empty = BusinessProfile();

  bool get hasType => BusinessType.isValid(type);

  bool get hasYearEnd => yearEndMonth >= 1 && yearEndMonth <= 12 && yearEndDay >= 1;

  /// The month after the year-end month, or 0 when no year end is set.
  int get financialYearStartMonth => hasYearEnd ? (yearEndMonth % 12) + 1 : 0;

  String toJsonString() => jsonEncode({
        'type': type,
        if (effectiveDate != null) 'effectiveDate': ymd(effectiveDate!),
        'yearEndDay': yearEndDay,
        'yearEndMonth': yearEndMonth,
        'depositForSharesAsLiability': depositForSharesAsLiability,
        'history': [for (final h in history) h.toMap()],
      });

  /// Reads a stored profile. Returns null for anything that is not one.
  static BusinessProfile? tryParse(Object? stored) {
    if (stored is! String) return null;
    try {
      final j = jsonDecode(stored);
      if (j is! Map) return null;
      final type = j['type'];
      if (type is! String ||
          (type != BusinessType.unset && !BusinessType.isValid(type))) {
        return null;
      }
      final day = j['yearEndDay'];
      final month = j['yearEndMonth'];
      if (day is! int || month is! int) return null;
      final rawHistory = j['history'];
      final history = <BusinessTypeChange>[];
      if (rawHistory is List) {
        for (final h in rawHistory) {
          final c = BusinessTypeChange.fromMap(h);
          if (c == null) return null;
          history.add(c);
        }
      }
      return BusinessProfile(
        type: type,
        effectiveDate: parseYmd(j['effectiveDate']),
        yearEndDay: day,
        yearEndMonth: month,
        depositForSharesAsLiability: j['depositForSharesAsLiability'] == true,
        history: history,
      );
    } catch (_) {
      return null;
    }
  }
}
