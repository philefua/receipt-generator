import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:receipt_generator/features/coupons/paid_date.dart';
import 'package:receipt_generator/features/finance/balance_repository.dart';
import 'package:receipt_generator/features/finance/finance_boxes.dart';
import 'package:receipt_generator/features/finance/models/receipt_link.dart';

import 'coupon_test_support.dart';

void main() {
  group('PaidDate.fromDates (pure)', () {
    final sale = DateTime(2026, 11, 1, 10);

    test('paid in full at the counter: the sale date', () {
      expect(
        PaidDate.fromDates(
          issuedAt: sale,
          paidInFullAtIssue: true,
          balancePaymentDates: [DateTime(2026, 11, 9)],
        ),
        sale,
      );
    });

    test('with a balance: the latest payment or settlement', () {
      expect(
        PaidDate.fromDates(
          issuedAt: sale,
          paidInFullAtIssue: false,
          balancePaymentDates: [DateTime(2026, 11, 5), DateTime(2026, 11, 15)],
        ),
        DateTime(2026, 11, 15),
      );
      expect(
        PaidDate.fromDates(
          issuedAt: sale,
          paidInFullAtIssue: false,
          balancePaymentDates: [DateTime(2026, 11, 5)],
          settlementDates: [DateTime(2026, 11, 20)],
        ),
        DateTime(2026, 11, 20),
      );
    });

    test('never earlier than the sale', () {
      expect(
        PaidDate.fromDates(
          issuedAt: sale,
          paidInFullAtIssue: false,
          balancePaymentDates: [DateTime(2026, 10, 1)],
        ),
        sale,
      );
    });
  });

  group('PaidDate.forSale (from the records)', () {
    late Directory dir;
    setUp(() async => dir = await openCouponTestHive());
    tearDown(() async => closeCouponTestHive(dir));

    test('sale paid at the counter uses its own date', () async {
      final sale = await addSale(at: DateTime(2026, 11, 1, 10));
      expect(
        PaidDate.forSale(sale, receipts: receiptsBox().values),
        DateTime(2026, 11, 1, 10),
      );
    });

    test('the last balance payment sets the date', () async {
      final sale = await addSale(at: DateTime(2026, 11, 1, 10), deposit: 4000);
      final repo = BalanceRepository.instance;
      final p1 = await repo.recordPayment(
        originalCode: 'ZKq05',
        amount: 2000,
        paymentMethod: 'Cash',
        now: DateTime(2026, 11, 8, 11),
      );
      final p2 = await repo.recordPayment(
        originalCode: 'ZKq05',
        amount: 4000,
        paymentMethod: 'Cash',
        now: DateTime(2026, 11, 15, 12),
      );
      expect(p1.ok, isTrue);
      expect(p2.ok, isTrue);
      expect(
        PaidDate.forSale(sale, receipts: receiptsBox().values),
        DateTime(2026, 11, 15, 12),
      );
    });

    test('an active write-off counts, a voided one does not', () async {
      final sale = await addSale(at: DateTime(2026, 11, 1, 10), deposit: 4000);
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
      expect(
        PaidDate.forSale(sale, receipts: receiptsBox().values),
        DateTime(2026, 11, 20, 9),
      );

      writeoff.voidedAt = DateTime(2026, 11, 21);
      writeoff.voidReason = 'Entered by mistake';
      await writeoff.save();
      expect(
        PaidDate.forSale(sale, receipts: receiptsBox().values),
        DateTime(2026, 11, 1, 10),
      );
    });
  });
}
