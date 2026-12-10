import 'dart:convert';

import 'package:hive/hive.dart';

import 'finance_boxes.dart';

/// A supplier bill, an accrual or a prepayment. Amounts are kobo.
class Obligation {
  static const supplier = 'supplier', accrual = 'accrual';
  static const prepayment = 'prepayment';

  final String id, kind, name, voidReason;
  /// Expense category id, or [stockCategory] / [assetCategory].
  final String category;
  static const stockCategory = 'stock', assetCategory = 'asset';

  /// Account for each payment, in order. A prepayment has one: its purchase.
  final List<String> paidFrom;
  final DateTime date;
  final int amount, months;
  final List<({DateTime date, int amount})> payments;

  const Obligation(
      {required this.id,
      required this.kind,
      required this.name,
      required this.date,
      required this.amount,
      this.months = 0,
      this.payments = const [],
      this.category = '',
      this.paidFrom = const [],
      this.voidReason = ''});

  /// Bills and accruals: still unpaid. Prepayments: not yet used up, spread
  /// evenly by month, counting the starting month as used.
  int balanceAt(DateTime at) {
    if (voidReason.isNotEmpty || date.isAfter(at)) return 0;
    if (kind == prepayment) {
      final used = (at.year - date.year) * 12 + at.month - date.month + 1;
      return used >= months ? 0 : amount - (amount * used / months).round();
    }
    return payments
        .where((p) => !p.date.isAfter(at))
        .fold(amount, (t, p) => t - p.amount);
  }

  /// Cost belonging in profit and loss between [from] and [to]. Stock and
  /// assets are not expenses. Paying a bill adds nothing here.
  int expenseBetween(DateTime from, DateTime to) {
    if (voidReason.isNotEmpty ||
        category == stockCategory ||
        category == assetCategory) {
      return 0;
    }
    if (kind != prepayment) {
      return date.isBefore(from) || date.isAfter(to) ? 0 : amount;
    }
    int used(DateTime at) =>
        date.isAfter(at) ? 0 : amount - balanceAt(at);
    return used(to) - used(DateTime(from.year, from.month, from.day - 1));
  }

  Obligation copy(
          {List<({DateTime date, int amount})>? payments,
          String? voidReason,
          String? category,
          List<String>? paidFrom}) =>
      Obligation(
          id: id,
          kind: kind,
          name: name,
          date: date,
          amount: amount,
          months: months,
          payments: payments ?? this.payments,
          category: category ?? this.category,
          paidFrom: paidFrom ?? this.paidFrom,
          voidReason: voidReason ?? this.voidReason);

  String encode() => jsonEncode({
        'id': id,
        'kind': kind,
        'name': name,
        'date': date.toIso8601String(),
        'amount': amount,
        'months': months,
        'payments': [
          for (final p in payments) [p.date.toIso8601String(), p.amount]
        ],
        'voidReason': voidReason,
        'category': category,
        'paidFrom': paidFrom,
      });

  static Obligation decode(String text) {
    final m = jsonDecode(text) as Map<String, dynamic>;
    return Obligation(
        id: m['id'] as String,
        kind: m['kind'] as String,
        name: m['name'] as String,
        date: DateTime.parse(m['date'] as String),
        amount: m['amount'] as int,
        months: m['months'] as int,
        payments: [
          for (final p in m['payments'] as List)
            (date: DateTime.parse(p[0] as String), amount: p[1] as int)
        ],
        voidReason: m['voidReason'] as String,
        category: m['category'] as String? ?? '',
        paidFrom: List<String>.from(m['paidFrom'] as List? ?? const []));
  }
}

class ObligationsRepository {
  ObligationsRepository._();
  static final instance = ObligationsRepository._();

  Box<dynamic> get _box => Hive.box<dynamic>(FinanceBoxes.obligationsBox);

  List<Obligation> all() => [
        for (final v in _box.values) Obligation.decode(v as String)
      ]..sort((a, b) => b.date.compareTo(a.date));

  Future<String?> add(Obligation o) async {
    if (o.name.trim().isEmpty) return 'Enter who or what it is for.';
    if (o.amount <= 0) return 'Enter an amount above zero.';
    if (o.kind == Obligation.prepayment && o.months < 1) {
      return 'Enter the number of months covered.';
    }
    await _box.put(o.id, o.encode());
    return null;
  }

  Future<void> setCategory(Obligation o, String category) =>
      _box.put(o.id, o.copy(category: category).encode());

  Future<String?> pay(Obligation o, DateTime date, int amount,
      {String from = ''}) async {
    final left = o.payments.fold(o.amount, (t, p) => t - p.amount);
    if (o.voidReason.isNotEmpty || o.kind == Obligation.prepayment) {
      return 'This record cannot be paid.';
    }
    if (amount <= 0 || amount > left) return 'Enter up to the amount unpaid.';
    if (date.isBefore(o.date)) return 'The payment is dated before the bill.';
    // Payments saved before accounts were asked for get a blank account.
    final froms = [
      for (var i = 0; i < o.payments.length; i++)
        i < o.paidFrom.length ? o.paidFrom[i] : '',
      from,
    ];
    await _box.put(
        o.id,
        o.copy(
            payments: [...o.payments, (date: date, amount: amount)],
            paidFrom: froms).encode());
    return null;
  }

  Future<String?> voidIt(Obligation o, String reason) async {
    if (reason.trim().isEmpty) return 'Enter a reason.';
    await _box.put(o.id, o.copy(voidReason: reason.trim()).encode());
    return null;
  }
}
