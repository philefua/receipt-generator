import 'dart:io';

import 'package:hive/hive.dart';
import 'package:receipt_generator/features/coupons/trusted_clock.dart';
import 'package:receipt_generator/features/finance/backup_service.dart';
import 'package:receipt_generator/features/finance/finance_boxes.dart';
import 'package:receipt_generator/models/receipt.dart';

const String receiptsBoxName = 'receipts_box';

/// Opens a fresh Hive folder with every app and finance box (coupon boxes
/// included), the receipts box and the backup meta box. Returns the folder.
Future<Directory> openCouponTestHive() async {
  final dir = Directory.systemTemp.createTempSync('coupon_test_');
  Hive.init(dir.path);
  FinanceBoxes.registerAdapters();
  if (!Hive.isAdapterRegistered(2)) Hive.registerAdapter(ReceiptItemAdapter());
  if (!Hive.isAdapterRegistered(3)) Hive.registerAdapter(ReceiptAdapter());
  await FinanceBoxes.openAll();
  await Hive.openBox<Receipt>(receiptsBoxName);
  await BackupService.openMeta();
  TrustedClock.instance.resetForTest();
  return dir;
}

Future<void> closeCouponTestHive(Directory dir) async {
  TrustedClock.instance.resetForTest();
  await Hive.close();
  if (dir.existsSync()) dir.deleteSync(recursive: true);
}

Box<Receipt> receiptsBox() => Hive.box<Receipt>(receiptsBoxName);

/// Adds a sale to the receipts box. [deposit] defaults to the full total
/// (paid in full at the counter).
Future<Receipt> addSale({
  String code = 'ZKq05',
  required DateTime at,
  double total = 10000,
  double? deposit,
  double? issuedPercent,
  int? issuedDays,
  String coupon = '',
  double discountPercent = 0,
}) async {
  final paid = deposit ?? total;
  final r = Receipt(
    receiptCode: code,
    issuedAt: at,
    items: [
      ReceiptItem(
        productId: 'p',
        name: 'Banner',
        unitPrice: total,
        quantity: 1,
        lineTotal: total,
      ),
    ],
    subtotal: total,
    discountPercent: discountPercent,
    discountAmount: 0,
    totalPayable: total,
    cashierName: 'Front Desk',
    customerName: 'Ada',
    customerWhatsapp: '+2348012345678',
    depositPaid: paid,
    balanceOwed: double.parse((total - paid).toStringAsFixed(2)),
    couponReference: coupon,
    issuedCouponPercent: issuedPercent,
    issuedCouponValidDays: issuedDays,
  );
  await receiptsBox().add(r);
  return r;
}
