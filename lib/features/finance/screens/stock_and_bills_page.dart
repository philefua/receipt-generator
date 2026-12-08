import 'package:flutter/material.dart';
import 'package:hive/hive.dart';

import '../finance_boxes.dart';
import '../finance_repository.dart';
import '../models/expense_category.dart';
import 'pick_dialog.dart';
import '../models/stock_count.dart';
import '../obligations.dart';
import '../opening_balances.dart';

class StockAndBillsPage extends StatefulWidget {
  const StockAndBillsPage({super.key});

  @override
  State<StockAndBillsPage> createState() => _StockAndBillsPageState();
}

class _StockAndBillsPageState extends State<StockAndBillsPage> {
  final repo = ObligationsRepository.instance;
  static const kinds = {
    'stock': 'Stock count',
    Obligation.supplier: 'Supplier bill on credit',
    Obligation.accrual: 'Accrual (owed, no bill yet)',
    Obligation.prepayment: 'Prepayment (e.g. annual rent)',
  };

  String money(int k) => '₦${(k / 100).toStringAsFixed(2)}';
  String day(DateTime d) => '${d.day}/${d.month}/${d.year}';

  /// Asks for the named fields and a date. Null when cancelled.
  Future<(List<String>, DateTime)?> ask(
      String title, List<String> labels) async {
    final values = List.filled(labels.length, '');
    var date = DateUtils.dateOnly(DateTime.now());
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, update) => AlertDialog(
          title: Text(title),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              for (var i = 0; i < labels.length; i++)
                TextField(
                  decoration: InputDecoration(labelText: labels[i]),
                  onChanged: (v) => values[i] = v,
                ),
              TextButton(
                onPressed: () async {
                  final d = await showDatePicker(
                      context: c,
                      initialDate: date,
                      firstDate: DateTime(2000),
                      lastDate: DateTime(2100));
                  if (d != null) update(() => date = d);
                },
                child: Text('Date: ${day(date)}'),
              ),
            ]),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(c, false),
                child: const Text('Cancel')),
            TextButton(
                onPressed: () => Navigator.pop(c, true),
                child: const Text('Save')),
          ],
        ),
      ),
    );
    return ok == true ? (values, date) : null;
  }

  void done(String? error) {
    if (!mounted) return;
    setState(() {});
    if (error != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(error)));
    }
  }

  Future<void> add(String kind) async {
    final stock = kind == 'stock';
    final prepaid = kind == Obligation.prepayment;
    final r = await ask(kinds[kind]!, [
      stock ? 'Note' : 'Supplier or what it is for',
      stock ? 'Value of stock on hand' : 'Amount',
      if (prepaid) 'Months covered',
    ]);
    if (r == null) return;
    final (v, date) = r;
    final amount = OpeningBalances.parse(v[1]);
    if (amount == null || v[1].trim().isEmpty) return done('Check the amount.');
    final now = DateTime.now();
    if (stock) {
      if (amount < 0) return done('Stock cannot be negative.');
      // One count per day: entering the same day again corrects it.
      final key = date.toIso8601String().substring(0, 10);
      await Hive.box<StockCount>(FinanceBoxes.stockCountsBox).put(
          key,
          StockCount(
              id: key,
              date: date,
              value: amount / 100,
              note: v[0],
              createdAt: now));
      return done(null);
    }
    if (!mounted) return;
    final category = await pickCategory();
    if (category == null || !mounted) return;
    var from = '';
    if (prepaid) {
      final picked = await pickAccount(context);
      if (picked == null) return;
      from = picked;
    }
    done(await repo.add(Obligation(
        category: category,
        paidFrom: prepaid ? [from] : const [],
        id: '${now.microsecondsSinceEpoch}',
        kind: kind,
        name: v[0].trim(),
        date: date,
        amount: amount,
        months: prepaid ? int.tryParse(v[2].trim()) ?? 0 : 0)));
  }

  Future<String?> pickCategory() => pickOne(context, 'What is it for?', {
        Obligation.stockCategory: 'Stock bought (not an expense yet)',
        Obligation.assetCategory: 'Equipment or other asset',
        for (final g in [
          ExpenseCategory.groupDirect,
          ExpenseCategory.groupOperating
        ])
          for (final c in FinanceRepository.instance
              .expenseCategories(g, includeArchived: false))
            c.id: c.name,
      });

  Future<void> act(Obligation o, String action) async {
    if (action == 'category') {
      final c = await pickCategory();
      if (c != null) await repo.setCategory(o, c);
      return done(null);
    }
    final paying = action == 'pay';
    final r = await ask(paying ? 'Record payment' : 'Void',
        [paying ? 'Amount paid' : 'Reason']);
    if (r == null) return;
    if (!paying) return done(await repo.voidIt(o, r.$1[0]));
    if (!mounted) return;
    final from = await pickAccount(context);
    if (from == null) return;
    done(await repo.pay(o, r.$2, OpeningBalances.parse(r.$1[0]) ?? 0,
        from: from));
  }

  @override
  Widget build(BuildContext context) {
    final today = DateUtils.dateOnly(DateTime.now());
    final counts = Hive.box<StockCount>(FinanceBoxes.stockCountsBox)
        .values
        .toList()
      ..sort((a, b) => b.date.compareTo(a.date));
    return Scaffold(
      appBar: AppBar(
        title: const Text('Stock, bills and prepayments'),
        actions: [
          PopupMenuButton<String>(
            icon: const Icon(Icons.add),
            onSelected: add,
            itemBuilder: (_) => [
              for (final k in kinds.entries)
                PopupMenuItem(value: k.key, child: Text(k.value)),
            ],
          ),
        ],
      ),
      body: ListView(
        children: [
          for (final o in repo.all())
            ListTile(
              title: Text('${o.name} · ${kinds[o.kind]}'),
              subtitle: Text(o.voidReason.isNotEmpty
                  ? 'Voided: ${o.voidReason}'
                  : '${o.category.isEmpty ? 'NO CATEGORY · ' : ''}'
                      '${day(o.date)} · ${money(o.amount)} · '
                      'Balance ${money(o.balanceAt(today))}'),
              trailing: o.voidReason.isNotEmpty
                  ? null
                  : PopupMenuButton<String>(
                      onSelected: (a) => act(o, a),
                      itemBuilder: (_) => [
                        if (o.kind != Obligation.prepayment)
                          const PopupMenuItem(
                              value: 'pay', child: Text('Record payment')),
                        const PopupMenuItem(
                            value: 'category', child: Text('Set category')),
                        const PopupMenuItem(
                            value: 'void', child: Text('Void')),
                      ],
                    ),
            ),
          for (final c in counts)
            ListTile(
              title: Text('Stock count ${day(c.date)}'),
              subtitle: Text('₦${c.value.toStringAsFixed(2)}  ${c.note}'),
            ),
        ],
      ),
    );
  }
}
