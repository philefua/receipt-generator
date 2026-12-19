import 'package:intl/intl.dart';

/// One unsold-in-full sale, as the reminder feature needs to see it.
class OwingSale {
  final String code;
  final DateTime issuedAt;
  final String customerName;
  final String customerWhatsapp;
  final int outstandingMinor;

  const OwingSale({
    required this.code,
    required this.issuedAt,
    required this.customerName,
    required this.customerWhatsapp,
    required this.outstandingMinor,
  });
}

/// One unpaid sale inside a reminder message.
class ReminderItem {
  final String code;
  final DateTime issuedAt;
  final int outstandingMinor;

  const ReminderItem({
    required this.code,
    required this.issuedAt,
    required this.outstandingMinor,
  });
}

/// Everything one customer owes, grouped by WhatsApp number, so a customer
/// with three unpaid receipts gets one message and not three.
class ReminderTarget {
  /// International digits, ready for wa.me (for example 2349065090974).
  final String phone;
  final String name;
  final List<ReminderItem> items;

  const ReminderTarget({
    required this.phone,
    required this.name,
    required this.items,
  });

  int get totalMinor => items.fold(0, (sum, i) => sum + i.outstandingMinor);
}

/// Pure rules for payment reminders. No storage, no WhatsApp, no Flutter, so
/// every rule here can be tested on its own.
class ReminderLogic {
  ReminderLogic._();

  /// Digits only, in the international form wa.me needs. A Nigerian number
  /// typed with a leading 0 (08012345678) becomes 2348012345678, and a stray
  /// 0 after the country code (23408012345678) is dropped.
  static String normalizePhone(String raw) {
    var d = raw.replaceAll(RegExp(r'[^\d]'), '');
    if (d.startsWith('00')) d = d.substring(2);
    if (d.length == 11 && d.startsWith('0')) {
      d = '234${d.substring(1)}';
    } else if (d.length == 14 && d.startsWith('2340')) {
      d = '234${d.substring(4)}';
    }
    return d;
  }

  /// Customers who owe, one entry per WhatsApp number, biggest debt first.
  /// Sales that are fully paid, and sales with no usable number, are left out.
  static List<ReminderTarget> targets(Iterable<OwingSale> sales) {
    final byPhone = <String, List<OwingSale>>{};
    for (final s in sales) {
      if (s.outstandingMinor <= 0) continue;
      final phone = normalizePhone(s.customerWhatsapp);
      if (phone.length < 10) continue;
      byPhone.putIfAbsent(phone, () => <OwingSale>[]).add(s);
    }
    final result = <ReminderTarget>[];
    byPhone.forEach((phone, list) {
      list.sort((a, b) => a.issuedAt.compareTo(b.issuedAt));
      final named = list.reversed.firstWhere(
        (s) => s.customerName.trim().isNotEmpty,
        orElse: () => list.last,
      );
      result.add(ReminderTarget(
        phone: phone,
        name: named.customerName.trim(),
        items: [
          for (final s in list)
            ReminderItem(
              code: s.code,
              issuedAt: s.issuedAt,
              outstandingMinor: s.outstandingMinor,
            ),
        ],
      ));
    });
    result.sort((a, b) {
      final byAmount = b.totalMinor.compareTo(a.totalMinor);
      if (byAmount != 0) return byAmount;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return result;
  }

  static String formatMoney(int minor, String currency) =>
      '$currency${NumberFormat('#,##0.00').format(minor / 100)}';

  /// The WhatsApp text sent to the customer.
  static String buildMessage({
    required ReminderTarget target,
    required String businessName,
    required String currency,
  }) {
    final dateFormat = DateFormat('d MMM yyyy');
    final name = target.name.trim();
    final b = StringBuffer(name.isEmpty ? 'Hello,' : 'Hello $name,');
    b.write('\n\nThis is a friendly reminder from $businessName. ');
    if (target.items.length == 1) {
      final i = target.items.first;
      b.write('You have an outstanding balance of '
          '${formatMoney(i.outstandingMinor, currency)} for receipt '
          '${i.code} (${dateFormat.format(i.issuedAt)}).');
    } else {
      b.write('You have outstanding balances totalling '
          '${formatMoney(target.totalMinor, currency)}:');
      for (final i in target.items) {
        b.write('\n- ${i.code} (${dateFormat.format(i.issuedAt)}): '
            '${formatMoney(i.outstandingMinor, currency)}');
      }
    }
    b.write('\n\nKindly make payment at your earliest convenience. '
        'Thank you.');
    return b.toString();
  }

  static bool sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  /// The small line shown under each owing customer.
  static String lastRemindedLabel(DateTime? last, DateTime now) {
    if (last == null) return 'Not reminded yet';
    if (sameDay(last, now)) return 'Reminded today';
    return 'Last reminded ${DateFormat('d MMM yyyy').format(last)}';
  }
}