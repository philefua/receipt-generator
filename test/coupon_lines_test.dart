import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_generator/features/coupons/applied_coupon.dart';
import 'package:receipt_generator/features/coupons/coupon_lines.dart';
import 'package:receipt_generator/features/coupons/coupon_service.dart';
import 'package:receipt_generator/models/receipt.dart';

Receipt _sale({
  String code = 'ZKa001',
  required DateTime issuedAt,
  double total = 1000,
  double deposit = 1000,
  double owed = 0,
  double? issuedPercent = 5,
  int? issuedDays = 21,
}) => Receipt(
  receiptCode: code,
  issuedAt: issuedAt,
  items: <ReceiptItem>[],
  subtotal: total,
  discountPercent: 0,
  discountAmount: 0,
  totalPayable: total,
  cashierName: 'Front Desk',
  depositPaid: deposit,
  balanceOwed: owed,
  issuedCouponPercent: issuedPercent,
  issuedCouponValidDays: issuedDays,
);

Receipt _balance({
  String code = 'ZKo01-B01',
  required String original,
  required DateTime issuedAt,
  double paid = 600,
  double owed = 0,
}) => Receipt(
  receiptCode: code,
  issuedAt: issuedAt,
  items: <ReceiptItem>[],
  subtotal: paid,
  discountPercent: 0,
  discountAmount: 0,
  totalPayable: paid,
  cashierName: 'Front Desk',
  depositPaid: paid,
  balanceOwed: owed,
  receiptType: Receipt.typeBalancePayment,
  linkedReceiptId: original,
);

void main() {
  group('deadline arithmetic', () {
    test('1 November plus 21 days is 22 November', () {
      expect(
        CouponLines.lastValidDay(DateTime(2026, 11, 1, 15, 30), 21),
        DateTime(2026, 11, 22),
      );
    });

    test('rolls over month and year ends', () {
      expect(
        CouponLines.lastValidDay(DateTime(2026, 12, 20), 21),
        DateTime(2027, 1, 10),
      );
    });
  });

  group('sale offer lines', () {
    test('fully paid at issue shows the date', () {
      expect(
        CouponLines.offerLines(
          percent: 5,
          days: 21,
          issuedAt: DateTime(2026, 11, 1),
          paidInFull: true,
        ),
        <String>['Your code gives 5% off', 'Valid until 22/11/2026'],
      );
    });

    test('a sale with a balance shows the days after fully paid', () {
      expect(
        CouponLines.offerLines(
          percent: 2.5,
          days: 30,
          issuedAt: DateTime(2026, 11, 1),
          paidInFull: false,
        ),
        <String>['Your code gives 2.5% off', 'Valid 30 days after fully paid'],
      );
    });

    test('a zero percent code prints nothing', () {
      expect(
        CouponLines.offerLines(
          percent: 0,
          days: 21,
          issuedAt: DateTime(2026, 11, 1),
          paidInFull: true,
        ),
        isEmpty,
      );
    });

    test('every line fits the 32 character printer', () {
      final worst = <List<String>>[
        CouponLines.offerLines(
          percent: 100,
          days: 365,
          issuedAt: DateTime(2026, 11, 1),
          paidInFull: false,
        ),
        CouponLines.offerLines(
          percent: 12.5,
          days: 365,
          issuedAt: DateTime(2026, 11, 1),
          paidInFull: true,
        ),
        CouponLines.balanceClearedLines(
          originalCode: 'ZKa001',
          lastDay: DateTime(2026, 12, 6),
        ),
      ];
      for (final lines in worst) {
        for (final line in lines) {
          expect(line.length, lessThanOrEqualTo(32), reason: line);
        }
      }
    });

    test('for a saved sale: paid, with balance, and pre-update', () {
      expect(
        CouponLines.saleOfferLinesFor(_sale(issuedAt: DateTime(2026, 11, 1))),
        <String>['Your code gives 5% off', 'Valid until 22/11/2026'],
      );
      expect(
        CouponLines.saleOfferLinesFor(
          _sale(
            issuedAt: DateTime(2026, 11, 1),
            deposit: 400,
            owed: 600,
            issuedDays: 21,
          ),
        ),
        <String>['Your code gives 5% off', 'Valid 21 days after fully paid'],
      );
      // Saved before the coupon update: no stored percent, no offer line.
      expect(
        CouponLines.saleOfferLinesFor(
          _sale(
            issuedAt: DateTime(2026, 11, 1),
            issuedPercent: null,
            issuedDays: null,
          ),
        ),
        isEmpty,
      );
    });

    test('a balance receipt never carries a sale offer', () {
      expect(
        CouponLines.saleOfferLinesFor(
          _balance(original: 'ZKa001', issuedAt: DateTime(2026, 11, 15)),
        ),
        isEmpty,
      );
    });
  });

  group('balance receipt that clears the balance', () {
    final sale = _sale(
      issuedAt: DateTime(2026, 11, 1),
      deposit: 400,
      owed: 600,
    );

    test('last payment on 15 November gives 6 December', () {
      final clearing = _balance(
        original: 'ZKa001',
        issuedAt: DateTime(2026, 11, 15),
      );
      expect(
        CouponLines.balanceClearedLinesFor(
          clearing,
          receipts: <Receipt>[sale, clearing],
        ),
        <String>['Coupon for receipt ZKa001', 'valid until 06/12/2026'],
      );
    });

    test('works when the receipt is not in the list yet', () {
      final clearing = _balance(
        original: 'ZKa001',
        issuedAt: DateTime(2026, 11, 15),
      );
      expect(
        CouponLines.balanceClearedLinesFor(
          clearing,
          receipts: <Receipt>[sale],
        ),
        <String>['Coupon for receipt ZKa001', 'valid until 06/12/2026'],
      );
    });

    test('a payment that leaves a balance prints nothing', () {
      final partial = _balance(
        original: 'ZKa001',
        issuedAt: DateTime(2026, 11, 10),
        paid: 400,
        owed: 200,
      );
      expect(
        CouponLines.balanceClearedLinesFor(
          partial,
          receipts: <Receipt>[sale, partial],
        ),
        isEmpty,
      );
    });

    test('a sale receipt or an unknown original prints nothing', () {
      expect(
        CouponLines.balanceClearedLinesFor(sale, receipts: <Receipt>[sale]),
        isEmpty,
      );
      final orphan = _balance(
        original: 'ZZz99',
        issuedAt: DateTime(2026, 11, 15),
      );
      expect(
        CouponLines.balanceClearedLinesFor(
          orphan,
          receipts: <Receipt>[sale, orphan],
        ),
        isEmpty,
      );
    });

    test('a pre-update sale uses the 21 day window', () {
      final old = _sale(
        issuedAt: DateTime(2026, 11, 1),
        deposit: 400,
        owed: 600,
        issuedPercent: null,
        issuedDays: null,
      );
      final clearing = _balance(
        original: 'ZKa001',
        issuedAt: DateTime(2026, 11, 15),
      );
      expect(
        CouponLines.balanceClearedLinesFor(
          clearing,
          receipts: <Receipt>[old, clearing],
        ),
        <String>['Coupon for receipt ZKa001', 'valid until 06/12/2026'],
      );
    });
  });

  group('CouponRejectedException', () {
    test('carries the cashier message', () {
      const v = CouponValidation(
        reason: CouponReason.alreadyUsed,
        code: 'CPN-AAAA-BBBB',
      );
      const e = CouponRejectedException(v);
      expect(e.message, 'Already used');
      expect(e.toString(), 'Already used');
      expect(e.validation.reason, CouponReason.alreadyUsed);
    });
  });
}
