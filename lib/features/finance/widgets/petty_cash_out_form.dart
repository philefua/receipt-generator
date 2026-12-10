import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../finance_repository.dart';
import '../petty_cash_math.dart';
import '../petty_cash_repository.dart';

/// "Take cash out of petty cash": date, amount, where it went (banked, taken
/// by the owner, other), optional note. For cash that leaves the float and is
/// not an expense. An expense is logged on the Expenses page instead.
/// Manager only, because it is only reachable from the manager Expenses page.
/// A saved entry is never edited; a mistake is voided and added again.
class PettyCashOutForm extends StatefulWidget {
  final VoidCallback? onSaved;

  const PettyCashOutForm({super.key, this.onSaved});

  @override
  State<PettyCashOutForm> createState() => _PettyCashOutFormState();
}

class _PettyCashOutFormState extends State<PettyCashOutForm> {
  static const _decimalKeyboard = TextInputType.numberWithOptions(decimal: true);

  final _formKey = GlobalKey<FormState>();
  final _amount = TextEditingController();
  final _note = TextEditingController();

  late DateTime _date;
  String _reason = CashOutReason.banked;

  /// For banked cash: the account it was paid into. Empty means not recorded.
  String _toMethod = '';
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _date = PettyCashRepository.dateOnly(DateTime.now());
  }

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  /// The "paid from" options other than Cash, for "Paid into".
  List<String> _intoOptions() {
    final repo = FinanceRepository.instance;
    if (!repo.isReady) return const [];
    return [
      for (final o in repo.settings.paidFromOptions)
        if (!drawsOnPettyCash(o)) o,
    ];
  }

  double? _parse(String text) {
    final t = text.replaceAll(',', '').trim();
    if (t.isEmpty) return null;
    return double.tryParse(t);
  }

  Future<void> _pickDate() async {
    final today = PettyCashRepository.dateOnly(DateTime.now());
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2020),
      lastDate: today,
    );
    if (!mounted) return;
    if (picked != null) {
      setState(() => _date = PettyCashRepository.dateOnly(picked));
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() => _saving = true);
    String? error;
    try {
      error = await PettyCashRepository.instance.addCashOut(
        date: _date,
        amount: _parse(_amount.text) ?? 0,
        reason: _reason,
        note: _note.text,
        toMethod: _reason == CashOutReason.banked ? _toMethod : '',
      );
    } catch (_) {
      error = 'Could not save the entry. Please try again.';
    }
    if (!mounted) return;
    setState(() => _saving = false);
    final messenger = ScaffoldMessenger.of(context);
    if (error != null) {
      messenger.showSnackBar(SnackBar(content: Text(error)));
      return;
    }
    messenger.showSnackBar(
        const SnackBar(content: Text('Taken out of petty cash.')));
    widget.onSaved?.call();
  }

  @override
  Widget build(BuildContext context) {
    final dayFmt = DateFormat('d MMM yyyy');
    return Form(
      key: _formKey,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          OutlinedButton.icon(
            onPressed: _pickDate,
            icon: const Icon(Icons.event),
            label: Text(dayFmt.format(_date)),
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _amount,
            keyboardType: _decimalKeyboard,
            decoration: const InputDecoration(labelText: 'Amount'),
            validator: (v) {
              final n = _parse(v ?? '');
              if (n == null || n <= 0) return 'Enter an amount above zero';
              return null;
            },
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            initialValue: _reason,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Where the cash went'),
            items: [
              for (final r in CashOutReason.all)
                DropdownMenuItem<String>(
                    value: r, child: Text(CashOutReason.label(r))),
            ],
            onChanged: (v) {
              if (v != null) setState(() => _reason = v);
            },
          ),
          if (_reason == CashOutReason.banked &&
              _intoOptions().isNotEmpty) ...[
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: _toMethod,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Paid into'),
              items: [
                const DropdownMenuItem<String>(
                    value: '', child: Text('Not recorded')),
                for (final o in _intoOptions())
                  DropdownMenuItem<String>(value: o, child: Text(o)),
              ],
              onChanged: (v) => setState(() => _toMethod = v ?? ''),
            ),
          ],
          const SizedBox(height: 12),
          TextFormField(
            controller: _note,
            maxLength: PettyCashRepository.maxNoteLength,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'Note (optional)'),
          ),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: _saving ? null : _save,
            child: Text(_saving ? 'Saving...' : 'Take out of petty cash'),
          ),
        ],
      ),
    );
  }
}
