import 'package:flutter/material.dart';

import '../balance_sheet.dart';
import '../balance_sheet_builder.dart';
import '../opening_balances.dart';
import 'statements_page.dart';

/// The position today, built from the opening date onwards.
class BalanceSheetPage extends StatelessWidget {
  const BalanceSheetPage({super.key});

  @override
  Widget build(BuildContext context) {
    final opening = OpeningBalancesRepository.instance.confirmed;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Balance sheet (today)'),
        actions: [
          if (opening != null)
            TextButton(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => StatementsPage(opening: opening))),
              child: const Text('Equity and cash flow'),
            ),
        ],
      ),
      body: opening == null
          ? const Center(child: Text('Confirm your opening balances first.'))
          : _sheet(context, opening),
    );
  }

  Widget _sheet(BuildContext context, OpeningBalances opening) {
    final position = buildPosition(opening);
    final sheet = position.sheet;
    final warnings = position.warnings;

    String money(int k) => '₦${(k / 100).toStringAsFixed(2)}';
    List<Widget> section(String title, Map<String, int> lines) => [
          ListTile(
              title: Text(title,
                  style: const TextStyle(fontWeight: FontWeight.bold)),
              trailing: Text(money(BalanceSheet.total(lines)))),
          for (final e in lines.entries)
            if (e.value != 0)
              ListTile(
                  dense: true,
                  title: Text(e.key),
                  trailing: Text(money(e.value))),
        ];

    return ListView(
      children: [
        if (sheet.difference != 0)
          ListTile(
            tileColor: Theme.of(context).colorScheme.errorContainer,
            title: Text('Does not balance by ${money(sheet.difference)}'),
            subtitle: const Text('Assets less liabilities and equity. '
                'Nothing has been added to hide it.'),
          ),
        for (final w in warnings)
          ListTile(leading: const Icon(Icons.warning), title: Text(w)),
        ...section('Assets', sheet.assets),
        ...section('Liabilities', sheet.liabilities),
        ...section('Equity', sheet.equity),
      ],
    );
  }
}
