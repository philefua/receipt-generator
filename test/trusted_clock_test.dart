import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:receipt_generator/features/coupons/trusted_clock.dart';
import 'package:receipt_generator/features/finance/backup_service.dart';

import 'coupon_test_support.dart';

void main() {
  group('TrustedClock.combine (pure)', () {
    final d = DateTime(2026, 11, 10, 15, 30);

    test('device date only', () {
      expect(TrustedClock.combine(device: d), DateTime(2026, 11, 10));
    });

    test('the latest of the three wins, as a whole day', () {
      expect(
        TrustedClock.combine(device: d, highWater: DateTime(2026, 11, 20)),
        DateTime(2026, 11, 20),
      );
      expect(
        TrustedClock.combine(
          device: d,
          newestRecord: DateTime(2026, 11, 25, 9),
        ),
        DateTime(2026, 11, 25),
      );
      expect(
        TrustedClock.combine(
          device: d,
          highWater: DateTime(2026, 11, 5),
          newestRecord: DateTime(2026, 11, 8),
        ),
        DateTime(2026, 11, 10),
      );
    });
  });

  group('TrustedClock with stored data', () {
    late Directory dir;
    final clock = TrustedClock.instance;

    setUp(() async => dir = await openCouponTestHive());
    tearDown(() async => closeCouponTestHive(dir));

    test('with no data it follows the device date', () {
      clock.deviceNow = () => DateTime(2026, 11, 10, 9);
      expect(clock.trustedToday(), DateTime(2026, 11, 10));
      expect(clock.highWater, isNull);
    });

    test('raise stores the date and never lowers it', () async {
      clock.deviceNow = () => DateTime(2026, 11, 20, 9);
      await clock.raise();
      expect(clock.highWater, DateTime(2026, 11, 20));

      clock.deviceNow = () => DateTime(2026, 11, 10, 9); // clock set back
      await clock.raise();
      expect(clock.highWater, DateTime(2026, 11, 20));
      expect(clock.trustedToday(), DateTime(2026, 11, 20));
      expect(clock.deviceDateIsBehind, isTrue);
    });

    test(
      'the high-water date lives in the meta box, which is not backed up',
      () async {
        clock.deviceNow = () => DateTime(2026, 11, 20, 9);
        await clock.raise();
        expect(
          Hive.box<String>(BackupService.metaBoxName)
              .get(TrustedClock.highWaterKey),
          '2026-11-20',
        );
        expect(
          BackupService.allBoxNames,
          isNot(contains(BackupService.metaBoxName)),
        );
      },
    );

    test('the newest receipt lifts the date above a clock set back', () async {
      await addSale(at: DateTime(2026, 11, 25, 10));
      clock.deviceNow = () => DateTime(2026, 11, 10, 9);
      expect(clock.newestRecordDate(), DateTime(2026, 11, 25, 10));
      expect(clock.trustedToday(), DateTime(2026, 11, 25));
    });

    test('a one-day difference is not flagged as behind', () async {
      clock.deviceNow = () => DateTime(2026, 11, 20, 9);
      await clock.raise();
      clock.deviceNow = () => DateTime(2026, 11, 19, 23);
      expect(clock.deviceDateIsBehind, isFalse);
    });

    test(
      'reset lowers the stored date to the device date and records when',
      () async {
        clock.deviceNow = () =>
            DateTime(2027, 3, 1, 9); // clock far too far ahead
        await clock.raise();
        expect(clock.trustedToday(), DateTime(2027, 3, 1));

        clock.deviceNow = () => DateTime(2026, 11, 20, 9);
        await clock.resetToDeviceDate();
        expect(clock.highWater, DateTime(2026, 11, 20));
        expect(clock.trustedToday(), DateTime(2026, 11, 20));
        expect(clock.lastResetAt, DateTime(2026, 11, 20, 9));
      },
    );

    test('trustedNow is never earlier than the trusted day', () async {
      clock.deviceNow = () => DateTime(2026, 11, 20, 9);
      await clock.raise();
      clock.deviceNow = () => DateTime(2026, 11, 10, 9);
      expect(clock.trustedNow(), DateTime(2026, 11, 20));
      clock.deviceNow = () => DateTime(2026, 11, 20, 14);
      expect(clock.trustedNow(), DateTime(2026, 11, 20, 14));
    });
  });
}
