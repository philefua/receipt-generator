import 'package:flutter/material.dart';

import '../accounts_repository.dart';
import '../cash_settlements.dart';
import '../models/fund_account.dart';

/// A list to choose one key from. Null when dismissed.
Future<String?> pickOne(
        BuildContext context, String title, Map<String, String> choices) =>
    showDialog<String>(
      context: context,
      builder: (c) => SimpleDialog(
        title: Text(title),
        children: [
          for (final e in choices.entries)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(c, e.key),
              child: Text(e.value),
            ),
        ],
      ),
    );

Future<String?> pickAccount(BuildContext context) =>
    pickOne(context, 'Paid from', {
      floatCash: 'Cash (petty cash)',
      for (final a in AccountsRepository.instance.all())
        if (a.active && a.id != FundAccount.cashId) a.id: a.name,
    });
