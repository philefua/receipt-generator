import 'package:flutter/foundation.dart';
import 'package:hive/hive.dart';

import '../../models/receipt.dart';
import '../finance/backup_service.dart';
import '../finance/finance_boxes.dart';
import '../finance/models/receipt_link.dart';
import 'coupon_boxes.dart';

/// The single source of "today" for coupon expiry.
///
/// [trustedToday] is the latest of three dates, so setting the tablet's clock
/// back, or restoring an older backup, cannot make an expired coupon valid
/// again:
///   1. the device's local date,
///   2. a stored high-water date that only ever moves forward,
///   3. the newest date found in the data (newest receipt, newest coupon
///      batch, newest balance link or write-off).
///
/// Convention (same as the report engine): local whole days, expiry at the
/// end of the local day.
///
/// The high-water date lives in `backup_meta_box`, which is NOT part of a
/// backup, so a restore never rolls it back. Nothing else in the coupon code
/// reads the device clock.
class TrustedClock {
  TrustedClock._();
  static final TrustedClock instance = TrustedClock._();

  static const String highWaterKey = 'trusted_date_high_water';
  static const String resetAtKey = 'trusted_date_reset_at';
  static const String _receiptsBoxName = 'receipts_box';

  /// The device clock. Tests replace it.
  @visibleForTesting
  DateTime Function() deviceNow = DateTime.now;

  /// Used as well as the stored value, so the date still holds if the meta
  /// box is not open.
  DateTime? _memoryHighWater;

  /// The calendar day of [d], at local midnight.
  static DateTime dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

  /// The latest of the three dates, as a whole day. Pure.
  static DateTime combine({
    required DateTime device,
    DateTime? highWater,
    DateTime? newestRecord,
  }) {
    var best = dateOnly(device);
    if (highWater != null && dateOnly(highWater).isAfter(best)) {
      best = dateOnly(highWater);
    }
    if (newestRecord != null && dateOnly(newestRecord).isAfter(best)) {
      best = dateOnly(newestRecord);
    }
    return best;
  }

  static String _iso(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  static int _daysBetween(DateTime from, DateTime to) => DateTime.utc(
    to.year,
    to.month,
    to.day,
  ).difference(DateTime.utc(from.year, from.month, from.day)).inDays;

  Box<String>? get _meta {
    try {
      return Hive.isBoxOpen(BackupService.metaBoxName)
          ? Hive.box<String>(BackupService.metaBoxName)
          : null;
    } catch (_) {
      return null;
    }
  }

  String? _readMeta(String key) {
    try {
      return _meta?.get(key);
    } catch (_) {
      return null;
    }
  }

  Future<void> _writeMeta(String key, String value) async {
    try {
      await _meta?.put(key, value);
    } catch (e) {
      debugPrint('Trusted date could not be saved: $e');
    }
  }

  /// The stored high-water date, or null if none has been recorded yet.
  DateTime? get highWater {
    final raw = _readMeta(highWaterKey);
    final stored = raw == null ? null : DateTime.tryParse(raw);
    final memory = _memoryHighWater;
    if (stored == null) return memory;
    final day = dateOnly(stored);
    if (memory != null && memory.isAfter(day)) return memory;
    return day;
  }

  /// When the manager last used "Reset date check", if ever.
  DateTime? get lastResetAt {
    final raw = _readMeta(resetAtKey);
    return raw == null ? null : DateTime.tryParse(raw);
  }

  /// The newest date found in the data: receipts, coupon batches, balance
  /// links and write-offs. Null when there is no data. The boxes are in
  /// memory, so this is cheap.
  DateTime? newestRecordDate() {
    final dates = <DateTime>[];
    try {
      if (Hive.isBoxOpen(_receiptsBoxName)) {
        for (final r in Hive.box<Receipt>(_receiptsBoxName).values) {
          dates.add(r.issuedAt);
        }
      }
    } catch (_) {
      // Receipts not readable as typed records: skip this source.
    }
    try {
      final batches = CouponBoxes.batches;
      if (batches != null) {
        for (final b in batches.values) {
          dates.add(b.createdAt);
        }
      }
    } catch (_) {
      // Batches not readable: skip this source.
    }
    try {
      if (Hive.isBoxOpen(FinanceBoxes.receiptLinksBox)) {
        for (final l in Hive.box<ReceiptLink>(
          FinanceBoxes.receiptLinksBox,
        ).values) {
          dates.add(l.createdAt);
          final voided = l.voidedAt;
          if (voided != null) dates.add(voided);
        }
      }
    } catch (_) {
      // Links not readable as typed records: skip this source.
    }
    if (dates.isEmpty) return null;
    return dates.reduce((a, b) => a.isAfter(b) ? a : b);
  }

  /// The date every coupon expiry is judged against.
  DateTime trustedToday() => combine(
    device: deviceNow(),
    highWater: highWater,
    newestRecord: newestRecordDate(),
  );

  /// A date-time stamp for new coupon records. It is the device time, but
  /// never earlier than the start of [trustedToday].
  DateTime trustedNow() {
    final device = deviceNow();
    final today = trustedToday();
    return dateOnly(device).isBefore(today) ? today : device;
  }

  /// Raises the high-water date to the device date if that is later. Never
  /// lowers it and never throws. Call it on app launch, on resume, on every
  /// receipt save, on every coupon validation and when a batch is generated.
  /// Returns [trustedToday].
  Future<DateTime> raise() async {
    try {
      final device = dateOnly(deviceNow());
      final stored = highWater;
      if (stored == null || device.isAfter(stored)) {
        _memoryHighWater = device;
        await _writeMeta(highWaterKey, _iso(device));
      }
    } catch (e) {
      debugPrint('Trusted date could not be raised: $e');
    }
    return trustedToday();
  }

  /// Manager-only "Reset date check": sets the high-water date to the device
  /// date, even if that lowers it, and records when it happened. The newest
  /// date in the data still counts, so this cannot go below it.
  Future<void> resetToDeviceDate() async {
    final device = deviceNow();
    final day = dateOnly(device);
    _memoryHighWater = day;
    await _writeMeta(highWaterKey, _iso(day));
    await _writeMeta(resetAtKey, device.toIso8601String());
  }

  /// True when the device date is more than one day earlier than
  /// [trustedToday]. Phase 3 and later screens show a notice for this.
  bool get deviceDateIsBehind => _daysBetween(deviceNow(), trustedToday()) > 1;

  /// Puts the clock back to its starting state. Tests only.
  @visibleForTesting
  void resetForTest() {
    deviceNow = DateTime.now;
    _memoryHighWater = null;
  }
}
