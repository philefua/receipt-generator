import 'package:flutter/material.dart';
import 'package:hive/hive.dart';

import '../dividend_withholding.dart';
import '../finance_boxes.dart';
import '../opening_balances.dart';
import '../tax_payables.dart';
import 'pick_dialog.dart';

class TaxPayablesPage extends StatefulWidget {
  const TaxPayablesPage({super.key});

  @override
  State<TaxPayablesPage> createState() => _TaxPayablesPageState();
}

class _TaxPayablesPageState extends State<TaxPayablesPage> {
  Box<dynamic> get box => Hive.box<dynamic>(FinanceBoxes.taxBox);

  String money(int k) => '₦${(k / 100).toStringAsFixed(2)}';
  String day(DateTime d) => '${d.day}/${d.month}/${d.year}';

  void say(String text) => ScaffoldMessenger.of(context)
      .showSnackBar(SnackBar(content: Text(text)));

  Future<void> add(bool remittance) async {
    var tax = TaxEntry.taxes.first;
    var amountText = '';
    var note = '';
    var date = DateUtils.dateOnly(DateTime.now());
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, update) => AlertDialog(
          title: Text(remittance ? 'Record remittance' : 'Record charge'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              DropdownButton<String>(
                value: tax,
                isExpanded: true,
                items: [
                  for (final t in TaxEntry.taxes)
                    DropdownMenuItem(value: t, child: Text(t)),
                ],
                onChanged: (v) => update(() => tax = v!),
              ),
              TextField(
                decoration: const InputDecoration(labelText: 'Amount'),
                onChanged: (v) => amountText = v,
              ),
              TextField(
                decoration:
                    const InputDecoration(labelText: 'Note or reference'),
                onChanged: (v) => note = v,
              ),
              TextButton(
                onPressed: () async {
                  final d = await showDatePicker(
                      context: c,
                      initialDate: date,
                      firstDate: DateTime(2000),
                      lastDate: DateTime.now());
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
    if (ok != true || !mounted) return;
    final amount = OpeningBalances.parse(amountText) ?? 0;
    if (amount <= 0) return say('Enter an amount above zero.');
    var from = '';
    if (remittance) {
      final picked = await pickAccount(context);
      if (picked == null) return;
      from = picked;
    }
    final id = '${DateTime.now().microsecondsSinceEpoch}';
    await box.put(
        id,
        TaxEntry(
                id: id,
                paidFrom: from,
                tax: tax,
                remittance: remittance,
                date: date,
                amount: amount,
                note: note.trim())
            .encode());
    if (mounted) setState(() {});
  }

  Future<void> voidIt(TaxEntry e) async {
    // Tax withheld on a dividend belongs to the dividend payment: voiding only
    // the charge would leave the payment standing and the balance sheet out.
    if (isDividendWithholding(e)) {
      return say('This tax was withheld on a dividend payment. Void the '
          'dividend payment in Director/Shareholder Funds instead.');
    }
    var reason = '';
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Void entry'),
        content: TextField(
          decoration: const InputDecoration(labelText: 'Reason'),
          onChanged: (v) => reason = v,
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Void')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    if (reason.trim().isEmpty) return say('Enter a reason.');
    await box.put(e.id, e.voided(reason.trim()).encode());
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final all = [for (final v in box.values) TaxEntry.decode(v as String)]
      ..sort((a, b) => b.date.compareTo(a.date));
    final today = DateUtils.dateOnly(DateTime.now());
    return Scaffold(
      appBar: AppBar(title: const Text('Tax and pension payables')),
      body: ListView(
        children: [
          for (final t in TaxEntry.taxes)
            ListTile(
              dense: true,
              title: Text('$t payable'),
              trailing: Text(money(TaxEntry.payable(all, t, today))),
            ),
          OverflowBar(
            alignment: MainAxisAlignment.center,
            children: [
              TextButton(
                  onPressed: () => add(false),
                  child: const Text('Add charge')),
              TextButton(
                  onPressed: () => add(true),
                  child: const Text('Add remittance')),
            ],
          ),
          const Divider(),
          for (final e in all)
            ListTile(
              title: Text('${e.tax} ${e.remittance ? 'remittance' : 'charge'}'
                  ' · ${money(e.amount)}'),
              subtitle: Text(e.voidReason.isNotEmpty
                  ? 'Voided: ${e.voidReason}'
                  : '${day(e.date)}  ${e.note}'),
              trailing: e.voidReason.isNotEmpty
                  ? null
                  : TextButton(
                      onPressed: () => voidIt(e), child: const Text('Void')),
            ),
        ],
      ),
    );
  }
}
