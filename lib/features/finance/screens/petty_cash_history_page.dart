import 'package:flutter/material.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:intl/intl.dart';

import '../models/petty_cash_topup.dart';
import '../petty_cash_math.dart';
import '../petty_cash_repository.dart';

/// Manager-only list of petty cash top-ups, newest first. A top-up can be
/// voided with a reason but never edited or deleted. Voided ones stay in the
/// list, struck through, and are left out of the float.
class PettyCashHistoryPage extends StatelessWidget {
  final String Function(double) fmt;

  const PettyCashHistoryPage({super.key, required this.fmt});

  @override
  Widget build(BuildContext context) {
    final box = PettyCashRepository.instance.box;
    return Scaffold(
      appBar: AppBar(title: const Text('Petty cash top-ups')),
      body: box == null
          ? const Center(child: Text('Petty cash is not available.'))
          : ValueListenableBuilder<Box<dynamic>>(
              valueListenable: box.listenable(),
              builder: (context, _, child) => _list(context),
            ),
    );
  }

  Widget _list(BuildContext context) {
    final items = PettyCashRepository.instance.all();
    final dayFmt = DateFormat('d MMM yyyy');
    if (items.isEmpty) {
      return const Center(child: Text('No top-ups yet.'));
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
      children: [
        Card(
          child: Column(
            children: [
              for (final t in items) _tile(context, t, dayFmt),
            ],
          ),
        ),
      ],
    );
  }

  Widget _tile(BuildContext context, PettyCashTopUp t, DateFormat dayFmt) {
    final struck = t.isVoided
        ? const TextStyle(decoration: TextDecoration.lineThrough)
        : null;
    return ListTile(
      title: Text(PettyCashSource.label(t.source), style: struck),
      subtitle: Text([
        dayFmt.format(t.date),
        if (t.fromImport) 'Bank statement import',
        if (t.note.isNotEmpty) t.note,
        if (t.isVoided) 'Voided',
      ].join(' \u00B7 ')),
      trailing: Text(fmt(t.amount), style: struck),
      onTap: () => _showDetail(context, t, dayFmt),
    );
  }

  Future<void> _showDetail(
      BuildContext context, PettyCashTopUp t, DateFormat dayFmt) async {
    final when = DateFormat('d MMM yyyy, HH:mm');
    Widget line(String k, String? v) => (v == null || v.isEmpty)
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Text('$k: $v'),
          );
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(PettyCashSource.label(t.source)),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              line('Amount', fmt(t.amount)),
              line('Date', dayFmt.format(t.date)),
              line('Note', t.note),
              line('Saved', when.format(t.createdAt)),
              if (t.fromImport) line('Made by', 'Bank statement import'),
              if (t.isVoided) ...[
                const Divider(),
                line('Voided', when.format(t.voidedAt!)),
                line('Reason', t.voidReason),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Close')),
          if (!t.isVoided)
            TextButton(
              onPressed: () async {
                Navigator.of(ctx).pop();
                await _showVoid(context, t);
              },
              child: const Text('Void'),
            ),
        ],
      ),
    );
  }

  Future<void> _showVoid(BuildContext context, PettyCashTopUp t) async {
    final reasonCtrl = TextEditingController();
    String? error;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('Void top-up'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                  'The top-up stays on record but leaves the petty cash float. This cannot be undone. To correct a mistake, void it and add a new top-up.'),
              const SizedBox(height: 12),
              TextField(
                controller: reasonCtrl,
                autofocus: true,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(
                    labelText: 'Reason (required)', errorText: error),
              ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Cancel')),
            FilledButton(
              onPressed: () async {
                String? result;
                try {
                  result = await PettyCashRepository.instance
                      .voidTopUp(t.id, reasonCtrl.text);
                } catch (_) {
                  result = 'Could not void the top-up. Please try again.';
                }
                if (result == null) {
                  if (ctx.mounted) Navigator.of(ctx).pop();
                } else {
                  setLocal(() => error = result);
                }
              },
              child: const Text('Void top-up'),
            ),
          ],
        ),
      ),
    );
    reasonCtrl.dispose();
  }
}
