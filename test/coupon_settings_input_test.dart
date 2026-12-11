import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_generator/features/coupons/coupon_boxes.dart';
import 'package:receipt_generator/features/coupons/coupon_lines.dart';
import 'package:receipt_generator/features/coupons/coupon_math.dart';
import 'package:receipt_generator/features/coupons/coupon_service.dart';
import 'package:receipt_generator/features/coupons/models/coupon_settings.dart';
import 'package:receipt_generator/features/coupons/trusted_clock.dart';
import 'package:receipt_generator/models/receipt.dart';

import 'coupon_test_support.dart';

void main() {
  group('validateSettingsInput', () {
    String? check(double? p, int? d) =>
        CouponMath.validateSettingsInput(receiptPercent: p, validityDays: d);

    test('accepts the limits and the defaults', () {
      expect(check(0, 21), isNull); // receipt-code discounts off
      expect(check(5, 21), isNull);
      expect(check(0.5, 1), isNull);
      expect(check(50, 365), isNull);
      expect(check(2.5, 30), isNull);
    });

    test('refuses a bad percent', () {
      expect(check(null, 21), isNotNull);
      expect(check(double.nan, 21), isNotNull);
      expect(check(double.infinity, 21), isNotNull);
      expect(check(-1, 21), isNotNull);
      expect(check(0.1, 21), isNotNull);
      expect(check(0.4, 21), isNotNull);
      expect(check(50.1, 21), isNotNull);
      expect(check(2.55, 21), contains('one decimal'));
    });

    test('refuses bad days', () {
      expect(check(5, null), isNotNull);
      expect(check(5, 0), isNotNull);
      expect(check(5, 366), isNotNull);
    });
  });

  group('saving the settings', () {
    late Directory dir;
    final clock = TrustedClock.instance;

    setUp(() async {
      dir = await openCouponTestHive();
      clock.deviceNow = () => DateTime(2026, 11, 1, 10);
    });
    tearDown(() async => closeCouponTestHive(dir));

    test('nothing stored reads the defaults', () {
      final s = CouponBoxes.settings;
      expect(s.receiptCouponPercent, 5);
      expect(s.couponValidityDays, 21);
      expect(s.couponPrefix, 'CPN');
    });

    test('saved values are read back and the prefix is kept', () async {
      await CouponBoxes.saveSettings(
        CouponSettings(couponPrefix: 'SHOP'),
      );
      final before = CouponBoxes.settings;
      expect(
        await CouponBoxes.saveSettings(
          CouponSettings(
            receiptCouponPercent: 3,
            couponPrefix: before.couponPrefix,
            couponValidityDays: 30,
          ),
        ),
        isTrue,
      );
      final after = CouponBoxes.settings;
      expect(after.receiptCouponPercent, 3);
      expect(after.couponValidityDays, 30);
      expect(after.couponPrefix, 'SHOP');
    });

    test('a change of days leaves an earlier receipt and batch alone',
        () async {
      final early = await CouponService().generateBatch(
        quantity: 1,
        percent: 10,
      );
      await addSale(
        code: 'ZKa01',
        at: DateTime(2026, 11, 1, 9),
        issuedPercent: 5,
        issuedDays: 21,
      );

      await CouponBoxes.saveSettings(
        CouponSettings(receiptCouponPercent: 3, couponValidityDays: 30),
      );
      final later = await CouponService().generateBatch(
        quantity: 1,
        percent: 10,
      );

      expect(early.codes.single.expiresOn, DateTime(2026, 11, 22));
      expect(later.codes.single.expiresOn, DateTime(2026, 12, 1));

      final receipt = CouponService().validateSync('ZKa01');
      expect(receipt.isValid, isTrue);
      expect(receipt.allowedPercent, 5);
      expect(receipt.lastValidDay, DateTime(2026, 11, 22));
    });

    test('receiptLastValidDay uses the days stored on the receipt', () async {
      final r = await addSale(
        code: 'ZKa02',
        at: DateTime(2026, 11, 1, 9),
        issuedPercent: 5,
        issuedDays: 10,
      );
      final old = await addSale(code: 'ZKa03', at: DateTime(2026, 11, 1, 9));
      final all = receiptsBox().values.toList();
      expect(
        CouponService.receiptLastValidDay(r, receipts: all),
        DateTime(2026, 11, 11),
      );
      // A receipt from before the update keeps 21 days.
      expect(
        CouponService.receiptLastValidDay(old, receipts: all),
        DateTime(2026, 11, 22),
      );
    });
  });

  group('receipt-code discounts off (0%) and back on', () {
    late Directory dir;
    final clock = TrustedClock.instance;
    final service = CouponService();

    setUp(() async {
      dir = await openCouponTestHive();
      clock.deviceNow = () => DateTime(2026, 11, 5, 10);
    });
    tearDown(() async => closeCouponTestHive(dir));

    test('a receipt saved at 0% is never a coupon, even after discounts '
        'are back on; other receipts are not affected', () async {
      // Saved before the update: 2.5% for 21 days, whatever the setting.
      await addSale(code: 'ZKa01', at: DateTime(2026, 11, 1, 9));
      // Saved at 5%.
      await addSale(
        code: 'ZKb01',
        at: DateTime(2026, 11, 2, 9),
        issuedPercent: 5,
        issuedDays: 21,
      );
      // Saved while discounts were off.
      await addSale(
        code: 'ZKc01',
        at: DateTime(2026, 11, 3, 9),
        issuedPercent: 0,
        issuedDays: 21,
      );
      // Saved after discounts came back on at 4%.
      await addSale(
        code: 'ZKd01',
        at: DateTime(2026, 11, 4, 9),
        issuedPercent: 4,
        issuedDays: 21,
      );

      final off = service.validateSync('ZKc01');
      expect(off.reason, CouponReason.noDiscount);
      expect(off.isValid, isFalse);
      expect(off.message, 'This receipt has no coupon discount');

      expect(service.validateSync('ZKa01').allowedPercent, 2.5);
      expect(service.validateSync('ZKb01').allowedPercent, 5);
      expect(service.validateSync('ZKd01').allowedPercent, 4);
    });

    test('manager codes still work while receipt discounts are off',
        () async {
      await CouponBoxes.saveSettings(CouponSettings(receiptCouponPercent: 0));
      final made = await service.generateBatch(quantity: 1, percent: 10);
      final check = service.validateSync(made.codes.single.code);
      expect(check.isValid, isTrue);
      expect(check.allowedPercent, 10);
    });

    test('a 0% receipt prints no offer, and clearing its balance prints no '
        'deadline', () async {
      final sale = await addSale(
        code: 'ZKc02',
        at: DateTime(2026, 11, 3, 9),
        deposit: 4000,
        issuedPercent: 0,
        issuedDays: 21,
      );
      expect(CouponLines.saleOfferLinesFor(sale), isEmpty);

      final clearing = Receipt(
        receiptCode: 'ZKd01-B',
        issuedAt: DateTime(2026, 11, 4, 9),
        items: const [],
        subtotal: 6000,
        discountPercent: 0,
        discountAmount: 0,
        totalPayable: 6000,
        cashierName: 'Front Desk',
        customerName: 'Ada',
        customerWhatsapp: '+2348012345678',
        depositPaid: 6000,
        balanceOwed: 0,
        receiptType: Receipt.typeBalancePayment,
        linkedReceiptId: 'ZKc02',
      );
      expect(
        CouponLines.balanceClearedLinesFor(
          clearing,
          receipts: [...receiptsBox().values, clearing],
        ),
        isEmpty,
      );
    });
  });
}
