import 'dart:io';

import 'package:excel/excel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_generator/features/coupons/coupon_records.dart';
import 'package:receipt_generator/features/coupons/coupon_service.dart';
import 'package:receipt_generator/features/coupons/trusted_clock.dart';
import 'package:receipt_generator/models/receipt.dart';
import 'package:receipt_generator/services/history_export.dart';

import 'coupon_test_support.dart';

String _text(Data? d) => d?.value?.toString() ?? '';

num? _num(Data? d) {
  final t = _text(d);
  return t.isEmpty ? null : num.tryParse(t);
}

void main() {
  late Directory dir;
  final clock = TrustedClock.instance;

  setUp(() async {
    dir = await openCouponTestHive();
    clock.deviceNow = () => DateTime(2026, 11, 3, 10);
  });
  tearDown(() async => closeCouponTestHive(dir));

  List<Receipt> newestFirst() => receiptsBox().values.toList()
    ..sort((a, b) => b.issuedAt.compareTo(a.issuedAt));

  test('Receipt History keeps every earlier column in order and adds '
      '"Coupon Applied %" at the end', () async {
    await addSale(code: 'ZKa01', at: DateTime(2026, 11, 1, 8));
    final book = Excel.decodeBytes(
      HistoryExport.buildBytes(newestFirst(), couponRows: const []),
    );
    expect(book.tables.keys, hasLength(2));
    expect(
      book.tables.keys,
      containsAll([HistoryExport.historySheet, HistoryExport.couponsSheet]),
    );
    final header = book.tables[HistoryExport.historySheet]!.rows.first
        .map(_text)
        .toList();
    expect(header, [
      'Receipt Code',
      'Date',
      'Time',
      'Cashier',
      'Customer',
      'Customer WhatsApp',
      'Items',
      'Subtotal',
      'Discount %',
      'Discount Amount',
      'Coupon Reference',
      'Total Payable',
      'Deposit Paid',
      'Balance Owed',
      'Payment Method',
      'Coupon Applied %',
    ]);
  });

  test('the applied % is shown only for a sale that used a coupon', () async {
    // Old receipt with free text and a manual discount: not a coupon.
    await addSale(
      code: 'ZKa01',
      at: DateTime(2026, 11, 1, 8),
      coupon: 'SAVE10',
      discountPercent: 10,
    );
    // New receipt that used ZKa01 at 2.5%.
    await addSale(
      code: 'ZKc01',
      at: DateTime(2026, 11, 3, 9),
      coupon: 'ZKa01',
      issuedPercent: 5,
      issuedDays: 21,
      discountPercent: 2.5,
    );
    // New receipt with no coupon.
    await addSale(
      code: 'ZKc02',
      at: DateTime(2026, 11, 3, 9, 30),
      issuedPercent: 5,
      issuedDays: 21,
    );

    final book = Excel.decodeBytes(
      HistoryExport.buildBytes(newestFirst(), couponRows: const []),
    );
    final rows = book.tables[HistoryExport.historySheet]!.rows;
    final applied = {
      for (final r in rows.skip(1))
        _text(r[0]): r.length > 15 ? _num(r[15]) : null,
    };
    expect(applied['ZKc02'], isNull);
    expect(applied['ZKc01'], 2.5);
    expect(applied['ZKa01'], isNull);
    // The existing Discount % column is unchanged.
    final discount = {for (final r in rows.skip(1)) _text(r[0]): _num(r[8])};
    expect(discount['ZKa01'], 10);
    expect(discount['ZKc01'], 2.5);
  });

  test('the Coupons sheet lists the rows it is given', () {
    final book = Excel.decodeBytes(
      HistoryExport.buildBytes(
        const [],
        couponRows: [
          CouponSheetRow(
            code: 'CPN-AAAA-BBBB',
            source: 'Manager code',
            batch: '01/11/2026 (5 codes)',
            percent: 10,
            status: CouponRecords.statusUsed,
            validUntil: DateTime(2026, 11, 22),
            usedOn: DateTime(2026, 11, 2, 9),
            usedOnReceipt: 'ZKb01',
          ),
          const CouponSheetRow(
            code: 'CPN-CCCC-DDDD',
            source: 'Manager code',
            batch: '01/11/2026 (5 codes)',
            percent: 10,
            status: CouponRecords.statusVoided,
          ),
        ],
      ),
    );
    final rows = book.tables[HistoryExport.couponsSheet]!.rows;
    expect(rows.first.map(_text).toList(), HistoryExport.couponHeaders);
    expect(rows, hasLength(3));
    final first = rows[1].map(_text).toList();
    expect(first[0], 'CPN-AAAA-BBBB');
    expect(first[1], 'Manager code');
    expect(first[2], '01/11/2026 (5 codes)');
    expect(_num(rows[1][3]), 10);
    expect(first[4], 'Used');
    expect(first[5], '2026-11-22');
    expect(first[6], '2026-11-02');
    expect(first[7], 'ZKb01');
    expect(_text(rows[2][4]), 'Voided');
  });

  test('with no rows given, the Coupons sheet is read from the coupon data',
      () async {
    final made = await CouponService().generateBatch(quantity: 2, percent: 10);
    final book = Excel.decodeBytes(HistoryExport.buildBytes(newestFirst()));
    final rows = book.tables[HistoryExport.couponsSheet]!.rows;
    expect(rows, hasLength(3));
    expect(
      rows.skip(1).map((r) => _text(r[0])).toSet(),
      made.codes.map((c) => c.code).toSet(),
    );
  });
}
