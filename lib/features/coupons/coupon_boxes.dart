import 'package:flutter/foundation.dart';
import 'package:hive/hive.dart';

import 'models/coupon_batch.dart';
import 'models/coupon_code.dart';
import 'models/coupon_settings.dart';

/// The coupon boxes and their Hive typeIds.
///
/// typeIds: 15 CouponCode, 16 CouponBatch, 17 CouponSettings.
///
/// There is no redemptions box. A code is used when a receipt saved after the
/// coupon update carries it in its coupon reference, so used-state always
/// matches the receipt history (and a restored backup).
///
/// `FinanceBoxes` calls [registerAdapters] and [openAll] and lists
/// [allBoxNames] in its own list, so backup and restore pick these boxes up.
/// Opening never throws: a box that fails is listed in [failures] and the app
/// still launches.
class CouponBoxes {
  CouponBoxes._();

  static const String couponsBox = 'coupons_box';
  static const String batchesBox = 'coupon_batches_box';
  static const String settingsBox = 'coupon_settings_box';

  static const List<String> allBoxNames = <String>[
    couponsBox,
    batchesBox,
    settingsBox,
  ];

  /// The one settings record lives under this key.
  static const String _settingsKey = 'coupon_settings';

  /// Names of boxes (or adapters) that failed on this launch, with the reason.
  static final Map<String, String> failures = <String, String>{};

  static void registerAdapters() {
    _register<CouponCode>(15, CouponCodeAdapter());
    _register<CouponBatch>(16, CouponBatchAdapter());
    _register<CouponSettings>(17, CouponSettingsAdapter());
  }

  static void _register<T>(int typeId, TypeAdapter<T> adapter) {
    try {
      if (!Hive.isAdapterRegistered(typeId)) {
        Hive.registerAdapter<T>(adapter);
      }
    } catch (e) {
      failures['adapter_$typeId'] = e.toString();
      debugPrint('Coupon adapter $typeId failed to register: $e');
    }
  }

  /// Opens the three coupon boxes. Never throws.
  static Future<void> openAll() async {
    await _open<CouponCode>(couponsBox);
    await _open<CouponBatch>(batchesBox);
    await _open<CouponSettings>(settingsBox);
  }

  static Future<void> _open<T>(String name) async {
    try {
      if (!Hive.isBoxOpen(name)) {
        await Hive.openBox<T>(name);
      }
    } catch (e) {
      failures[name] = e.toString();
      debugPrint('Coupon box $name failed to open: $e');
    }
  }

  static Box<T>? _typed<T>(String name) {
    try {
      return Hive.isBoxOpen(name) ? Hive.box<T>(name) : null;
    } catch (_) {
      return null;
    }
  }

  /// Manager codes, keyed by code. Null when the box is not open.
  static Box<CouponCode>? get codes => _typed<CouponCode>(couponsBox);

  /// Batches, keyed by batch id. Null when the box is not open.
  static Box<CouponBatch>? get batches => _typed<CouponBatch>(batchesBox);

  /// The stored settings, or the defaults when nothing is stored yet (a new
  /// install, or a backup taken before the coupon update). Reading never
  /// writes anything.
  static CouponSettings get settings {
    final stored = _typed<CouponSettings>(settingsBox)?.get(_settingsKey);
    return stored ?? CouponSettings();
  }

  /// Saves the settings record. Returns false when the box is not available.
  static Future<bool> saveSettings(CouponSettings value) async {
    final box = _typed<CouponSettings>(settingsBox);
    if (box == null) return false;
    await box.put(_settingsKey, value);
    return true;
  }
}
