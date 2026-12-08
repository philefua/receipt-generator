import 'dart:convert';

import 'package:hive/hive.dart';

import 'finance_boxes.dart';
import 'obligations.dart';
import 'tax_payables.dart';

/// Statement debits that pay a bill or a tax. They record a settlement, never
/// an expense. [rowKey] identifies the statement row, so reopening the same
/// statement finds it again.
class StatementSettlements {
  StatementSettlements._();
  static final instance = StatementSettlements._();

  Box<dynamic> get _links =>
      Hive.box<dynamic>(FinanceBoxes.settlementLinksBox);
  Box<dynamic> get _bills => Hive.box<dynamic>(FinanceBoxes.obligationsBox);
  Box<dynamic> get _tax => Hive.box<dynamic>(FinanceBoxes.taxBox);

  bool isPosted(String rowKey) =>
      Hive.isBoxOpen(FinanceBoxes.settlementLinksBox) &&
      _links.get(rowKey) != null;

  Obligation? _bill(String id) {
    final v = _bills.get(id);
    return v is String ? Obligation.decode(v) : null;
  }

  Future<void> _link(String rowKey, Map<String, Object> m) =>
      _links.put(rowKey, jsonEncode(m));

  Future<String?> payBill(String rowKey, String billId,
      {required DateTime date,
      required int amount,
      required String account}) async {
    if (isPosted(rowKey)) return 'This row is already posted.';
    final bill = _bill(billId);
    if (bill == null) return 'The bill was not found.';
    final error = await ObligationsRepository.instance
        .pay(bill, date, amount, from: account);
    if (error != null) return error;
    await _link(rowKey, {
      'bill': billId,
      'date': date.toIso8601String(),
      'amount': amount,
      'created': true,
    });
    return null;
  }

  /// Ties the row to a payment already typed on the bill, adding nothing.
  Future<String?> linkBillPayment(String rowKey, String billId,
      {required DateTime date, required int amount}) async {
    if (isPosted(rowKey)) return 'This row is already posted.';
    final found = _bill(billId)
            ?.payments
            .where((p) => p.date == date && p.amount == amount)
            .length ??
        0;
    final taken = _links.values.where((v) {
      final m = jsonDecode(v as String) as Map;
      return m['bill'] == billId &&
          m['date'] == date.toIso8601String() &&
          m['amount'] == amount;
    }).length;
    if (found <= taken) return 'No unlinked payment matches.';
    await _link(rowKey, {
      'bill': billId,
      'date': date.toIso8601String(),
      'amount': amount,
      'created': false,
    });
    return null;
  }

  Future<String?> remitTax(String rowKey, String tax,
      {required DateTime date,
      required int amount,
      required String account}) async {
    if (isPosted(rowKey)) return 'This row is already posted.';
    if (!TaxEntry.taxes.contains(tax) || amount <= 0) {
      return 'Check the tax and amount.';
    }
    final id = 'statement:$rowKey';
    await _tax.put(
        id,
        TaxEntry(
                id: id,
                tax: tax,
                remittance: true,
                date: date,
                amount: amount,
                paidFrom: account,
                note: 'From bank statement')
            .encode());
    await _link(rowKey, {'tax': id, 'created': true});
    return null;
  }

  /// Reverses only what posting added.
  Future<void> undo(String rowKey) async {
    final v = _links.get(rowKey);
    if (v is! String) return;
    final m = jsonDecode(v) as Map;
    if (m['tax'] != null) {
      final e = TaxEntry.decode(_tax.get(m['tax']) as String);
      await _tax.put(e.id, e.voided('Statement posting undone').encode());
    } else if (m['created'] == true) {
      final bill = _bill(m['bill'] as String);
      if (bill != null) {
        final payments = [...bill.payments];
        final i = payments.lastIndexWhere((p) =>
            p.date.toIso8601String() == m['date'] && p.amount == m['amount']);
        if (i >= 0) {
          final froms = [...bill.paidFrom];
          if (i < froms.length) froms.removeAt(i);
          payments.removeAt(i);
          await _bills.put(bill.id,
              bill.copy(payments: payments, paidFrom: froms).encode());
        }
      }
    }
    await _links.delete(rowKey);
  }
}
