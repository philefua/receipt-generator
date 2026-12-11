import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:receipt_generator/features/coupons/coupon_boxes.dart';
import 'package:receipt_generator/features/coupons/coupon_service.dart';
import 'package:receipt_generator/features/coupons/models/coupon_settings.dart';
import 'package:receipt_generator/features/finance/backup_service.dart';
import 'package:receipt_generator/features/finance/finance_boxes.dart';

import 'coupon_test_support.dart';

void main() {
  late Directory dir;
  setUp(() async => dir = await openCouponTestHive());
  tearDown(() async => closeCouponTestHive(dir));

  test('the coupon boxes are in the backup list, once each, with labels', () {
    for (final name in CouponBoxes.allBoxNames) {
      expect(FinanceBoxes.allBoxNames.where((n) => n == name), hasLength(1));
      expect(BackupService.allBoxNames.where((n) => n == name), hasLength(1));
      expect(BackupService.labelFor(name), isNot(name));
    }
    expect(BackupService.allBoxNames, isNot(contains('backup_meta_box')));
  });

  test('typed coupon boxes are readable by the backup counts', () async {
    await CouponService().generateBatch(quantity: 3, percent: 5);
    await CouponBoxes.saveSettings(CouponSettings(couponValidityDays: 30));
    final counts = BackupService.currentCounts();
    expect(counts[CouponBoxes.couponsBox], 3);
    expect(counts[CouponBoxes.batchesBox], 1);
    expect(counts[CouponBoxes.settingsBox], 1);
  });

  test('coupon boxes opened without data give defaults and no failures', () {
    expect(CouponBoxes.failures, isEmpty);
    expect(
      FinanceBoxes.failures.keys.where((k) => k.contains('coupon')),
      isEmpty,
    );
    final s = CouponBoxes.settings;
    expect(s.receiptCouponPercent, 5);
    expect(s.couponPrefix, 'CPN');
    expect(s.couponValidityDays, 21);
    expect(Hive.box<CouponSettings>(CouponBoxes.settingsBox).isEmpty, isTrue);
  });
}
