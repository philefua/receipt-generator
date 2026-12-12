import 'package:esc_pos_utils_plus/esc_pos_utils_plus.dart';

import '../../models/business_settings.dart';
import '../../models/receipt.dart';
import 'balance_math.dart';
import 'balance_receipt_view.dart';

const int _paperWidthChars = 32;

/// The printer only encodes Latin-1. Replace anything it cannot print so one
/// stray symbol never aborts the whole receipt.
String _safe(String s) {
  const swaps = <String, String>{
    '\u20A6': 'N',
    '\u2018': "'",
    '\u2019': "'",
    '\u201C': '"',
    '\u201D': '"',
    '\u2013': '-',
    '\u2014': '-',
    '\u2026': '...',
  };
  final b = StringBuffer();
  for (final r in s.runes) {
    final c = String.fromCharCode(r);
    if (swaps.containsKey(c)) {
      b.write(swaps[c]);
    } else if (r <= 0xFF) {
      b.write(c);
    } else {
      b.write('?');
    }
  }
  return b.toString();
}

List<int> _text(Generator g, String s, {PosStyles styles = const PosStyles()}) =>
    g.text(_safe(s), styles: styles);

/// Same as the sale receipt: plain number, no currency symbol.
String _printMoney(int minor) => BalanceMath.fromMinor(minor).toStringAsFixed(2);

String _totalsRow(String label, String value) {
  final spaceCount = _paperWidthChars - label.length - value.length;
  final spacer = spaceCount > 0 ? ' ' * spaceCount : ' ';
  return '$label$spacer$value';
}

String _formatDateTime(DateTime dt) {
  final y = dt.year.toString().padLeft(4, '0');
  final m = dt.month.toString().padLeft(2, '0');
  final d = dt.day.toString().padLeft(2, '0');
  final h = dt.hour.toString().padLeft(2, '0');
  final min = dt.minute.toString().padLeft(2, '0');
  return '$y-$m-$d $h:$min';
}

/// ESC/POS bytes for a balance receipt on a 58mm printer. Same header and
/// footer as the sale receipt; the body shows BALANCE PAYMENT, the original
/// receipt number, previous balance, amount paid now and remaining balance.
/// The sale receipt template is not touched.
Future<List<int>> buildBalanceReceiptBytes({
  required Receipt receipt,
  required BusinessSettings business,
}) async {
  final view = BalanceReceiptView.fromReceipt(
    receipt,
    businessName: business.businessName,
    currency: business.currencySymbol,
    footnote: business.footnote,
  );

  final profile = await CapabilityProfile.load();
  final generator = Generator(PaperSize.mm58, profile);
  final List<int> bytes = <int>[];

  bytes.addAll(_text(generator, 
    business.businessName,
    styles: const PosStyles(
      align: PosAlign.center,
      bold: true,
      height: PosTextSize.size2,
      width: PosTextSize.size2,
    ),
  ));

  if (business.address.isNotEmpty) {
    bytes.addAll(_text(generator, 
      business.address,
      styles: const PosStyles(align: PosAlign.center),
    ));
  }

  final contactLine = [
    if (business.phone.isNotEmpty) business.phone,
    if (business.whatsapp.isNotEmpty) 'WA: ${business.whatsapp}',
  ].join(' | ');
  if (contactLine.isNotEmpty) {
    bytes.addAll(_text(generator, 
      contactLine,
      styles: const PosStyles(align: PosAlign.center, fontType: PosFontType.fontB),
    ));
  }

  bytes.addAll(generator.hr(ch: '-'));

  bytes.addAll(_text(generator, 
    'BALANCE PAYMENT',
    styles: const PosStyles(
      align: PosAlign.center,
      bold: true,
      height: PosTextSize.size2,
    ),
  ));

  bytes.addAll(generator.hr(ch: '-'));

  bytes.addAll(_text(generator, 
    'Date: ${_formatDateTime(view.issuedAt)}',
    styles: const PosStyles(align: PosAlign.left),
  ));
  bytes.addAll(_text(generator, 
    'Code: ${view.code}',
    styles: const PosStyles(align: PosAlign.left, bold: true),
  ));
  bytes.addAll(_text(generator, 
    'Original Receipt: ${view.originalCode}',
    styles: const PosStyles(align: PosAlign.left, bold: true),
  ));
  bytes.addAll(_text(generator, 
    'Cashier: ${view.cashierName}',
    styles: const PosStyles(align: PosAlign.left),
  ));
  if (view.customerName.isNotEmpty) {
    bytes.addAll(_text(generator, 
      'Customer: ${view.customerName}',
      styles: const PosStyles(align: PosAlign.left),
    ));
  }

  bytes.addAll(generator.hr(ch: '-'));

  bytes.addAll(_text(generator, 
    _totalsRow('Previous Balance', _printMoney(view.previousMinor)),
  ));
  bytes.addAll(_text(generator, 
    _totalsRow('PAID NOW', _printMoney(view.paidMinor)),
    styles: const PosStyles(
      bold: true,
      height: PosTextSize.size2,
      width: PosTextSize.size1,
    ),
  ));
  bytes.addAll(generator.hr(ch: '='));
  bytes.addAll(_text(generator, 
    _totalsRow('REMAINING', _printMoney(view.remainingMinor)),
    styles: const PosStyles(bold: true),
  ));
  if (view.settled) {
    bytes.addAll(_text(generator, 
      'Fully paid',
      styles: const PosStyles(align: PosAlign.center, bold: true),
    ));
    for (final line in view.couponLines) {
      bytes.addAll(_text(generator, 
        line,
        styles: const PosStyles(align: PosAlign.center),
      ));
    }
  }

  bytes.addAll(_text(generator, 
    'Payment: ${view.paymentMethod}',
    styles: const PosStyles(align: PosAlign.left, bold: true),
  ));

  if (business.footnote.isNotEmpty) {
    bytes.addAll(generator.hr(ch: '-'));
    bytes.addAll(_text(generator, 
      business.footnote,
      styles: const PosStyles(align: PosAlign.center),
    ));
  }

  bytes.addAll(generator.feed(2));
  bytes.addAll(generator.cut());

  return bytes;
}
