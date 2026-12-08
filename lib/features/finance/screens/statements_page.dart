import 'package:flutter/material.dart';

import '../balance_sheet_builder.dart';
import '../opening_balances.dart';
import '../statement_figures.dart';

/// Changes in equity and cash flow, from the opening date to today.
class StatementsPage extends StatelessWidget {
  final OpeningBalances opening;
  const StatementsPage({super.key, required this.opening});

  @override
  Widget build(BuildContext context) {
    final p = buildPosition(opening);
    final (:blocks, :flow) = statementFigures(p, opening);
    final c = p.data.cashflow;

    Widget heading(String t) => ListTile(
        title: Text(t, style: const TextStyle(fontWeight: FontWeight.bold)));
    Widget line(String t, int k) => ListTile(
        dense: true,
        title: Text(t),
        trailing: Text('₦${(k / 100).toStringAsFixed(2)}'));

    return Scaffold(
      appBar: AppBar(title: const Text('Equity and cash flow')),
      body: ListView(
        children: [
          heading('Changes in equity'),
          for (final b in blocks.entries) ...[
            heading(b.key),
            for (final e in b.value.entries) line(e.key, e.value),
          ],
          const Divider(),
          heading('Cash flow since the opening date'),
          for (final e in flow.entries) line(e.key, e.value),
          if (c.otherPettyInMinor != 0 || c.otherPettyOutMinor != 0)
            const ListTile(
                leading: Icon(Icons.warning),
                title: Text('Some petty cash entries are marked "Other" and '
                    'are not in these three headings.')),
        ],
      ),
    );
  }
}
