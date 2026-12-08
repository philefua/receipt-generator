import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:hive/hive.dart';

import '../accounts_repository.dart';
import '../finance_boxes.dart';
import '../models/fund_account.dart';
import '../opening_balances.dart';
import '../reconciliation.dart';

class ReconciliationPage extends StatefulWidget {
  const ReconciliationPage({super.key});

  @override
  State<ReconciliationPage> createState() => _ReconciliationPageState();
}

class _ReconciliationPageState extends State<ReconciliationPage> {
  Box<dynamic> get box => Hive.box<dynamic>(FinanceBoxes.reconciliationBox);

  String money(int k) => '₦${(k / 100).toStringAsFixed(2)}';

  /// Asks for the named fields. Null when cancelled.
  Future<List<String>?> ask(String title, List<String> labels) async {
    final values = List.filled(labels.length, '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            for (var i = 0; i < labels.length; i++)
              TextField(
                decoration: InputDecoration(labelText: labels[i]),
                onChanged: (v) => values[i] = v,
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
    );
    return ok == true && mounted ? values : null;
  }

  void say(String text) => ScaffoldMessenger.of(context)
      .showSnackBar(SnackBar(content: Text(text)));

  Future<void> add(String id, String name) async {
    final cash = id == FundAccount.cashId;
    final date = await showDatePicker(
        context: context,
        helpText: cash ? 'Date of count' : 'Statement date',
        initialDate: DateTime.now(),
        firstDate: DateTime(2000),
        lastDate: DateTime.now());
    if (date == null || !mounted) return;
    final text = await ask(name, [
      'Balance in your books',
      cash ? 'Cash counted' : 'Balance on bank statement',
      if (!cash) 'Deposits not yet on statement',
      if (!cash) 'Payments not yet on statement',
      'Note (explain any difference)',
    ]);
    if (text == null) return;
    final amounts = [
      for (final t in text.take(text.length - 1)) OpeningBalances.parse(t)
    ];
    if (amounts.contains(null) ||
        text[0].trim().isEmpty ||
        text[1].trim().isEmpty) {
      return say('Enter both balances as numbers.');
    }
    final key = '${DateTime.now().microsecondsSinceEpoch}';
    await box.put(
        key,
        jsonEncode({
          'account': id,
          'name': name,
          'date': date.toIso8601String(),
          'book': amounts[0],
          'actual': amounts[1],
          'inTransit': cash ? 0 : amounts[2],
          'unpresented': cash ? 0 : amounts[3],
          'note': text.last.trim(),
          'voidReason': '',
        }));
    if (mounted) setState(() {});
  }

  Future<void> voidIt(String key, Map<String, dynamic> m) async {
    final text = await ask('Void record', ['Reason']);
    if (text == null) return;
    if (text[0].trim().isEmpty) return say('Enter a reason.');
    await box.put(key, jsonEncode({...m, 'voidReason': text[0].trim()}));
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final accounts = {
      FundAccount.cashId: 'Cash',
      for (final a in AccountsRepository.instance.all())
        if (a.active && a.id != FundAccount.cashId) a.id: a.name,
    };
    final keys = box.keys.cast<String>().toList()
      ..sort((a, b) => b.compareTo(a));
    return Scaffold(
      appBar: AppBar(
        title: const Text('Reconciliation and cash count'),
        actions: [
          PopupMenuButton<String>(
            icon: const Icon(Icons.add),
            onSelected: (id) => add(id, accounts[id]!),
            itemBuilder: (_) => [
              for (final a in accounts.entries)
                PopupMenuItem(value: a.key, child: Text(a.value)),
            ],
          ),
        ],
      ),
      body: ListView(
        children: [
          for (final k in keys)
            Builder(builder: (_) {
              final m =
                  jsonDecode(box.get(k) as String) as Map<String, dynamic>;
              final d = DateTime.parse(m['date'] as String);
              final diff = reconciliationDifference(
                  book: m['book'] as int,
                  actual: m['actual'] as int,
                  inTransit: m['inTransit'] as int,
                  unpresented: m['unpresented'] as int);
              final voided = m['voidReason'] as String;
              return ListTile(
                title: Text('${m['name']} · ${d.day}/${d.month}/${d.year}'),
                subtitle: Text(voided.isNotEmpty
                    ? 'Voided: $voided'
                    : '${diff == 0 ? 'Agrees' : 'Difference ${money(diff)}'}'
                        '  ${m['note']}'),
                trailing: voided.isNotEmpty
                    ? null
                    : TextButton(
                        onPressed: () => voidIt(k, m),
                        child: const Text('Void')),
              );
            }),
        ],
      ),
    );
  }
}
