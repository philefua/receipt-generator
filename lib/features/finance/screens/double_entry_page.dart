import 'package:flutter/material.dart';
import 'package:hive/hive.dart';

import '../double_entry.dart';
import '../expense_repository.dart';
import '../finance_boxes.dart';
import '../obligations.dart';
import '../tax_payables.dart';

/// A read-only list. Corrections are made on the normal screens.
class DoubleEntryPage extends StatelessWidget {
  const DoubleEntryPage({super.key});

  String show(DatedAmount a) => '${a.label} · '
      '${a.date.day}/${a.date.month}/${a.date.year} · '
      '₦${(a.amount / 100).toStringAsFixed(2)}';

  @override
  Widget build(BuildContext context) {
    final expenseBox = ExpenseRepository.instance.box;
    final bills = ObligationsRepository.instance.all();
    final taxes = [
      for (final v in Hive.box<dynamic>(FinanceBoxes.taxBox).values)
        TaxEntry.decode(v as String)
    ];
    final pairs = likelyDoubles([
      if (expenseBox != null)
        for (final e in expenseBox.values)
          if (!e.isVoided)
            (
              label: 'Expense: ${e.description}',
              date: e.date,
              amount: (e.amount * 100).round(),
            ),
    ], settlementItems(bills, taxes));
    final missing = bills
        .where((o) => o.voidReason.isEmpty && o.category.isEmpty)
        .toList();

    return Scaffold(
      appBar: AppBar(title: const Text('Review double entries')),
      body: ListView(
        children: [
          const ListTile(
              title: Text('Possible double entries'),
              subtitle: Text('Same amount, within 3 days. Nothing is changed '
                  'here: void a true duplicate on its own screen.')),
          if (expenseBox == null)
            const ListTile(title: Text('Expenses could not be read.'))
          else if (pairs.isEmpty)
            const ListTile(title: Text('None found.')),
          for (final (e, i) in pairs)
            Card(
              child: ListTile(title: Text(show(e)), subtitle: Text(show(i))),
            ),
          const Divider(),
          const ListTile(title: Text('Records with no category')),
          if (missing.isEmpty) const ListTile(title: Text('None.')),
          for (final o in missing) ListTile(title: Text(o.name)),
        ],
      ),
    );
  }
}
