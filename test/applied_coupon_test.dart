import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_generator/features/coupons/applied_coupon.dart';
import 'package:receipt_generator/features/coupons/coupon_service.dart';

CouponValidation _valid({
  String code = 'CPN-AAAA-BBBB',
  double percent = 10,
  CouponSource source = CouponSource.manager,
  DateTime? lastValidDay,
}) => CouponValidation(
  reason: CouponReason.valid,
  code: code,
  source: source,
  allowedPercent: percent,
  lastValidDay: lastValidDay,
);

void main() {
  group('AppliedCoupon', () {
    test('built from a valid manager code', () {
      final a = AppliedCoupon.fromValidation(
        _valid(lastValidDay: DateTime(2026, 12, 22)),
      );
      expect(a.code, 'CPN-AAAA-BBBB');
      expect(a.percent, 10);
      expect(a.source, CouponSource.manager);
      expect(a.discountLine, 'Coupon discount: 10% (manager code)');
      expect(a.validMessage, 'Valid (manager code), valid until 22/12/2026');
    });

    test('a decimal percent keeps its one decimal', () {
      final a = AppliedCoupon.fromValidation(_valid(percent: 2.5));
      expect(a.discountLine, 'Coupon discount: 2.5% (manager code)');
    });

    test('built from a valid receipt code', () {
      final a = AppliedCoupon.fromValidation(
        _valid(code: 'ZLa007', percent: 5, source: CouponSource.receipt),
      );
      expect(a.discountLine, 'Coupon discount: 5% (receipt code)');
      expect(a.validMessage, 'Valid (receipt code)');
    });

    test('every refused answer is rejected', () {
      for (final reason in CouponReason.values) {
        if (reason == CouponReason.valid) continue;
        expect(
          () => AppliedCoupon.fromValidation(
            CouponValidation(reason: reason, code: 'X', allowedPercent: 10),
          ),
          throwsArgumentError,
          reason: '$reason must not become an applied coupon',
        );
      }
    });

    test('a valid answer with no percent is rejected', () {
      expect(
        () => AppliedCoupon.fromValidation(
          const CouponValidation(
            reason: CouponReason.valid,
            code: 'X',
            source: CouponSource.manager,
          ),
        ),
        throwsArgumentError,
      );
    });
  });

  group('CouponEntryGate', () {
    final applied = AppliedCoupon.fromValidation(_valid());

    test('no coupon at all lets the sale save', () {
      expect(CouponEntryGate.blockMessage(typed: '', applied: null), isNull);
      expect(CouponEntryGate.blockMessage(typed: '   ', applied: null), isNull);
    });

    test('a typed code that was never validated blocks the save', () {
      expect(
        CouponEntryGate.blockMessage(typed: 'CPN-AAAA-BBBB', applied: null),
        CouponEntryGate.message,
      );
    });

    test('the validated code, even with outer spaces, lets the save go', () {
      expect(
        CouponEntryGate.blockMessage(typed: 'CPN-AAAA-BBBB', applied: applied),
        isNull,
      );
      expect(
        CouponEntryGate.blockMessage(
          typed: '  CPN-AAAA-BBBB ',
          applied: applied,
        ),
        isNull,
      );
    });

    test('a changed code blocks the save, case included', () {
      expect(
        CouponEntryGate.blockMessage(typed: 'cpn-aaaa-bbbb', applied: applied),
        CouponEntryGate.message,
      );
      expect(
        CouponEntryGate.blockMessage(typed: 'CPN-AAAA-BBBC', applied: applied),
        CouponEntryGate.message,
      );
    });

    test('an applied coupon with an empty box blocks the save', () {
      expect(
        CouponEntryGate.blockMessage(typed: '', applied: applied),
        CouponEntryGate.message,
      );
    });
  });

  group('cashier messages', () {
    test('each failure reads as the handoff words it', () {
      CouponValidation v(CouponReason r, {DateTime? used, DateTime? last}) =>
          CouponValidation(
            reason: r,
            code: 'X',
            usedOn: used,
            lastValidDay: last,
          );
      expect(
        v(CouponReason.notFound).message,
        'Code not found. Codes are case-sensitive.',
      );
      expect(
        v(CouponReason.alreadyUsed, used: DateTime(2026, 11, 3)).message,
        'Already used on 03/11/2026',
      );
      expect(v(CouponReason.voided).message, 'Code voided');
      expect(
        v(CouponReason.ownReceipt).message,
        "Can't use this sale's own receipt",
      );
      expect(
        v(CouponReason.balanceOwing).message,
        'Receipt still has a balance owing',
      );
      expect(
        v(CouponReason.expired, last: DateTime(2026, 11, 22)).message,
        'Code expired on 22/11/2026',
      );
      expect(v(CouponReason.notACoupon).message, 'Not a valid coupon');
    });
  });
}
