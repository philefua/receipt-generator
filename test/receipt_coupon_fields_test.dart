import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:receipt_generator/models/receipt.dart';

/// Writes a receipt the way the app did before fields 17 and 18 existed.
class _OldReceiptAdapter extends TypeAdapter<Receipt> {
  @override
  final int typeId = 3;

  @override
  Receipt read(BinaryReader reader) => throw UnimplementedError();

  @override
  void write(BinaryWriter writer, Receipt obj) {
    writer
      ..writeByte(17)
      ..writeByte(0)
      ..write(obj.receiptCode)
      ..writeByte(1)
      ..write(obj.issuedAt)
      ..writeByte(2)
      ..write(obj.items)
      ..writeByte(3)
      ..write(obj.subtotal)
      ..writeByte(4)
      ..write(obj.discountPercent)
      ..writeByte(5)
      ..write(obj.discountAmount)
      ..writeByte(6)
      ..write(obj.totalPayable)
      ..writeByte(7)
      ..write(obj.cashierName)
      ..writeByte(8)
      ..write(obj.isLocked)
      ..writeByte(9)
      ..write(obj.customerName)
      ..writeByte(10)
      ..write(obj.customerWhatsapp)
      ..writeByte(11)
      ..write(obj.paymentMethod)
      ..writeByte(12)
      ..write(obj.couponReference)
      ..writeByte(13)
      ..write(obj.depositPaid)
      ..writeByte(14)
      ..write(obj.balanceOwed)
      ..writeByte(15)
      ..write(obj.receiptType)
      ..writeByte(16)
      ..write(obj.linkedReceiptId);
  }
}

Receipt _receipt(String code, {double? percent, int? days}) => Receipt(
  receiptCode: code,
  issuedAt: DateTime(2026, 11, 1, 10),
  items: const [],
  subtotal: 1000,
  discountPercent: 0,
  discountAmount: 0,
  totalPayable: 1000,
  cashierName: 'Front Desk',
  issuedCouponPercent: percent,
  issuedCouponValidDays: days,
);

void main() {
  late Directory dir;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('receipt_fields_test_');
    Hive.init(dir.path);
    if (!Hive.isAdapterRegistered(2)) {
      Hive.registerAdapter(ReceiptItemAdapter());
    }
  });

  tearDown(() async {
    await Hive.close();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  test('the two new fields are saved and read back', () async {
    Hive.registerAdapter<Receipt>(ReceiptAdapter(), override: true);
    var box = await Hive.openBox<Receipt>('rf_new');
    await box.add(_receipt('ZKq01', percent: 5, days: 21));
    await box.add(_receipt('ZKq02', percent: 2.5, days: 30));
    await box.add(_receipt('ZKq03'));
    await box.close();

    box = await Hive.openBox<Receipt>('rf_new');
    expect(box.getAt(0)!.issuedCouponPercent, 5);
    expect(box.getAt(0)!.issuedCouponValidDays, 21);
    expect(box.getAt(1)!.issuedCouponPercent, 2.5);
    expect(box.getAt(1)!.issuedCouponValidDays, 30);
    expect(box.getAt(2)!.issuedCouponPercent, isNull);
    expect(box.getAt(2)!.issuedCouponValidDays, isNull);
  });

  test(
    'a receipt saved before the update reads back with both fields null',
    () async {
      Hive.registerAdapter<Receipt>(_OldReceiptAdapter(), override: true);
      var box = await Hive.openBox<Receipt>('rf_old');
      await box.add(_receipt('ZKq07'));
      await box.close();

      Hive.registerAdapter<Receipt>(ReceiptAdapter(), override: true);
      box = await Hive.openBox<Receipt>('rf_old');
      final r = box.getAt(0)!;
      expect(r.receiptCode, 'ZKq07');
      expect(r.issuedCouponPercent, isNull);
      expect(r.issuedCouponValidDays, isNull);
      expect(r.receiptType, 'sale');
      expect(r.totalPayable, 1000);
    },
  );
}
