import 'package:flutter/material.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:intl/intl.dart';

import '../models/petty_cash_out.dart';
import '../models/petty_cash_topup.dart';
import '../petty_cash_math.dart';
import '../petty_cash_repository.dart';

/// Manager-only list of petty cash entries, newest first: the cash put in
/// (top-ups) and the cash taken out (banked, taken by the owner, other). An
/// entry can be voided with a reason but never edited or deleted. Voided ones
/// stay in the list, struck through, and are left out of the float. Cash sales
/// are added to the float automatically and are not listed here: they are the
/// receipts.
class PettyCashHistoryPage extends StatelessWidget {
  final String Function(double) fmt;

  const PettyCashHistoryPage({super.key, required this.fmt});

  @override
  Widget build(BuildContext context) {
    final box = PettyCashRepository.instance.box;
    return Scaffold(
      appBar: AppBar(title: const Text('Petty cash history')),
      body: box == null
          ? const Center(child: Text('Petty cash is not available.'))
          : ValueListenableBuilder<Box<dynamic>>(
              valueListenable: box.listenable(),
              builder: (context, _, child) => _list(context),
            ),
    );
  }

  Widget _list(BuildContext context) {
    final repo = PettyCashRepository.instance;
    final dayFmt = DateFormat('d MMM yyyy');
    final rows = <_Row>[
      for (final t in repo.all())
        _Row(t.date, t.createdAt, _topUpTile(context, t, dayFmt)),
      for (final o in repo.allCashOuts())
        _Row(o.date, o.createdAt, _cashOutTile(context, o, dayFmt)),
    ]..sort((a, c) {
        final d = c.date.compareTo(a.date);
        return d != 0 ? d : c.createdAt.compareTo(a.createdAt);
      });
    if (rows.isEmpty) {
      return const Center(child: Text('Nothing yet.'));
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
      children: [
        Card(
          child: Column(
            children: [for (final r in rows) r.tile],
          ),
        ),
      ],
    );
  }

  static const TextStyle _struck =
      TextStyle(decoration: TextDecoration.lineThrough);

  Widget _topUpTile(BuildContext context, PettyCashTopUp t, DateFormat dayFmt) {
    final struck = t.isVoided ? _struck : null;
    return ListTile(
      title: Text('In: ${PettyCashSource.label(t.source)}', style: struck),
      subtitle: Text([
        dayFmt.format(t.date),
        if (t.fromImport) 'Bank statement import',
        if (t.note.isNotEmpty) t.note,
        if (t.isVoided) 'Voided',
      ].join(' · ')),
      trailing: Text(fmt(t.amount), style: struck),
      onTap: () => _showTopUpDetail(context, t, dayFmt),
    );
  }

  Widget _cashOutTile(
      BuildContext context, PettyCashCashOut o, DateFormat dayFmt) {
    final struck = o.isVoided ? _struck : null;
    return ListTile(
      title: Text('Out: ${CashOutReason.label(o.reason)}', style: struck),
      subtitle: Text([
        dayFmt.format(o.date),
        if (o.note.isNotEmpty) o.note,
        if (o.isVoided) 'Voided',
      ].join(' · ')),
      trailing: Text('-${fmt(o.amount)}', style: struck),
      onTap: () => _showCashOutDetail(context, o, dayFmt),
    );
  }

  Widget _line(String k, String? v) => (v == null || v.isEmpty)
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Text('$k: $v'),
        );

  Future<void> _showTopUpDetail(
      BuildContext context, PettyCashTopUp t, DateFormat dayFmt) async {
    final when = DateFormat('d MMM yyyy, HH:mm');
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(PettyCashSource.label(t.source)),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              _line('Amount', fmt(t.amount)),
              _line('Date', dayFmt.format(t.date)),
              _line('Note', t.note),
              _line('Saved', when.format(t.createdAt)),
              if (t.fromImport) _line('Made by', 'Bank statement import'),
              if (t.isVoided) ...[
                const Divider(),
                _line('Voided', when.format(t.voidedAt!)),
                _line('Reason', t.voidReason),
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
                await _showVoid(
                  context,
                  title: 'Void top-up',
                  explain:
                      'The top-up stays on record but leaves the petty cash float. This cannot be undone. To correct a mistake, void it and add a new top-up.',
                  onVoid: (reason) =>
                      PettyCashRepository.instance.voidTopUp(t.id, reason),
                );
              },
              child: const Text('Void'),
            ),
        ],
      ),
    );
  }

  Future<void> _showCashOutDetail(
      BuildContext context, PettyCashCashOut o, DateFormat dayFmt) async {
    final when = DateFormat('d MMM yyyy, HH:mm');
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Out: ${CashOutReason.label(o.reason)}'),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              _line('Amount', fmt(o.amount)),
              _line('Date', dayFmt.format(o.date)),
              _line('Note', o.note),
              _line('Saved', when.format(o.createdAt)),
              if (o.isVoided) ...[
                const Divider(),
                _line('Voided', when.format(o.voidedAt!)),
                _line('Reason', o.voidReason),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Close')),
          if (!o.isVoided)
            TextButton(
              onPressed: () async {
                Navigator.of(ctx).pop();
                await _showVoid(
                  context,
                  title: 'Void cash-out',
                  explain:
                      'The entry stays on record but the cash goes back into the petty cash float. This cannot be undone. To correct a mistake, void it and add a new entry.',
                  onVoid: (reason) =>
                      PettyCashRepository.instance.voidCashOut(o.id, reason),
                );
              },
              child: const Text('Void'),
            ),
        ],
      ),
    );
  }

  Future<void> _showVoid(
    BuildContext context, {
    required String title,
    required String explain,
    required Future<String?> Function(String reason) onVoid,
  }) async {
    final reasonCtrl = TextEditingController();
    String? error;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text(title),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(explain),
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
                  result = await onVoid(reasonCtrl.text);
                } catch (_) {
                  result = 'Could not void it. Please try again.';
                }
                if (result == null) {
                  if (ctx.mounted) Navigator.of(ctx).pop();
                } else {
                  setLocal(() => error = result);
                }
              },
              child: Text(title),
            ),
          ],
        ),
      ),
    );
    reasonCtrl.dispose();
  }
}

class _Row {
  final DateTime date;
  final DateTime createdAt;
  final Widget tile;

  const _Row(this.date, this.createdAt, this.tile);
}
