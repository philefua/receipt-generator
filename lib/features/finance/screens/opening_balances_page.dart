import 'package:flutter/material.dart';

import '../accounts_repository.dart';
import '../business_profile_repository.dart';
import '../models/business_profile.dart';
import '../models/fund_account.dart';
import '../owners_repository.dart';
import '../opening_balances.dart';

class OpeningBalancesPage extends StatefulWidget {
  const OpeningBalancesPage({super.key});

  @override
  State<OpeningBalancesPage> createState() => _OpeningBalancesPageState();
}

class _OpeningBalancesPageState extends State<OpeningBalancesPage> {
  final repo = OpeningBalancesRepository.instance;
  final fields = <String, TextEditingController>{};
  final labels = <String, String>{};
  late DateTime date;

  @override
  void initState() {
    super.initState();
    final profile = BusinessProfileRepository.instance.profile;
    final company = profile.type == BusinessType.limited;
    final saved = repo.confirmed ?? repo.draft;
    labels.addAll({
      OpeningBalances.cash: 'Cash',
      for (final a in AccountsRepository.instance.all())
        if (a.id != FundAccount.cashId &&
            (a.active ||
                (saved?.kobo.containsKey('bank:${a.id}') ?? false)))
          'bank:${a.id}': 'Bank: ${a.name}',
      OpeningBalances.stock: 'Stock',
      OpeningBalances.fixedAssets: 'Fixed assets (book value)',
      OpeningBalances.receivables: 'Receivables (owed to you)',
      OpeningBalances.payables: 'Payables (you owe)',
      OpeningBalances.loans: 'Loans outstanding',
      if (profile.type == BusinessType.partnership)
        for (final p in OwnersRepository.instance.active())
          'capital:${p.id}': 'Capital: ${p.name}'
      else
        OpeningBalances.capital:
            company ? 'Share capital' : "Owner's capital",
      if (company) 'share_premium': 'Share premium',
      if (company) 'share_deposit': 'Deposit for shares',
      if (company) OpeningBalances.retained: 'Retained earnings (- for loss)',
    });
    // Keep any saved line that is no longer offered, so nothing is dropped.
    for (final k in saved?.kobo.keys ?? const <String>[]) {
      labels.putIfAbsent(k, () => 'Other saved amount ($k)');
    }
    for (final k in labels.keys) {
      final v = saved?.kobo[k] ?? 0;
      fields[k] = TextEditingController(
          text: v == 0 ? '' : (v / 100).toStringAsFixed(2));
    }
    // First day of the current financial year; the user may change it.
    final now = DateTime.now();
    final start = profile.yearEndMonth % 12 + 1;
    date = saved?.date ??
        DateTime(now.month >= start ? now.year : now.year - 1, start);
  }

  @override
  void dispose() {
    for (final c in fields.values) {
      c.dispose();
    }
    super.dispose();
  }

  OpeningBalances get entered => OpeningBalances(date, {
        for (final e in fields.entries)
          e.key: OpeningBalances.parse(e.value.text) ?? 0,
      });

  void say(String text) => ScaffoldMessenger.of(context)
      .showSnackBar(SnackBar(content: Text(text)));

  Future<void> save(bool confirm) async {
    if (fields.values.any((c) => OpeningBalances.parse(c.text) == null)) {
      return say('Check the amounts: numbers only, up to 2 decimals.');
    }
    final error = await repo.save(entered, confirm: confirm);
    if (!mounted) return;
    setState(() {});
    say(error ?? (confirm ? 'Confirmed.' : 'Draft saved.'));
  }

  Future<void> voidIt() async {
    var reason = '';
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Void opening balances'),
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
    if (ok != true) return;
    final error = await repo.voidConfirmed(reason);
    if (!mounted) return;
    setState(() {});
    say(error ?? 'Voided. You can edit and confirm again.');
  }

  String money(int k) => '₦${(k / 100).toStringAsFixed(2)}';

  @override
  Widget build(BuildContext context) {
    final locked = repo.confirmed != null;
    final v = entered;
    return Scaffold(
      appBar: AppBar(title: const Text('Opening balances')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ListTile(
              title: Text('Date: ${date.day}/${date.month}/${date.year}'),
              trailing: const Icon(Icons.calendar_today),
              onTap: locked
                  ? null
                  : () async {
                      final d = await showDatePicker(
                          context: context,
                          initialDate: date,
                          firstDate: DateTime(2000),
                          lastDate: DateTime(2100));
                      if (d != null && mounted) setState(() => date = d);
                    },
            ),
            for (final e in labels.entries)
              TextField(
                controller: fields[e.key],
                enabled: !locked,
                keyboardType: const TextInputType.numberWithOptions(
                    decimal: true, signed: true),
                decoration: InputDecoration(labelText: e.value),
                onChanged: (_) => setState(() {}),
              ),
            const SizedBox(height: 16),
            Text('Assets: ${money(v.assets)}'),
            Text('Liabilities and equity: ${money(v.liabilitiesAndEquity)}'),
            Text('Difference: ${money(v.difference)}'),
            const SizedBox(height: 16),
            if (locked)
              OutlinedButton(
                  onPressed: voidIt, child: const Text('Void with reason'))
            else ...[
              OutlinedButton(
                  onPressed: () => save(false),
                  child: const Text('Save draft')),
              FilledButton(
                  onPressed: v.difference == 0 ? () => save(true) : null,
                  child: const Text('Confirm')),
            ],
          ],
        ),
      ),
    );
  }
}
