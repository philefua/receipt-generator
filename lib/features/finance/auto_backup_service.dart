import 'package:hive/hive.dart';

import '../../services/google_drive_service.dart';
import 'auto_backup_schedule.dart';
import 'backup_service.dart';

/// Backs the whole app up to Google Drive on the schedule the manager chose.
///
/// The choice and the result of the last attempt live in the small backup
/// meta box (device-only, never part of a backup file). Nothing happens while
/// the schedule is Off. A backup runs only while the app is open: Android does
/// not let an app wake itself up, so a due backup runs the next time the app is
/// opened or comes back to the front, and once an hour while it stays open.
class AutoBackupService {
  AutoBackupService._();

  static const String _kFrequency = 'auto_backup_frequency';
  static const String _kLastOkAt = 'auto_backup_last_ok_at';
  static const String _kLastTryAt = 'auto_backup_last_try_at';
  static const String _kLastTryOk = 'auto_backup_last_try_ok';
  static const String _kLastMessage = 'auto_backup_last_message';

  /// After a failed attempt, wait this long before trying again on its own.
  static const Duration _retryAfterFailure = Duration(minutes: 30);

  static bool _running = false;

  static Box<String>? get _meta => Hive.isBoxOpen(BackupService.metaBoxName)
      ? Hive.box<String>(BackupService.metaBoxName)
      : null;

  static AutoBackupFrequency get frequency =>
      AutoBackupSchedule.parse(_meta?.get(_kFrequency));

  static Future<void> setFrequency(AutoBackupFrequency f) async {
    await BackupService.openMeta();
    await _meta?.put(_kFrequency, f.name);
  }

  static DateTime? _readTime(String key) {
    final v = _meta?.get(key);
    return v == null ? null : DateTime.tryParse(v);
  }

  /// When the last automatic (or schedule-triggered) upload succeeded.
  static DateTime? get lastSuccessAt => _readTime(_kLastOkAt);

  static DateTime? get lastAttemptAt => _readTime(_kLastTryAt);

  static bool get lastAttemptOk => _meta?.get(_kLastTryOk) == 'true';

  static String get lastMessage => _meta?.get(_kLastMessage) ?? '';

  static bool isDueNow({DateTime? now}) => AutoBackupSchedule.isDue(
      frequency, lastSuccessAt, now ?? DateTime.now());

  static DateTime? nextDueDay({DateTime? now}) => AutoBackupSchedule.nextDue(
      frequency, lastSuccessAt, now ?? DateTime.now());

  static Future<void> _record(bool ok, String message) async {
    await BackupService.openMeta();
    final m = _meta;
    if (m == null) return;
    final stamp = DateTime.now().toIso8601String();
    await m.put(_kLastTryAt, stamp);
    await m.put(_kLastTryOk, ok ? 'true' : 'false');
    await m.put(_kLastMessage, message);
    if (ok) await m.put(_kLastOkAt, stamp);
  }

  /// Runs a backup only if the schedule says one is due. Never throws.
  static Future<void> runIfDue({DateTime? now}) async {
    if (_running) return;
    final t = now ?? DateTime.now();
    if (!isDueNow(now: t)) return;
    final tried = lastAttemptAt;
    if (tried != null &&
        !lastAttemptOk &&
        !tried.isAfter(t) &&
        t.difference(tried) < _retryAfterFailure) {
      return;
    }
    await runNow();
  }

  /// Makes the backup file and uploads it. True when it reached Drive.
  /// Never throws; the reason for a failure is kept in [lastMessage].
  static Future<bool> runNow() async {
    if (_running) return false;
    _running = true;
    try {
      final drive = GoogleDriveService.instance;
      if (!drive.isSignedIn) {
        await drive.trySilentSignIn();
      }
      if (!drive.isSignedIn) {
        await _record(
            false,
            'Google Drive is not connected, or the connection expired. '
            'Connect your Google account again.');
        return false;
      }
      final result = await BackupService.createBackup();
      final bytes = await result.file.readAsBytes();
      final up = await drive.uploadBackupFile(
        bytes: bytes,
        fileName: result.fileName,
      );
      if (!up.success) {
        await _record(false, up.message);
        return false;
      }
      await BackupService.recordBackupCreated();
      await _record(true, 'Uploaded ${result.fileName}');
      return true;
    } catch (e) {
      try {
        await _record(false, 'Backup failed: $e');
      } catch (_) {}
      return false;
    } finally {
      _running = false;
    }
  }
}