import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../../state/app_state_controller.dart';
import '../business_profile_repository.dart';
import '../funds_repository.dart';
import '../models/business_profile.dart';
import '../models/date_text.dart';
import '../models/fund_account.dart';
import '../models/fund_entry.dart';
import '../models/owner_person.dart';
import '../models/petty_cash_out.dart';
import '../owners_repository.dart';

/// Manager-only: the petty cash cash-outs marked "Taken by owner", so each one
/// can be classified as drawings, a dividend or an advance to a director.
/// Reached from the owner funds screen.
///
/// Classifying adds an owner funds entry linked to the cash-out. The cash-out
/// itself is not changed and keeps moving the petty cash float, so the float
/// is never moved twice. To undo, void the entry on the funds screen: the
/// cash-out comes back here as not yet classified.
class OwnerCashOutsPage extends StatefulWidget {
  const OwnerCashOutsPage({super.key});

  @override
  State<OwnerCashOutsPage> createState() => _OwnerCashOutsPageState();
}

class _OwnerCashOutsPageState extends State<OwnerCashOutsPage> {
  static final NumberFormat _moneyFmt = NumberFormat('#,##0.00');

  final _funds = FundsRepository.instance;
  final _owners = OwnersRepository.instance;

  String get _symbol {
    try {
      return context.read<AppStateController>().settings.currencySymbol;
    } catch (_) {
      return '';
    }
  }

  String _money(int minor) => '$_symbol${_moneyFmt.format(minor / 100)}';

  String get _type => BusinessProfileRepository.instance.profile.type;

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _classify(PettyCashCashOut o) async {
    final result = await showDialog<FundSaveResult>(
      context: context,
      builder: (ctx) => _ClassifyDialog(cashOut: o, symbol: _symbol, type: _type),
    );
    if (result == null || !mounted) return;
    _snack(result.warning ?? 'Classified.');
    setState(() {});
  }

  Widget _tile(PettyCashCashOut o, FundEntry? entry) {
    final done = entry != null;
    final person = done ? (_owners.byId(entry.personId)?.name ?? '') : '';
    final lines = <String>[
      ymd(o.date),
      if (o.note.isNotEmpty) o.note,
      if (o.fromImport) 'From a bank statement import',
      done
          ? 'Recorded as ${FundKind.label(entry.kind, _type)}'
              '${person.isEmpty ? '' : ' ($person)'}'
          : 'Not classified yet',
    ];
    return Card(
      child: ListTile(
        isThreeLine: lines.length > 2,
        leading: Icon(done ? Icons.check_circle : Icons.help_outline,
            color: done ? Colors.green : Theme.of(context).colorScheme.error),
        title: Text(_money(o.amountMinor)),
        subtitle: Text(lines.join('\n')),
        trailing: done
            ? null
            : FilledButton(
                onPressed: () => _classify(o),
                child: const Text('Classify')),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final type = _type;
    final kinds = [
      for (final k in FundKind.allowedFor(type))
        if (FundKind.forCashTakenByOwner.contains(k)) k,
    ];
    if (!_funds.isReady || !BusinessType.isValid(type)) {
      return Scaffold(
        appBar: AppBar(title: const Text('Cash taken by owner')),
        body: const Padding(
          padding: EdgeInsets.all(16),
          child: Text(
              'Save the business type first (Business type and people).'),
        ),
      );
    }
    final rows = _funds.ownerCashOuts();
    final open = rows.where((r) => r.entry == null).toList();
    final total = open.fold<int>(0, (s, r) => s + r.cashOut.amountMinor);
    return Scaffold(
      appBar: AppBar(title: const Text('Cash taken by owner')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            'These are the petty cash entries marked "Taken by owner". Say what '
            'each one was: ${kinds.map((k) => FundKind.label(k, type).toLowerCase()).join(', ')}. '
            'Petty cash does not change when you classify one. To undo, void '
            'the entry on the owner funds screen.',
          ),
          const SizedBox(height: 12),
          if (open.isNotEmpty)
            Card(
              child: ListTile(
                title: Text('${open.length} not classified yet'),
                trailing: Text(_money(total),
                    style: const TextStyle(fontWeight: FontWeight.w600)),
              ),
            ),
          if (rows.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 12),
              child: Text('No cash has been marked as taken by the owner.'),
            )
          else
            for (final r in rows) _tile(r.cashOut, r.entry),
        ],
      ),
    );
  }
}

class _ClassifyDialog extends StatefulWidget {
  final PettyCashCashOut cashOut;
  final String symbol;
  final String type;
  const _ClassifyDialog(
      {required this.cashOut, required this.symbol, required this.type});

  @override
  State<_ClassifyDialog> createState() => _ClassifyDialogState();
}

class _ClassifyDialogState extends State<_ClassifyDialog> {
  final _funds = FundsRepository.instance;
  final _owners = OwnersRepository.instance;
  final _noteCtl = TextEditingController();

  String? _kind;
  String? _personId;
  String? _error;
  bool _saving = false;

  @override
  void dispose() {
    _noteCtl.dispose();
    super.dispose();
  }

  List<String> get _kinds => [
        for (final k in FundKind.allowedFor(widget.type))
          if (FundKind.forCashTakenByOwner.contains(k)) k,
      ];

  List<OwnerPerson> _people() {
    final people = _owners.active();
    if (_kind == FundKind.dividend) {
      return [for (final p in people) if (p.hasRole(OwnerRole.shareholder)) p];
    }
    if (_kind == FundKind.directorAdvance) {
      return [for (final p in people) if (p.hasRole(OwnerRole.director)) p];
    }
    return people;
  }

  Future<void> _save() async {
    final kind = _kind;
    final person = _personId;
    if (kind == null) {
      setState(() => _error = 'Choose what it was.');
      return;
    }
    if (person == null || person.isEmpty) {
      setState(() => _error = 'Choose the person.');
      return;
    }
    setState(() {
      _error = null;
      _saving = true;
    });
    final o = widget.cashOut;
    final r = await _funds.add(FundDraft(
      kind: kind,
      date: o.date,
      amount: o.amountMinor / 100.0,
      personId: person,
      accountId: FundAccount.cashId,
      note: _noteCtl.text,
      cashOutId: o.id,
    ));
    if (!mounted) return;
    if (!r.ok) {
      setState(() {
        _saving = false;
        _error = r.error;
      });
      return;
    }
    Navigator.of(context).pop(r);
  }

  @override
  Widget build(BuildContext context) {
    final o = widget.cashOut;
    final money = NumberFormat('#,##0.00').format(o.amountMinor / 100);
    final kind = _kind;
    return AlertDialog(
      title: const Text('Classify cash taken'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('${widget.symbol}$money on ${ymd(o.date)}'
                '${o.note.isEmpty ? '' : '\n${o.note}'}'),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              initialValue: _kind,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'What was it?'),
              items: [
                for (final k in _kinds)
                  DropdownMenuItem(
                      value: k, child: Text(FundKind.label(k, widget.type))),
              ],
              onChanged: (v) => setState(() {
                _kind = v;
                _personId = null;
                _error = null;
              }),
            ),
            if (kind != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(FundKind.help(kind),
                    style: Theme.of(context).textTheme.bodySmall),
              ),
            if (kind != null)
              DropdownButtonFormField<String>(
                key: ValueKey('person_$kind'),
                initialValue: _personId,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Person'),
                items: [
                  for (final p in _people())
                    DropdownMenuItem(value: p.id, child: Text(p.name)),
                ],
                onChanged: (v) => setState(() => _personId = v),
              ),
            TextField(
              controller: _noteCtl,
              maxLength: FundsRepository.maxNoteLength,
              decoration: const InputDecoration(labelText: 'Note (optional)'),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(_error!,
                    style: TextStyle(color: Theme.of(context).colorScheme.error)),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
            onPressed: _saving ? null : () => Navigator.of(context).pop(),
            child: const Text('Cancel')),
        FilledButton(
            onPressed: _saving ? null : _save, child: const Text('Save')),
      ],
    );
  }
}
