import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../petty_cash_math.dart';
import '../petty_cash_repository.dart';

/// "Add cash to petty cash": date, amount, where it came from, optional note.
/// For cash that does not come from sales (a bank withdrawal, or something
/// else): cash sales are added to the float automatically.
/// Manager only, because it is only reachable from the manager Expenses page.
/// A saved top-up is never edited; a mistake is voided and added again.
class PettyCashTopUpForm extends StatefulWidget {
  final VoidCallback? onSaved;

  const PettyCashTopUpForm({super.key, this.onSaved});

  @override
  State<PettyCashTopUpForm> createState() => _PettyCashTopUpFormState();
}

class _PettyCashTopUpFormState extends State<PettyCashTopUpForm> {
  static const _decimalKeyboard = TextInputType.numberWithOptions(decimal: true);

  final _formKey = GlobalKey<FormState>();
  final _amount = TextEditingController();
  final _note = TextEditingController();

  late DateTime _date;
  String _source = PettyCashSource.bankWithdrawal;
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
      error = await PettyCashRepository.instance.addTopUp(
        date: _date,
        amount: _parse(_amount.text) ?? 0,
        source: _source,
        note: _note.text,
      );
    } catch (_) {
      error = 'Could not save the top-up. Please try again.';
    }
    if (!mounted) return;
    setState(() => _saving = false);
    final messenger = ScaffoldMessenger.of(context);
    if (error != null) {
      messenger.showSnackBar(SnackBar(content: Text(error)));
      return;
    }
    messenger.showSnackBar(const SnackBar(content: Text('Added to petty cash.')));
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
            initialValue: _source,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Where the cash came from'),
            items: [
              for (final s in PettyCashSource.manualChoices)
                DropdownMenuItem<String>(
                    value: s, child: Text(PettyCashSource.label(s))),
            ],
            onChanged: (v) {
              if (v != null) setState(() => _source = v);
            },
          ),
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
            child: Text(_saving ? 'Saving...' : 'Add to petty cash'),
          ),
        ],
      ),
    );
  }
}
