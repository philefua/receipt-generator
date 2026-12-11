import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_generator/features/coupons/coupon_math.dart';

void main() {
  group('CouponMath rounding', () {
    test('2.5% of 10000 is exactly 250', () {
      expect(CouponMath.discountAmount(10000, 2.5), 250.0);
      expect(CouponMath.totalPayable(10000, 250), 9750.0);
    });

    test('odd amounts round to 2 decimals', () {
      expect(CouponMath.discountAmount(99.99, 2.5), 2.5);
      expect(CouponMath.discountAmount(333.33, 0.5), 1.67);
      expect(CouponMath.discountAmount(0, 50), 0.0);
      expect(CouponMath.discountAmount(1234.56, 0), 0.0);
    });

    test('gives exactly what the cashier screen always calculated', () {
      for (final subtotal in <double>[
        0.01,
        1,
        19.99,
        333.33,
        1234.57,
        99999.99,
      ]) {
        for (final pct in <double>[0, 0.5, 2.5, 5, 7.5, 12.3, 33.3, 50, 100]) {
          final oldDiscount = double.parse(
            (subtotal * (pct / 100)).toStringAsFixed(2),
          );
          final oldTotal = double.parse(
            (subtotal - oldDiscount).toStringAsFixed(2),
          );
          expect(CouponMath.discountAmount(subtotal, pct), oldDiscount);
          expect(CouponMath.totalPayable(subtotal, oldDiscount), oldTotal);
        }
      }
    });

    test('one-decimal check and rounding', () {
      expect(CouponMath.hasAtMostOneDecimal(2.5), isTrue);
      expect(CouponMath.hasAtMostOneDecimal(50), isTrue);
      expect(CouponMath.hasAtMostOneDecimal(0.5), isTrue);
      expect(CouponMath.hasAtMostOneDecimal(33.3), isTrue);
      expect(CouponMath.hasAtMostOneDecimal(12.55), isFalse);
      expect(CouponMath.hasAtMostOneDecimal(0.45), isFalse);
      expect(CouponMath.roundPercent(2.5000000001), 2.5);
    });
  });

  group('CouponMath batch input', () {
    String? v(int? q, double? p) =>
        CouponMath.validateBatchInput(quantity: q, percent: p);

    test('accepts the limits', () {
      expect(v(1, 0.5), isNull);
      expect(v(1, 2.5), isNull);
      expect(v(200, 50), isNull);
      expect(v(50, 33.3), isNull);
    });

    test('rejects what the rules forbid', () {
      expect(v(10, 0), isNotNull);
      expect(v(10, 0.4), isNotNull);
      expect(v(10, 50.1), isNotNull);
      expect(v(10, null), isNotNull); // blank
      expect(v(10, double.nan), isNotNull);
      expect(v(10, 2.55), isNotNull); // two decimals
      expect(v(0, 5), isNotNull);
      expect(v(201, 5), isNotNull);
      expect(v(-1, 5), isNotNull);
      expect(v(null, 5), isNotNull); // blank
    });
  });
}
