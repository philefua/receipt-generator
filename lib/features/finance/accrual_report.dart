import 'package:hive/hive.dart';

import 'accounts_repository.dart';
import 'cash_settlements.dart';
import 'finance_boxes.dart';
import 'finance_repository.dart';
import 'funds_repository.dart';
import 'models/expense_category.dart';
import 'models/fund_entry.dart';
import 'models/fund_account.dart';
import 'obligations.dart';
import 'report_inputs.dart';
import 'tax_payables.dart';

/// Turns bills, prepayments and taxes into report lines: costs when incurred
/// (no cash), and payments when made (cash only), so nothing counts twice.
List<ReportExpense> accrualEntries(
  Iterable<Obligation> bills,
  Iterable<TaxEntry> taxes, {
  required Map<String, ({String name, String group})> categories,
  required String Function(String paidFrom) account,
  required DateTime today,

  /// Expenses people paid out of their own pocket. Each is a cost with no
  /// business cash, like a bill not yet paid.
  Iterable<FundEntry> personalExpenses = const [],
}) {
  final out = <ReportExpense>[];
  void line(String id, DateTime date, int amount, String name,
      {String category = '', String group = 'operating', String? paidFrom}) {
    out.add(ReportExpense(
      id: id,
      date: date,
      categoryId: category,
      categoryName: name,
      group: group,
      amountMinor: amount,
      paidFrom: paidFrom == null ? '' : account(paidFrom),
      description: name,
      enteredBy: '',
      voided: false,
      nonCash: paidFrom == null,
      cashOnly: paidFrom != null,
    ));
  }

  for (final o in bills) {
    if (o.voidReason.isNotEmpty) continue;
    // Stock bought is a purchase: cost of sales takes off the closing count.
    final cat = o.category == Obligation.stockCategory
        ? (name: 'Stock bought on credit', group: 'direct')
        : categories[o.category];
    void cost(DateTime date, int amount) {
      if (cat == null || amount == 0) return;
      line('cost:${o.id}:${date.toIso8601String()}', date, amount, cat.name,
          category: o.category, group: cat.group);
    }

    String from(int i) => i < o.paidFrom.length ? o.paidFrom[i] : '';

    if (o.kind == Obligation.prepayment) {
      line('paid:${o.id}', o.date, o.amount, o.name, paidFrom: from(0));
      var left = o.amount;
      for (var k = 0; k < o.months; k++) {
        final date = DateTime(
            o.date.year, o.date.month + k, k == 0 ? o.date.day : 1);
        if (date.isAfter(today)) break;
        final now = o.balanceAt(date);
        cost(date, left - now);
        left = now;
      }
    } else {
      cost(o.date, o.amount);
      for (var i = 0; i < o.payments.length; i++) {
        line('paid:${o.id}:$i', o.payments[i].date, o.payments[i].amount,
            o.name,
            paidFrom: from(i));
      }
    }
  }
  for (final e in personalExpenses) {
    if (e.isVoided || e.kind != FundKind.paidForBusiness) continue;
    final cat = categories[e.categoryId];
    line('personal:${e.id}', e.date, e.amountMinor,
        cat?.name ?? 'Expense paid by a person',
        category: e.categoryId, group: cat?.group ?? 'operating');
  }
  for (final t in taxes) {
    if (t.voidReason.isNotEmpty) continue;
    if (t.remittance) {
      line('tax:${t.id}', t.date, t.amount, '${t.tax} remittance',
          group: 'non_pnl', paidFrom: t.paidFrom);
    } else if (t.tax == 'Pension') {
      line('tax:${t.id}', t.date, t.amount, 'Employer pension');
    }
  }
  return out;
}

List<ReportExpense> storedAccrualEntries(DateTime today) {
  Iterable<String> read(String name) => Hive.isBoxOpen(name)
      ? Hive.box<dynamic>(name).values.whereType<String>()
      : const [];
  final bills = read(FinanceBoxes.obligationsBox).map(Obligation.decode);
  final taxes = read(FinanceBoxes.taxBox).map(TaxEntry.decode);
  final personal = [
    for (final e in FundsRepository.instance.all())
      if (e.kind == FundKind.paidForBusiness) e
  ];
  if (bills.isEmpty && taxes.isEmpty && personal.isEmpty) return const [];
  return accrualEntries(
    bills,
    taxes,
    today: today,
    personalExpenses: personal,
    categories: {
      for (final g in [
        ExpenseCategory.groupDirect,
        ExpenseCategory.groupOperating
      ])
        for (final c in FinanceRepository.instance.expenseCategories(g))
          c.id: (name: c.name, group: g),
    },
    account: (id) {
      if (id == floatCash || id == FundAccount.cashId) return 'Cash';
      for (final a in AccountsRepository.instance.all()) {
        if (a.id == id) return a.name;
      }
      return 'Not recorded';
    },
  );
}
