import 'package:flutter/material.dart';

import '../accounts_repository.dart';
import '../models/fund_account.dart';

/// Manager-only: the list of Cash and named bank accounts. Every owner-fund
/// entry (Phase 2b) says which account received or paid the money. Reached from
/// the Finance card in the Manager Backend, behind the password.
///
/// Old expenses, loans, assets and receipts keep the "Paid from" text they were
/// saved with. Nothing on this page changes them.
class AccountsPage extends StatefulWidget {
  const AccountsPage({super.key});

  @override
  State<AccountsPage> createState() => _AccountsPageState();
}

class _AccountInput {
  final String name;
  final String note;
  const _AccountInput(this.name, this.note);
}

class _AccountsPageState extends State<AccountsPage> {
  final _accounts = AccountsRepository.instance;

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<_AccountInput?> _askAccount({FundAccount? existing}) async {
    final nameCtl = TextEditingController(text: existing?.name ?? '');
    final noteCtl = TextEditingController(text: existing?.note ?? '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(existing == null ? 'Add bank account' : 'Edit bank account'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: nameCtl,
                autofocus: true,
                textCapitalization: TextCapitalization.words,
                maxLength: AccountsRepository.maxNameLength,
                decoration: const InputDecoration(
                  labelText: 'Account name',
                  hintText: 'For example: GTBank current',
                ),
              ),
              TextField(
                controller: noteCtl,
                maxLength: AccountsRepository.maxNoteLength,
                decoration: const InputDecoration(
                  labelText: 'Note (optional)',
                  helperText: 'For example the last four digits. Never the full number.',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Save')),
        ],
      ),
    );
    final input = _AccountInput(nameCtl.text, noteCtl.text);
    // nameCtl.dispose();
    // noteCtl.dispose();
    return ok == true ? input : null;
  }

  Future<void> _add() async {
    final input = await _askAccount();
    if (input == null || !mounted) return;
    final r = await _accounts.addBank(name: input.name, note: input.note);
    _snack(r.error ?? 'Account added.');
    if (mounted) setState(() {});
  }

  Future<void> _edit(FundAccount a) async {
    final input = await _askAccount(existing: a);
    if (input == null || !mounted) return;
    final err = await _accounts.updateBank(a.id, name: input.name, note: input.note);
    _snack(err ?? 'Account saved.');
    if (mounted) setState(() {});
  }

  Future<void> _toggleActive(FundAccount a) async {
    final err = await _accounts.setActive(a.id, !a.active);
    if (err != null) {
      _snack(err);
    } else {
      _snack(a.active
          ? '${a.name} is now inactive. Old records keep it.'
          : '${a.name} is active again.');
    }
    if (mounted) setState(() {});
  }

  Future<void> _delete(FundAccount a) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete this account?'),
        content: Text(
            '${a.name} will be removed from the list. This only works for an account no record uses.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final err = await _accounts.deleteBank(a.id);
    _snack(err ?? 'Account deleted.');
    if (mounted) setState(() {});
  }

  Widget _cashTile() => const Card(
        child: ListTile(
          leading: Icon(Icons.payments_outlined),
          title: Text(FundAccount.cashName),
          subtitle: Text('Built in. Cash on hand, the petty cash float.'),
        ),
      );

  Widget _bankTile(FundAccount a) {
    final parts = <String>[
      if (a.note.isNotEmpty) a.note,
      if (!a.active) 'Inactive',
    ];
    return Card(
      child: ListTile(
        leading: Icon(Icons.account_balance_outlined,
            color: a.active ? null : Theme.of(context).disabledColor),
        title: Text(a.name),
        subtitle: parts.isEmpty ? null : Text(parts.join(' - ')),
        trailing: PopupMenuButton<String>(
          onSelected: (v) {
            if (v == 'edit') _edit(a);
            if (v == 'toggle') _toggleActive(a);
            if (v == 'delete') _delete(a);
          },
          itemBuilder: (_) => [
            const PopupMenuItem(value: 'edit', child: Text('Edit name or note')),
            PopupMenuItem(
                value: 'toggle',
                child: Text(a.active ? 'Make inactive' : 'Make active')),
            if (!_accounts.isReferenced(a.id))
              const PopupMenuItem(value: 'delete', child: Text('Delete')),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final banks = _accounts.banks();
    return Scaffold(
      appBar: AppBar(title: const Text('Accounts')),
      floatingActionButton: _accounts.isReady
          ? FloatingActionButton.extended(
              onPressed: _add,
              icon: const Icon(Icons.add),
              label: const Text('Add bank account'),
            )
          : null,
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
        children: [
          Text(
            'Every owner-fund entry says which account received or paid the money. '
            'Old expenses, loans and receipts keep the "Paid from" text they were saved with.',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: 12),
          _cashTile(),
          if (!_accounts.isReady)
            const Padding(
              padding: EdgeInsets.only(top: 12),
              child: Text('Bank accounts are not available on this device.'),
            )
          else if (banks.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 12),
              child: Text('No bank accounts yet. Tap "Add bank account".'),
            )
          else
            for (final a in banks) _bankTile(a),
        ],
      ),
    );
  }
}
