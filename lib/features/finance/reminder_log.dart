import 'package:hive/hive.dart';

import 'backup_service.dart';
import 'reminder_logic.dart';

/// Remembers, per customer WhatsApp number, when a reminder was last sent.
///
/// It lives in the small device-only backup meta box, so it never grows a
/// backup file and never needs a new database box. Reminders are opened in
/// WhatsApp, and the app cannot see whether the message was then sent, so the
/// date records when the reminder was opened.
class ReminderLog {
  ReminderLog._();

  static const String _prefix = 'reminder_at:';

  static Box<String>? get _meta => Hive.isBoxOpen(BackupService.metaBoxName)
      ? Hive.box<String>(BackupService.metaBoxName)
      : null;

  static DateTime? lastReminded(String phone) {
    final v = _meta?.get('$_prefix$phone');
    return v == null ? null : DateTime.tryParse(v);
  }

  static bool remindedToday(String phone, {DateTime? now}) {
    final last = lastReminded(phone);
    return last != null && ReminderLogic.sameDay(last, now ?? DateTime.now());
  }

  static Future<void> markReminded(String phone, {DateTime? at}) async {
    await BackupService.openMeta();
    await _meta?.put(
      '$_prefix$phone',
      (at ?? DateTime.now()).toIso8601String(),
    );
  }
}