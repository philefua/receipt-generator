import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:receipt_generator/features/coupons/coupon_boxes.dart';
import 'package:receipt_generator/features/coupons/coupon_service.dart';
import 'package:receipt_generator/features/coupons/models/coupon_code.dart';
import 'package:receipt_generator/features/coupons/models/coupon_settings.dart';
import 'package:receipt_generator/features/coupons/trusted_clock.dart';
import 'package:receipt_generator/features/finance/balance_repository.dart';
import 'package:receipt_generator/features/finance/finance_boxes.dart';
import 'package:receipt_generator/features/finance/models/receipt_link.dart';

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

  Future<CouponCode> oneManagerCode({double percent = 10}) async {
    final result = await service.generateBatch(quantity: 1, percent: percent);
    return result.codes.single;
  }

  group('generateBatch', () {
    test('refuses bad input and saves nothing', () async {
      for (final args in <List<num>>[
        [0, 5],
        [201, 5],
        [10, 0],
        [10, 0.4],
        [10, 50.1],
        [10, double.nan],
      ]) {
        await expectLater(
          service.generateBatch(
            quantity: args[0].toInt(),
            percent: args[1].toDouble(),
          ),
          throwsA(isA<CouponException>()),
        );
      }
      expect(CouponBoxes.codes!.length, 0);
      expect(CouponBoxes.batches!.length, 0);
    });

    test('accepts the limits', () async {
      expect(
        (await service.generateBatch(quantity: 1, percent: 0.5)).codes,
        hasLength(1),
      );
      expect(
        (await service.generateBatch(quantity: 1, percent: 2.5)).codes,
        hasLength(1),
      );
      expect(
        (await service.generateBatch(quantity: 200, percent: 50)).codes,
        hasLength(200),
      );
      expect(CouponBoxes.codes!.length, 202);
      expect(CouponBoxes.batches!.length, 3);
    });

    test(
      '50 codes are unique, well formed and saved before returning',
      () async {
        final result = await service.generateBatch(quantity: 50, percent: 10);
        final shape = RegExp(
          r'^CPN-[ABCDEFGHJKMNPQRSTUVWXYZ2-9]{4}-[ABCDEFGHJKMNPQRSTUVWXYZ2-9]{4}$',
        );
        final codes = result.codes.map((c) => c.code).toSet();
        expect(codes, hasLength(50));
        expect(codes.every(shape.hasMatch), isTrue);
        expect(CouponBoxes.codes!.length, 50);
        for (final c in result.codes) {
          expect(CouponBoxes.codes!.get(c.code)!.batchId, result.batch.batchId);
          expect(c.discountPercent, 10);
        }
        expect(CouponBoxes.batches!.get(result.batch.batchId)!.quantity, 50);
      },
    );

    test('codes and batches survive closing and reopening the boxes', () async {
      await service.generateBatch(quantity: 20, percent: 5);
      await Hive.close();
      Hive.init(dir.path);
      await CouponBoxes.openAll();
      expect(CouponBoxes.codes!.length, 20);
      expect(CouponBoxes.batches!.length, 1);
    });

    test('rejects a candidate that exists as a code or a receipt code, and '
        'repeats inside the batch', () async {
      await addSale(code: 'ZKq05', at: DateTime(2026, 10, 30, 10));
      await CouponBoxes.codes!.put(
        'CPN-CCCC-CCCC',
        CouponCode(
          code: 'CPN-CCCC-CCCC',
          batchId: 'old',
          discountPercent: 5,
          createdAt: DateTime(2026, 10, 1),
          expiresOn: DateTime(2026, 10, 22),
        ),
      );
      final queue = <String>[
        'CPN-AAAA-AAAA',
        'CPN-AAAA-AAAA', // repeat inside the batch
        'CPN-CCCC-CCCC', // already in coupons_box
        'ZKq05', // equals a receipt code
        'CPN-BBBB-BBBB',
      ];
      final seeded = CouponService(codeFactory: () => queue.removeAt(0));
      final result = await seeded.generateBatch(quantity: 2, percent: 5);
      expect(result.codes.map((c) => c.code), [
        'CPN-AAAA-AAAA',
        'CPN-BBBB-BBBB',
      ]);
    });

    test('expiry is the start day plus the days, and later setting changes '
        'leave earlier batches alone', () async {
      final first = await service.generateBatch(quantity: 1, percent: 5);
      expect(first.batch.validityDays, 21);
      expect(first.codes.single.expiresOn, DateTime(2026, 11, 22));

      await CouponBoxes.saveSettings(CouponSettings(couponValidityDays: 30));
      setDevice(DateTime(2026, 11, 2, 10));
      final second = await service.generateBatch(quantity: 1, percent: 5);
      expect(second.batch.validityDays, 30);
      expect(second.codes.single.expiresOn, DateTime(2026, 12, 2));

      expect(
        CouponBoxes.codes!.get(first.codes.single.code)!.expiresOn,
        DateTime(2026, 11, 22),
      );
      expect(CouponBoxes.batches!.get(first.batch.batchId)!.validityDays, 21);
    });

    test('the prefix setting is used', () async {
      await CouponBoxes.saveSettings(CouponSettings(couponPrefix: 'SHOP'));
      final result = await service.generateBatch(quantity: 1, percent: 5);
      expect(result.codes.single.code, startsWith('SHOP-'));
    });
  });

  group('validate: manager codes', () {
    test('blank and unknown codes', () async {
      expect((await service.validate('   ')).reason, CouponReason.empty);
      final miss = await service.validate('NOPE');
      expect(miss.reason, CouponReason.notFound);
      expect(miss.message, contains('case-sensitive'));
    });

    test('a valid code gives its percent, ignores outer spaces, is '
        'case-sensitive', () async {
      final code = await oneManagerCode(percent: 12.5);
      final ok = await service.validate('  ${code.code}  ');
      expect(ok.isValid, isTrue);
      expect(ok.source, CouponSource.manager);
      expect(ok.allowedPercent, 12.5);
      expect(ok.lastValidDay, DateTime(2026, 11, 22));
      expect(ok.message, contains('manager code'));
      expect(ok.message, contains('22/11/2026'));

      final lower = await service.validate(code.code.toLowerCase());
      expect(lower.reason, CouponReason.notFound);
    });

    test('a voided code is refused', () async {
      final code = await oneManagerCode();
      code.status = CouponCode.statusVoided;
      await code.save();
      expect((await service.validate(code.code)).reason, CouponReason.voided);
    });

    test('used means a new receipt carries it; free text on an old receipt '
        'does not count', () async {
      final code = await oneManagerCode();
      await addSale(
        code: 'ZKq01',
        at: DateTime(2026, 11, 2, 9),
        coupon: code.code,
      );
      expect((await service.validate(code.code)).isValid, isTrue);

      await addSale(
        code: 'ZKq02',
        at: DateTime(2026, 11, 3, 9),
        coupon: code.code,
        issuedPercent: 5,
        issuedDays: 21,
      );
      final used = await service.validate(code.code);
      expect(used.reason, CouponReason.alreadyUsed);
      expect(used.usedOn, DateTime(2026, 11, 3, 9));
      expect(used.message, 'Already used on 03/11/2026');
    });

    test('works through the last day, expires after it', () async {
      final code = await oneManagerCode();
      setDevice(DateTime(2026, 11, 22, 23, 59));
      expect((await service.validate(code.code)).isValid, isTrue);

      setDevice(DateTime(2026, 11, 23, 0, 1));
      final late = await service.validate(code.code);
      expect(late.reason, CouponReason.expired);
      expect(late.lastValidDay, DateTime(2026, 11, 22));
      expect(late.message, 'Code expired on 22/11/2026');
    });

    test('an expired code stays expired when the clock is set back', () async {
      final code = await oneManagerCode();
      setDevice(DateTime(2026, 11, 23, 9));
      expect((await service.validate(code.code)).reason, CouponReason.expired);

      setDevice(DateTime(2026, 11, 10, 9));
      expect((await service.validate(code.code)).reason, CouponReason.expired);
      expect(clock.deviceDateIsBehind, isTrue);
    });

    test(
      'a clock set before the newest receipt cannot revive a code',
      () async {
        final code = await oneManagerCode();
        await addSale(code: 'ZKq09', at: DateTime(2026, 11, 25, 10));
        setDevice(DateTime(2026, 11, 10, 9));
        expect(service.validateSync(code.code).reason, CouponReason.expired);
      },
    );

    test(
      'changing the validity setting never changes an existing code',
      () async {
        final code = await oneManagerCode();
        await CouponBoxes.saveSettings(CouponSettings(couponValidityDays: 365));
        setDevice(DateTime(2026, 11, 23, 9));
        expect(
          (await service.validate(code.code)).reason,
          CouponReason.expired,
        );
      },
    );
  });

  group('validate: receipt codes', () {
    test(
      'a fully paid sale from before the update: 2.5% for 21 days',
      () async {
        await addSale(at: DateTime(2026, 11, 1, 10));
        setDevice(DateTime(2026, 11, 21, 9)); // 20 days later
        final ok = await service.validate('ZKq05');
        expect(ok.isValid, isTrue);
        expect(ok.source, CouponSource.receipt);
        expect(ok.allowedPercent, 2.5);
        expect(ok.lastValidDay, DateTime(2026, 11, 22));
        expect(ok.message, contains('receipt code'));

        setDevice(DateTime(2026, 11, 26, 9)); // 25 days later
        expect((await service.validate('ZKq05')).reason, CouponReason.expired);
      },
    );

    test('a receipt keeps the percent and days it was issued with', () async {
      await addSale(
        code: 'ZKq06',
        at: DateTime(2026, 11, 1, 10),
        issuedPercent: 5,
        issuedDays: 10,
      );
      await CouponBoxes.saveSettings(
        CouponSettings(receiptCouponPercent: 3, couponValidityDays: 30),
      );
      setDevice(DateTime(2026, 11, 5, 9));
      final ok = await service.validate('ZKq06');
      expect(ok.allowedPercent, 5);
      expect(ok.lastValidDay, DateTime(2026, 11, 11));
    });

    test('letter case is part of the code', () async {
      await addSale(code: 'ZKa001', at: DateTime(2026, 11, 1, 10));
      await addSale(code: 'ZKA001', at: DateTime(2026, 11, 27, 10));
      await addSale(
        code: 'ZKq10',
        at: DateTime(2026, 11, 27, 11),
        coupon: 'ZKa001',
        issuedPercent: 5,
        issuedDays: 21,
      );
      setDevice(DateTime(2026, 11, 27, 12));
      expect(
        (await service.validate('ZKa001')).reason,
        CouponReason.alreadyUsed,
      );
      expect((await service.validate('ZKA001')).isValid, isTrue);
      expect((await service.validate('zka001')).reason, CouponReason.notFound);
    });

    test('a balance owing is refused until it is cleared; the window starts '
        'when it is cleared', () async {
      await addSale(at: DateTime(2026, 11, 1, 10), deposit: 4000);
      setDevice(DateTime(2026, 11, 14, 9));
      expect(
        (await service.validate('ZKq05')).reason,
        CouponReason.balanceOwing,
      );

      final paid = await BalanceRepository.instance.recordPayment(
        originalCode: 'ZKq05',
        amount: 6000,
        paymentMethod: 'Cash',
        now: DateTime(2026, 11, 15, 10),
      );
      expect(paid.ok, isTrue);
      setDevice(DateTime(2026, 11, 15, 11));
      final ok = await service.validate('ZKq05');
      expect(ok.isValid, isTrue);
      expect(ok.lastValidDay, DateTime(2026, 12, 6));
    });

    test('a balance receipt is not a coupon', () async {
      await addSale(at: DateTime(2026, 11, 1, 10), deposit: 4000);
      final paid = await BalanceRepository.instance.recordPayment(
        originalCode: 'ZKq05',
        amount: 6000,
        paymentMethod: 'Cash',
        now: DateTime(2026, 11, 15, 10),
      );
      final balanceCode = paid.receipt!.receiptCode;
      expect(
        (await service.validate(balanceCode)).reason,
        CouponReason.notACoupon,
      );
    });

    test('a sale cannot use its own receipt', () async {
      await addSale(at: DateTime(2026, 11, 1, 10));
      final own = await service.validate('ZKq05', currentReceiptCode: 'ZKq05');
      expect(own.reason, CouponReason.ownReceipt);
    });

    test(
      'settling with an adjustment clears the balance and starts the window',
      () async {
        await addSale(at: DateTime(2026, 11, 1, 10), deposit: 4000);
        final links = Hive.box<ReceiptLink>(FinanceBoxes.receiptLinksBox);
        final writeoff = ReceiptLink(
          id: 'w1',
          kind: ReceiptLink.kindWriteoff,
          receiptCode: 'ZKq05',
          originalReceiptCode: 'ZKq05',
          amount: 6000,
          reason: 'Customer dispute',
          createdAt: DateTime(2026, 11, 20, 9),
        );
        await links.put('w1', writeoff);
        setDevice(DateTime(2026, 11, 20, 10));
        final ok = await service.validate('ZKq05');
        expect(ok.isValid, isTrue);
        expect(ok.lastValidDay, DateTime(2026, 12, 11));

        writeoff.voidedAt = DateTime(2026, 11, 21, 9);
        writeoff.voidReason = 'Entered by mistake';
        await writeoff.save();
        expect(
          (await service.validate('ZKq05')).reason,
          CouponReason.balanceOwing,
        );
      },
    );

    test('a used receipt code is refused, and the used-state follows the '
        'receipts', () async {
      await addSale(at: DateTime(2026, 11, 1, 10));
      await addSale(
        code: 'ZKq11',
        at: DateTime(2026, 11, 3, 10),
        coupon: 'ZKq05',
        issuedPercent: 5,
        issuedDays: 21,
      );
      setDevice(DateTime(2026, 11, 4, 9));
      final used = await service.validate('ZKq05');
      expect(used.reason, CouponReason.alreadyUsed);
      expect(used.usedOn, DateTime(2026, 11, 3, 10));
      // The receipt that used a coupon is still a valid coupon source itself.
      expect((await service.validate('ZKq11')).isValid, isTrue);
    });

    test('a new sale that carries a code is not mistaken for an old balance '
        'payment on that code', () async {
      await addSale(at: DateTime(2026, 11, 1, 10), deposit: 4000);
      await addSale(
        code: 'ZKq20',
        at: DateTime(2026, 11, 3, 10),
        total: 6000,
        coupon: 'ZKq05',
        issuedPercent: 5,
        issuedDays: 21,
      );
      setDevice(DateTime(2026, 11, 4, 9));
      expect(
        (await service.validate('ZKq05')).reason,
        CouponReason.balanceOwing,
      );
      expect(
        BalanceRepository.outstandingByCode(receiptsBox().values)['ZKq05'],
        600000,
      );
    });

    test('validateSync gives the same answer without awaiting', () async {
      final code = await oneManagerCode(percent: 7);
      final r = service.validateSync(code.code);
      expect(r.isValid, isTrue);
      expect(r.allowedPercent, 7);
    });
  });
}
