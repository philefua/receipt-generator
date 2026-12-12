/// How often the app backs itself up to Google Drive. The manager picks one.
enum AutoBackupFrequency { off, daily, every3Days, weekly, monthly }

extension AutoBackupFrequencyLabel on AutoBackupFrequency {
  String get label {
    switch (this) {
      case AutoBackupFrequency.off:
        return 'Off';
      case AutoBackupFrequency.daily:
        return 'Every day';
      case AutoBackupFrequency.every3Days:
        return 'Every 3 days';
      case AutoBackupFrequency.weekly:
        return 'Every week';
      case AutoBackupFrequency.monthly:
        return 'Every month';
    }
  }
}

/// Pure date rules for the automatic backup. No storage, no Google, so it can
/// be tested on its own. Whole calendar days are compared, so a shop that opens
/// at 7:30 every morning still gets its daily backup every morning.
class AutoBackupSchedule {
  AutoBackupSchedule._();

  static DateTime _dayOf(DateTime d) => DateTime(d.year, d.month, d.day);

  static DateTime _plusOneMonth(DateTime d) {
    // Days in next month: day 0 of the month after it. Keeps 31 Jan -> 28 Feb.
    final daysNext = DateTime(d.year, d.month + 2, 0).day;
    return DateTime(d.year, d.month + 1, d.day > daysNext ? daysNext : d.day);
  }

  /// The first calendar day a new backup is wanted after [last]. Null when off.
  static DateTime? dueDay(AutoBackupFrequency f, DateTime last) {
    final d = _dayOf(last);
    return switch (f) {
      AutoBackupFrequency.off => null,
      AutoBackupFrequency.daily => DateTime(d.year, d.month, d.day + 1),
      AutoBackupFrequency.every3Days => DateTime(d.year, d.month, d.day + 3),
      AutoBackupFrequency.weekly => DateTime(d.year, d.month, d.day + 7),
      AutoBackupFrequency.monthly => _plusOneMonth(d),
    };
  }

  static bool isDue(AutoBackupFrequency f, DateTime? last, DateTime now) {
    if (f == AutoBackupFrequency.off) return false;
    if (last == null) return true;
    // The device clock was moved back: do not wait for a date in the future.
    if (last.isAfter(now)) return true;
    return !_dayOf(now).isBefore(dueDay(f, last)!);
  }

  /// The day shown to the manager as "next backup". Today when already due.
  static DateTime? nextDue(AutoBackupFrequency f, DateTime? last, DateTime now) {
    if (f == AutoBackupFrequency.off) return null;
    final today = _dayOf(now);
    if (last == null || last.isAfter(now)) return today;
    final due = dueDay(f, last)!;
    return due.isBefore(today) ? today : due;
  }

  static AutoBackupFrequency parse(String? stored) {
    for (final f in AutoBackupFrequency.values) {
      if (f.name == stored) return f;
    }
    return AutoBackupFrequency.off;
  }
}