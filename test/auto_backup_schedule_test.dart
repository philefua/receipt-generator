import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_generator/features/finance/auto_backup_schedule.dart';

void main() {
  const d = DateTime.new;

  test('off is never due and has no next date', () {
    expect(AutoBackupSchedule.isDue(AutoBackupFrequency.off, null, d(2026, 12, 12)),
        isFalse);
    expect(
        AutoBackupSchedule.nextDue(AutoBackupFrequency.off, null, d(2026, 12, 12)),
        isNull);
  });

  test('never backed up: due at once for every schedule', () {
    for (final f in AutoBackupFrequency.values) {
      if (f == AutoBackupFrequency.off) continue;
      expect(AutoBackupSchedule.isDue(f, null, d(2026, 12, 12)), isTrue);
    }
  });

  test('daily: due the next calendar day, whatever the hour', () {
    const f = AutoBackupFrequency.daily;
    final last = d(2026, 12, 12, 20, 0);
    expect(AutoBackupSchedule.isDue(f, last, d(2026, 12, 12, 23, 59)), isFalse);
    expect(AutoBackupSchedule.isDue(f, last, d(2026, 12, 13, 7, 30)), isTrue);
  });

  test('every 3 days: due on the third day, not before', () {
    const f = AutoBackupFrequency.every3Days;
    final last = d(2026, 12, 12, 9, 0);
    expect(AutoBackupSchedule.isDue(f, last, d(2026, 12, 14, 18, 0)), isFalse);
    expect(AutoBackupSchedule.isDue(f, last, d(2026, 12, 15, 6, 0)), isTrue);
    expect(AutoBackupSchedule.isDue(f, last, d(2026, 12, 20)), isTrue);
  });

  test('weekly: due after 7 days', () {
    const f = AutoBackupFrequency.weekly;
    final last = d(2026, 12, 12, 9, 0);
    expect(AutoBackupSchedule.isDue(f, last, d(2026, 12, 18, 23, 0)), isFalse);
    expect(AutoBackupSchedule.isDue(f, last, d(2026, 12, 19, 0, 1)), isTrue);
  });

  test('monthly: same day next month, short months clamp to month end', () {
    const f = AutoBackupFrequency.monthly;
    expect(AutoBackupSchedule.isDue(f, d(2026, 12, 15), d(2027, 1, 14)), isFalse);
    expect(AutoBackupSchedule.isDue(f, d(2026, 12, 15), d(2027, 1, 15)), isTrue);
    expect(AutoBackupSchedule.dueDay(f, d(2027, 1, 31)), d(2027, 2, 28));
    expect(AutoBackupSchedule.dueDay(f, d(2026, 12, 31)), d(2027, 1, 31));
    expect(AutoBackupSchedule.dueDay(f, d(2028, 1, 31)), d(2028, 2, 29));
  });

  test('a last backup dated in the future (clock moved back) counts as due', () {
    expect(
        AutoBackupSchedule.isDue(
            AutoBackupFrequency.weekly, d(2027, 3, 1), d(2026, 12, 12)),
        isTrue);
  });

  test('next due date is today when overdue, else the due day', () {
    const f = AutoBackupFrequency.weekly;
    final last = d(2026, 12, 1, 10, 0);
    expect(AutoBackupSchedule.nextDue(f, last, d(2026, 12, 12, 8, 0)),
        d(2026, 12, 12));
    expect(AutoBackupSchedule.nextDue(f, d(2026, 12, 10, 10), d(2026, 12, 12)),
        d(2026, 12, 17));
  });

  test('parse falls back to off for anything unknown', () {
    expect(AutoBackupSchedule.parse('weekly'), AutoBackupFrequency.weekly);
    expect(AutoBackupSchedule.parse('every3Days'), AutoBackupFrequency.every3Days);
    expect(AutoBackupSchedule.parse(null), AutoBackupFrequency.off);
    expect(AutoBackupSchedule.parse('nonsense'), AutoBackupFrequency.off);
  });
}