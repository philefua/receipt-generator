import 'package:flutter/material.dart';

import '../balance_sheet.dart';
import '../balance_sheet_builder.dart';
import '../business_profile_repository.dart';
import '../models/business_profile.dart';
import '../opening_balances.dart';
import '../owners_repository.dart';
import '../statements.dart';

/// Changes in equity and cash flow, from the opening date to today.
class StatementsPage extends StatelessWidget {
  final OpeningBalances opening;
  const StatementsPage({super.key, required this.opening});

  @override
  Widget build(BuildContext context) {
    final p = buildPosition(opening);
    final today = DateUtils.dateOnly(DateTime.now());
    final equity = p.sheet.equity;
    final type = BusinessProfileRepository.instance.profile.type;

    // One block for each equity item: start, movement and today.
    final starts = {
      'Share capital': opening.kobo[OpeningBalances.capital] ?? 0,
      'Capital': opening.kobo.entries
          .where((e) => e.key.startsWith('capital'))
          .fold(0, (t, e) => t + e.value),
      'Share premium': opening.kobo['share_premium'] ?? 0,
      'Deposit for shares': opening.kobo['share_deposit'] ?? 0,
    };
    final retained = {
      for (final e in equity.entries)
        if (!starts.containsKey(e.key) && e.key != 'Capital contributions')
          e.key: e.value,
    };
    final blocks = <String, Map<String, int>>{
      if (type == BusinessType.partnership)
        for (final person in OwnersRepository.instance.all())
          'Partner: ${person.name}': partnerEquity(
              p.funds,
              person.id,
              opening.kobo['capital:${person.id}'] ?? 0,
              opening.date,
              today)
      else ...{
        for (final e in equity.entries)
          if (starts.containsKey(e.key))
            e.key: {
              'At start': starts[e.key]!,
              'Movement': e.value - starts[e.key]!,
              'Today': e.value,
            },
        'Capital contributions': {
          'Today': equity['Capital contributions'] ?? 0
        },
      },
      type == BusinessType.partnership
          ? 'Profit not yet shared'
          : 'Retained earnings': {
        ...retained,
        // Partners' drawings are already shown against each partner.
        if (type == BusinessType.partnership) 'Less drawings and dividends': 0,
        'Today': BalanceSheet.total(retained) -
            (type == BusinessType.partnership
                ? retained['Less drawings and dividends'] ?? 0
                : 0),
      },
    };

    final c = p.data.cashflow;
    final flow = cashFlow(
      operating: c.netOperatingMinor,
      investing: c.netInvestingMinor,
      financing: c.netFinancingMinor,
      fund: (kind) => fundTotal(p.funds, kind, opening.date, today),
    );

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
