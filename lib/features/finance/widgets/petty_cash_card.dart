import 'package:flutter/material.dart';
import 'package:hive_flutter/hive_flutter.dart';

import '../expense_repository.dart';
import '../petty_cash_repository.dart';
import '../screens/petty_cash_history_page.dart';
import 'petty_cash_form.dart';

/// The petty cash float and its "Add cash to petty cash" button, for the top
/// of the manager Expenses list. Manager only: the Expenses page sits behind
/// the manager password and the cashier side never shows this.
///
/// The float is the top-ups minus every expense paid from Cash. It can go
/// negative; then a warning shows, and nothing is blocked.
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
                'Use this to move cash from the till into the float. It is not '
                'an expense and does not change profit.',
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

    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([petty.listenable(), expenses.listenable()]),
      builder: (context, _) {
        final started = repo.hasStarted;
        final balance = repo.balanceMinor();
        final negative = started && balance != null && balance < 0;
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
                    'aside, and expenses paid from Cash will draw it down.',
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
                  if (negative) ...[
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.errorContainer,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        'The expenses paid from Cash are more than the cash put '
                        'into petty cash. Add the missing top-up, or check for '
                        'an entry that should not be Cash. Nothing is blocked.',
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
                    TextButton(
                      onPressed: () => _openHistory(context),
                      child: const Text('Top-up history'),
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
