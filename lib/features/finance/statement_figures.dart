import 'package:flutter/material.dart' show DateUtils;

import 'balance_sheet.dart';
import 'balance_sheet_builder.dart';
import 'business_profile_repository.dart';
import 'models/business_profile.dart';
import 'opening_balances.dart';
import 'owners_repository.dart';
import 'statements.dart';

/// Changes in equity and cash flow, for the screen and the Excel export.
({Map<String, Map<String, int>> blocks, Map<String, int> flow})
    statementFigures(Position p, OpeningBalances opening) {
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

  return (blocks: blocks, flow: flow);
}

/// Extra Excel sheets. Empty unless the period is still running and opening
/// balances are confirmed, because only today's position can be worked out.
Map<String, Map<String, int>> statementSheets(DateTime reportEnd) {
  final opening = OpeningBalancesRepository.instance.confirmed;
  if (opening == null ||
      reportEnd.isBefore(DateUtils.dateOnly(DateTime.now()))) {
    return const {};
  }
  final p = buildPosition(opening);
  final figures = statementFigures(p, opening);
  final sheet = p.sheet;
  return {
    'Balance Sheet': {
      for (final e in sheet.assets.entries) 'Asset: ${e.key}': e.value,
      'Total assets': BalanceSheet.total(sheet.assets),
      for (final e in sheet.liabilities.entries)
        'Liability: ${e.key}': e.value,
      'Total liabilities': BalanceSheet.total(sheet.liabilities),
      for (final e in sheet.equity.entries) 'Equity: ${e.key}': e.value,
      'Total equity': BalanceSheet.total(sheet.equity),
      'DIFFERENCE (should be nil)': sheet.difference,
    },
    'Changes in Equity': {
      for (final b in figures.blocks.entries)
        for (final e in b.value.entries) '${b.key}: ${e.key}': e.value,
    },
    'Cash Flow since Opening': figures.flow,
  };
}
