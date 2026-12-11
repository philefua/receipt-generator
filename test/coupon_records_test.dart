import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_generator/features/coupons/coupon_admin.dart';
import 'package:receipt_generator/features/coupons/coupon_records.dart';
import 'package:receipt_generator/features/coupons/coupon_service.dart';
import 'package:receipt_generator/features/coupons/trusted_clock.dart';

import 'coupon_test_support.dart';

void main() {
  late Directory dir;
  final clock = TrustedClock.instance;
  final service = CouponService();

  void setDevice(DateTime d) => clock.deviceNow = () => d;

  setUp(() async {
    dir = await openCouponTestHive();
    setDevice(DateTime(2026, 11, 1, 10));
  });
  tearDown(() async => closeCouponTestHive(dir));

  group('Redeemed coupons', () {
    test('lists only sales saved after the update, newest first, with the '
        'source of each code', () async {
      final made = await service.generateBatch(quantity: 2, percent: 10);
      final manager = made.codes.first.code;

      // An old receipt that will be used as a coupon.
      await addSale(code: 'ZKa01', at: DateTime(2026, 11, 1, 8));
      // An old receipt with free text in the reference: never counts.
      await addSale(
        code: 'ZKa02',
        at: DateTime(2026, 11, 1, 8, 30),
        coupon: 'SAVE10',
      );
      await addSale(
        code: 'ZKb01',
        at: DateTime(2026, 11, 2, 9),
        coupon: manager,
        issuedPercent: 5,
        issuedDays: 21,
      );
      await addSale(
        code: 'ZKc01',
        at: DateTime(2026, 11, 3, 9),
        coupon: 'ZKa01',
        issuedPercent: 5,
        issuedDays: 21,
      );
      // A new sale with no coupon.
      await addSale(
        code: 'ZKc02',
        at: DateTime(2026, 11, 3, 10),
        issuedPercent: 5,
        issuedDays: 21,
      );

      final list = CouponRecords.redeemedFromHive();
      expect(list.map((e) => e.code), ['ZKa01', manager]);
      expect(list.first.source, CouponSource.receipt);
      expect(list.first.receiptCode, 'ZKc01');
      expect(list.last.source, CouponSource.manager);
      expect(list.last.batchId, made.batch.batchId);
      expect(list.last.receiptCode, 'ZKb01');
      expect(list.last.usedOn, DateTime(2026, 11, 2, 9));
      expect(list.last.customerName, 'Ada');
    });

    test('search matches code, receipt, customer and number', () async {
      await addSale(code: 'ZKa01', at: DateTime(2026, 11, 1, 8));
      await addSale(
        code: 'ZKb01',
        at: DateTime(2026, 11, 2, 9),
        coupon: 'ZKa01',
        issuedPercent: 5,
        issuedDays: 21,
      );
      final all = CouponRecords.redeemedFromHive();
      expect(CouponRecords.filter(all, ''), hasLength(1));
      expect(CouponRecords.filter(all, 'zka01'), hasLength(1));
      expect(CouponRecords.filter(all, 'ZKb01'), hasLength(1));
      expect(CouponRecords.filter(all, 'ada'), hasLength(1));
      expect(CouponRecords.filter(all, '8012345'), hasLength(1));
      expect(CouponRecords.filter(all, 'nobody'), isEmpty);
    });
  });

  group('Coupons sheet rows', () {
    test('every manager code with its state, then used receipt codes',
        () async {
      final made = await service.generateBatch(quantity: 4, percent: 10);
      final codes = made.codes.map((c) => c.code).toList();

      await addSale(code: 'ZKa01', at: DateTime(2026, 11, 1, 8));
      setDevice(DateTime(2026, 11, 2, 10));
      await addSale(
        code: 'ZKb01',
        at: DateTime(2026, 11, 2, 9),
        coupon: codes[0],
        issuedPercent: 5,
        issuedDays: 21,
      );
      await addSale(
        code: 'ZKb02',
        at: DateTime(2026, 11, 2, 11),
        coupon: 'ZKa01',
        issuedPercent: 5,
        issuedDays: 21,
      );
      expect(await CouponAdmin.instance.voidCode(codes[1]), isNull);

      var rows = CouponRecords.sheetRowsFromHive();
      expect(rows, hasLength(5));
      final byCode = {for (final r in rows) r.code: r};

      expect(byCode[codes[0]]!.status, CouponRecords.statusUsed);
      expect(byCode[codes[0]]!.usedOnReceipt, 'ZKb01');
      expect(byCode[codes[0]]!.usedOn, DateTime(2026, 11, 2, 9));
      expect(byCode[codes[0]]!.source, 'Manager code');
      expect(byCode[codes[0]]!.batch, contains('01/11/2026'));
      expect(byCode[codes[1]]!.status, CouponRecords.statusVoided);
      expect(byCode[codes[2]]!.status, CouponRecords.statusUnused);
      expect(byCode[codes[2]]!.validUntil, DateTime(2026, 11, 22));
      expect(byCode[codes[2]]!.percent, 10);

      final receiptRow = rows.last;
      expect(receiptRow.code, 'ZKa01');
      expect(receiptRow.source, 'Receipt code');
      expect(receiptRow.status, CouponRecords.statusUsed);
      expect(receiptRow.usedOnReceipt, 'ZKb02');
      // An old receipt: paid on 1 November, 21 days.
      expect(receiptRow.validUntil, DateTime(2026, 11, 22));

      // After the window, unused codes show as expired; used and voided
      // codes keep their state.
      setDevice(DateTime(2026, 11, 23, 10));
      rows = CouponRecords.sheetRowsFromHive();
      final later = {for (final r in rows) r.code: r};
      expect(later[codes[0]]!.status, CouponRecords.statusUsed);
      expect(later[codes[1]]!.status, CouponRecords.statusVoided);
      expect(later[codes[2]]!.status, CouponRecords.statusExpired);
      expect(later[codes[3]]!.status, CouponRecords.statusExpired);
    });

    test('no coupon data gives no rows', () {
      expect(CouponRecords.sheetRowsFromHive(), isEmpty);
    });
  });
}
