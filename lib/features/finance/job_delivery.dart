import 'dart:convert';

import 'package:hive/hive.dart';

import 'finance_boxes.dart';

class CustomerJob {
  final String code;
  final int totalMinor, outstandingMinor, writtenOffMinor;

  const CustomerJob(this.code, this.totalMinor, this.outstandingMinor,
      [this.writtenOffMinor = 0]);

  /// Money actually received on the sale. A write-off is not money.
  int get paidMinor {
    final v = totalMinor - outstandingMinor - writtenOffMinor;
    return v < 0 ? 0 : v;
  }
}

/// Undelivered jobs: money received is a customer deposit (liability).
/// Delivered jobs: money still owed is a receivable.
({int deposits, int receivables}) customerTotals(
    Iterable<CustomerJob> jobs, bool Function(String code) isPending) {
  var deposits = 0, receivables = 0;
  for (final j in jobs) {
    if (isPending(j.code)) {
      deposits += j.paidMinor;
    } else {
      receivables += j.outstandingMinor;
    }
  }
  return (deposits: deposits, receivables: receivables);
}

/// A job with no record counts as delivered, so old receipts are unchanged.
class JobDeliveryRepository {
  JobDeliveryRepository._();
  static final instance = JobDeliveryRepository._();

  Box<dynamic>? get _box => Hive.isBoxOpen(FinanceBoxes.jobDeliveryBox)
      ? Hive.box<dynamic>(FinanceBoxes.jobDeliveryBox)
      : null;

  DateTime? deliveredAt(String code) {
    final v = _box?.get(code);
    if (v is! String) return null;
    final text = (jsonDecode(v) as Map)['delivered'];
    return text is String ? DateTime.parse(text) : null;
  }

  bool isPending(String code) =>
      _box?.get(code) != null && deliveredAt(code) == null;

  Future<void> markPending(String code) async =>
      _box?.put(code, jsonEncode({'delivered': null}));

  /// The date is kept so that past reports can still show the deposit.
  Future<void> markDelivered(String code, DateTime on) async {
    if (!isPending(code)) return;
    await _box?.put(code, jsonEncode({'delivered': on.toIso8601String()}));
  }
}
