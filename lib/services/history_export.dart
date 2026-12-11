import 'dart:typed_data';

import 'package:excel/excel.dart' as xls;
import 'package:intl/intl.dart';

import '../features/coupons/coupon_records.dart';
import '../models/receipt.dart';

/// Builds the Excel history file. The one builder used by both the manual
/// "Export History to Excel" button and the daily Google Drive upload, so
/// the two files are always the same.
///
/// Sheets:
///   - "Receipt History": the same columns as before, in the same order,
///     with "Coupon Applied %" added at the end.
///   - "Coupons": every manager code, and every receipt code that has been
///     used.
class HistoryExport {
  HistoryExport._();

  static const String historySheet = 'Receipt History';
  static const String couponsSheet = 'Coupons';

  static const List<String> historyHeaders = <String>[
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
  ];

  static const List<String> couponHeaders = <String>[
    'Code',
    'Source',
    'Batch',
    'Discount %',
    'Status',
    'Valid Until',
    'Used On',
    'Used On Receipt',
  ];

  /// [receipts] in the order they should appear (newest first, as the app
  /// lists them). [couponRows] is for tests; when omitted it is read from
  /// the coupon data, and an empty Coupons sheet is written if that fails.
  static Uint8List buildBytes(
    List<Receipt> receipts, {
    List<CouponSheetRow>? couponRows,
  }) {
    final workbook = xls.Excel.createExcel();
    final sheet = workbook[historySheet];
    if (workbook.getDefaultSheet() != null &&
        workbook.getDefaultSheet() != historySheet) {
      workbook.delete(workbook.getDefaultSheet()!);
    }

    sheet.appendRow(historyHeaders.map((h) => xls.TextCellValue(h)).toList());

    final dateFormat = DateFormat('yyyy-MM-dd');
    final timeFormat = DateFormat('HH:mm:ss');

    for (final receipt in receipts) {
      final itemsSummary = receipt.items
          .map((item) => '${item.name} x${item.quantity}')
          .join(', ');

      sheet.appendRow([
        xls.TextCellValue(receipt.receiptCode),
        xls.TextCellValue(dateFormat.format(receipt.issuedAt)),
        xls.TextCellValue(timeFormat.format(receipt.issuedAt)),
        xls.TextCellValue(receipt.cashierName),
        xls.TextCellValue(receipt.customerName),
        xls.TextCellValue(receipt.customerWhatsapp),
        xls.TextCellValue(itemsSummary),
        xls.DoubleCellValue(receipt.subtotal),
        xls.DoubleCellValue(receipt.discountPercent),
        xls.DoubleCellValue(receipt.discountAmount),
        xls.TextCellValue(receipt.couponReference),
        xls.DoubleCellValue(receipt.totalPayable),
        xls.DoubleCellValue(receipt.depositPaid),
        xls.DoubleCellValue(receipt.balanceOwed),
        xls.TextCellValue(receipt.paymentMethod),
        // Blank unless the sale used a coupon under the coupon rules, so an
        // older manual discount is never shown as a coupon.
        CouponRecords.usedACoupon(receipt)
            ? xls.DoubleCellValue(receipt.discountPercent)
            : null,
      ]);
    }

    final coupons = workbook[couponsSheet];
    coupons.appendRow(couponHeaders.map((h) => xls.TextCellValue(h)).toList());
    final rows =
        couponRows ?? CouponRecords.sheetRowsFromHive(receipts: receipts);
    String day(DateTime? d) => d == null ? '' : dateFormat.format(d);
    for (final row in rows) {
      coupons.appendRow([
        xls.TextCellValue(row.code),
        xls.TextCellValue(row.source),
        xls.TextCellValue(row.batch),
        xls.DoubleCellValue(row.percent),
        xls.TextCellValue(row.status),
        xls.TextCellValue(day(row.validUntil)),
        xls.TextCellValue(day(row.usedOn)),
        xls.TextCellValue(row.usedOnReceipt),
      ]);
    }

    final bytes = workbook.encode();
    if (bytes == null) {
      throw Exception('Failed to encode Excel file.');
    }
    return Uint8List.fromList(bytes);
  }
}
