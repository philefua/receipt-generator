import 'package:flutter/material.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:intl/intl.dart';

import '../../../models/receipt.dart';
import '../balance_repository.dart';
import '../expense_repository.dart';
import '../petty_cash_repository.dart';
import '../screens/petty_cash_history_page.dart';
import 'petty_cash_form.dart';
import 'petty_cash_out_form.dart';

/// The petty cash float and its "Add cash to petty cash" button, for the top
/// of the manager Expenses list. Manager only: the Expenses page sits behind
/// the manager password and the cashier side never shows this.
///
/// The float is the top-ups plus the cash sales (added automatically from the
/// receipts), minus the cash-outs, minus every expense paid from Cash. It can
/// go negative; then a warning shows, and nothing is blocked.
class PettyCashCard extends StatelessWidget {
  final String Function(double) fmt;

  const PettyCashCard({super.key, required this.fmt});

  void _showAdd(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(
            16, 16, 16, 16 + MediaQuery.of(ctx).viewInsets.bottom),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Add cash to petty cash',
                  style: Theme.of(ctx).textTheme.titleMedium),
              const SizedBox(height: 4),
              Text(
                'Use this for cash that did not come from sales, such as a bank '
                'withdrawal. Cash sales are added automatically. This is not an '
                'expense and does not change profit.',
                style: Theme.of(ctx).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              PettyCashTopUpForm(onSaved: () => Navigator.of(ctx).pop()),
            ],
          ),
        ),
      ),
    );
  }

  void _showCashOut(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(
            16, 16, 16, 16 + MediaQuery.of(ctx).viewInsets.bottom),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Take cash out of petty cash',
                  style: Theme.of(ctx).textTheme.titleMedium),
              const SizedBox(height: 4),
              Text(
                'Use this when cash leaves the float and is not an expense: '
                'banked, or taken by the owner. An expense goes on the '
                'Expenses page instead, so it reaches your reports.',
                style: Theme.of(ctx).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              PettyCashOutForm(onSaved: () => Navigator.of(ctx).pop()),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _changeStart(BuildContext context, DateTime current) async {
    final today = PettyCashRepository.dateOnly(DateTime.now());
    final picked = await showDatePicker(
      context: context,
      initialDate: current.isAfter(today) ? today : current,
      firstDate: DateTime(2020),
      lastDate: today,
      helpText: 'Count cash sales from',
    );
    if (picked == null) return;
    final error = await PettyCashRepository.instance.setAutoSalesFrom(picked);
    if (!context.mounted) return;
    if (error != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error)));
    }
  }

  void _openHistory(BuildContext context) {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => PettyCashHistoryPage(fmt: fmt),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final repo = PettyCashRepository.instance;
    final petty = repo.box;
    final expenses = ExpenseRepository.instance.box;
    if (petty == null || expenses == null) return const SizedBox.shrink();

    Box<Receipt>? receipts;
    try {
      if (Hive.isBoxOpen(BalanceRepository.receiptsBoxName)) {
        receipts = Hive.box<Receipt>(BalanceRepository.receiptsBoxName);
      }
    } catch (_) {
      receipts = null;
    }

    final theme = Theme.of(context);
    final dayFmt = DateFormat('d MMM yyyy');
    return ListenableBuilder(
      listenable: Listenable.merge([
        petty.listenable(),
        expenses.listenable(),
        if (receipts != null) receipts.listenable(),
      ]),
      builder: (context, _) {
        final started = repo.hasStarted;
        final balance = repo.balanceMinor();
        final negative = started && balance != null && balance < 0;
        final from = repo.autoSalesFrom;
        return Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Petty cash', style: theme.textTheme.titleMedium),
                const SizedBox(height: 8),
                if (!started)
                  Text(
                    'Petty cash has not been started. Add the cash you set '
                    'aside. After that, cash sales, loans received in Cash and '
                    'director or shareholder money paid in Cash are added '
                    'automatically, and anything paid in Cash draws it down.',
                    style: theme.textTheme.bodyMedium,
                  )
                else if (balance != null) ...[
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Float balance'),
                      Text(
                        fmt(balance / 100.0),
                        style: theme.textTheme.titleLarge?.copyWith(
                          color: negative ? theme.colorScheme.error : null,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                  if (from != null) ...[
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Cash sales are added automatically from '
                            '${dayFmt.format(from)}.',
                            style: theme.textTheme.bodySmall,
                          ),
                        ),
                        TextButton(
                          onPressed: () => _changeStart(context, from),
                          child: const Text('Change'),
                        ),
                      ],
                    ),
                  ],
                  if (negative) ...[
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.errorContainer,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        'The payments made in Cash and the cash taken out are '
                        'more than the cash that went in. Add the missing '
                        'top-up, or check for an entry that should not be Cash. '
                        'Nothing is blocked.',
                        style: TextStyle(
                            color: theme.colorScheme.onErrorContainer),
                      ),
                    ),
                  ],
                ],
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    FilledButton.icon(
                      onPressed: () => _showAdd(context),
                      icon: const Icon(Icons.add),
                      label: const Text('Add cash to petty cash'),
                    ),
                    if (started)
                      OutlinedButton.icon(
                        onPressed: () => _showCashOut(context),
                        icon: const Icon(Icons.remove),
                        label: const Text('Take cash out'),
                      ),
                    TextButton(
                      onPressed: () => _openHistory(context),
                      child: const Text('History'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
