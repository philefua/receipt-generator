import 'package:flutter/material.dart';

import '../../finance/accounts_repository.dart';
import '../../finance/models/fund_account.dart';
import '../../finance/obligations.dart';
import '../../finance/screens/pick_dialog.dart';
import '../../finance/statement_settlement.dart';
import '../../finance/tax_payables.dart';
import '../import_review.dart';
import '../import_review_controller.dart';

/// Long-press on a statement row: pay a bill, remit a tax, or undo.
Future<void> settleRow(
    BuildContext context, ImportReviewController c, ReviewRow r) async {
  final links = StatementSettlements.instance;
  final key = c.settlementKey(r);
  final messenger = ScaffoldMessenger.of(context);
  void say(String text) =>
      messenger.showSnackBar(SnackBar(content: Text(text)));

  if (links.isPosted(key)) {
    final ok = await pickOne(context, 'This row paid a bill or tax',
        {'undo': 'Undo that posting'});
    if (ok == null) return;
    await links.undo(key);
    return c.refreshSettlements();
  }
  if (r.alreadyPosted) return say('This row is already posted.');

  final action = await pickOne(context, 'This payment', {
    'bill': 'Pays a bill',
    'typed': 'Already typed on the bill',
    'tax': 'Tax remittance',
  });
  if (action == null || !context.mounted) return;
  final amount = (r.amount * 100).round();
  final date = DateUtils.dateOnly(r.date);
  final bills = ObligationsRepository.instance
      .all()
      .where((o) => o.voidReason.isEmpty && o.kind != Obligation.prepayment);
  String? error;

  if (action == 'typed') {
    final matches = {
      for (final o in bills)
        for (final p in o.payments)
          if (p.amount == amount)
            '${o.id}|${p.date.toIso8601String()}':
                '${o.name}, paid ${p.date.day}/${p.date.month}/${p.date.year}',
    };
    if (matches.isEmpty) return say('No typed payment has this amount.');
    final picked = await pickOne(context, 'Which payment?', matches);
    if (picked == null) return;
    final parts = picked.split('|');
    error = await links.linkBillPayment(key, parts[0],
        date: DateTime.parse(parts[1]), amount: amount);
  } else {
    final choices = action == 'tax'
        ? {for (final t in TaxEntry.taxes) t: t}
        : {
            for (final o in bills)
              if (o.payments.fold(o.amount, (t, p) => t - p.amount) >= amount)
                o.id: '${o.name} (${o.date.day}/${o.date.month}/${o.date.year})'
          };
    if (choices.isEmpty) return say('No unpaid bill is large enough.');
    final target = await pickOne(context, 'Which one?', choices);
    if (target == null || !context.mounted) return;
    final account = await pickOne(context, 'Paid from', {
      for (final a in AccountsRepository.instance.all())
        if (a.active && a.id != FundAccount.cashId) a.id: a.name,
    });
    if (account == null) return;
    error = action == 'tax'
        ? await links.remitTax(key, target,
            date: date, amount: amount, account: account)
        : await links.payBill(key, target,
            date: date, amount: amount, account: account);
  }
  if (error != null) return say(error);
  c.refreshSettlements();
  say('Recorded. This row will not post as an expense.');
}
