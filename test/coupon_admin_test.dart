import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:receipt_generator/features/coupons/coupon_admin.dart';
import 'package:receipt_generator/features/coupons/coupon_boxes.dart';
import 'package:receipt_generator/features/coupons/coupon_service.dart';
import 'package:receipt_generator/features/coupons/trusted_clock.dart';

import 'coupon_test_support.dart';

void main() {
  late Directory dir;
  final clock = TrustedClock.instance;
  final service = CouponService();
  final admin = CouponAdmin.instance;

  void setDevice(DateTime d) => clock.deviceNow = () => d;

  setUp(() async {
    dir = await openCouponTestHive();
    setDevice(DateTime(2026, 11, 1, 10));
  });
  tearDown(() async => closeCouponTestHive(dir));

  test('a new batch is listed with every code unused', () async {
    final made = await service.generateBatch(quantity: 5, percent: 10);
    final list = admin.batches();
    expect(list, hasLength(1));
    expect(list.single.batch.batchId, made.batch.batchId);
    expect(list.single.unused, 5);
    expect(list.single.used, 0);
    expect(list.single.expired, 0);
    expect(list.single.voided, 0);
    expect(list.single.total, 5);
    expect(list.single.lastValidDay, DateTime(2026, 11, 22));
  });

  test('batches are listed newest first', () async {
    final first = await service.generateBatch(quantity: 1, percent: 5);
    setDevice(DateTime(2026, 11, 3, 10));
    final second = await service.generateBatch(quantity: 1, percent: 5);
    final ids = admin.batches().map((s) => s.batch.batchId).toList();
    expect(ids, [second.batch.batchId, first.batch.batchId]);
  });

  test('used, voided and expired codes are counted separately', () async {
    final made = await service.generateBatch(quantity: 4, percent: 10);
    final codes = made.codes.map((c) => c.code).toList();

    // codes[0] is used by a new receipt.
    await addSale(
      code: 'ZKq01',
      at: DateTime(2026, 11, 2, 9),
      coupon: codes[0],
      issuedPercent: 5,
      issuedDays: 21,
    );
    // codes[1] is voided.
    expect(await admin.voidCode(codes[1]), isNull);

    var s = admin.batches().single;
    expect([s.unused, s.used, s.expired, s.voided], [2, 1, 0, 1]);

    // After the last day the two unused codes show as expired.
    setDevice(DateTime(2026, 11, 23, 9));
    s = admin.batches().single;
    expect([s.unused, s.used, s.expired, s.voided], [0, 1, 2, 1]);
  });

  test('free text on an older receipt does not count as used', () async {
    final made = await service.generateBatch(quantity: 1, percent: 10);
    await addSale(
      code: 'ZKq01',
      at: DateTime(2026, 11, 2, 9),
      coupon: made.codes.single.code,
    );
    expect(admin.batches().single.used, 0);
  });

  test('share list leaves out used, voided and expired codes', () async {
    final made = await service.generateBatch(quantity: 3, percent: 10);
    final codes = made.codes.map((c) => c.code).toList();
    await addSale(
      code: 'ZKq01',
      at: DateTime(2026, 11, 2, 9),
      coupon: codes[0],
      issuedPercent: 5,
      issuedDays: 21,
    );
    await admin.voidCode(codes[1]);
    final shareable = admin.shareableCodes(made.batch.batchId);
    expect(shareable.map((c) => c.code), [codes[2]]);

    setDevice(DateTime(2026, 11, 23, 9));
    expect(admin.shareableCodes(made.batch.batchId), isEmpty);
  });

  test('a used code cannot be voided', () async {
    final made = await service.generateBatch(quantity: 1, percent: 10);
    final code = made.codes.single.code;
    await addSale(
      code: 'ZKq01',
      at: DateTime(2026, 11, 2, 9),
      coupon: code,
      issuedPercent: 5,
      issuedDays: 21,
    );
    expect(await admin.voidCode(code), contains('used'));
    expect(CouponBoxes.codes!.get(code)!.isVoided, isFalse);
  });

  test('an expired, voided or unknown code cannot be voided again', () async {
    final made = await service.generateBatch(quantity: 2, percent: 10);
    final codes = made.codes.map((c) => c.code).toList();
    expect(await admin.voidCode(codes[0]), isNull);
    expect(await admin.voidCode(codes[0]), contains('already voided'));
    expect(await admin.voidCode('CPN-NOPE-NOPE'), contains('not found'));

    setDevice(DateTime(2026, 11, 23, 9));
    expect(await admin.voidCode(codes[1]), contains('expired'));
    expect(CouponBoxes.codes!.get(codes[1])!.isVoided, isFalse);
  });

  test('a voided code is then refused by the cashier-side check', () async {
    final made = await service.generateBatch(quantity: 1, percent: 10);
    final code = made.codes.single.code;
    await admin.voidCode(code);
    expect((await service.validate(code)).reason, CouponReason.voided);
  });

  test('rows of a batch carry the used date', () async {
    final made = await service.generateBatch(quantity: 1, percent: 10);
    final code = made.codes.single.code;
    await addSale(
      code: 'ZKq01',
      at: DateTime(2026, 11, 2, 9),
      coupon: code,
      issuedPercent: 5,
      issuedDays: 21,
    );
    final row = admin.rowsForBatch(made.batch.batchId).single;
    expect(row.state, CouponState.used);
    expect(row.usedOn, DateTime(2026, 11, 2, 9));
  });

  test('without the coupon boxes the lists are empty, not an error', () async {
    await Hive.close();
    expect(admin.batches(), isEmpty);
    expect(admin.rowsForBatch('x'), isEmpty);
    expect(await admin.voidCode('CPN-AAAA-AAAA'), isNotNull);
  });
}
