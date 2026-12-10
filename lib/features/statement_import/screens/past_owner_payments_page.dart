import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../../state/app_state_controller.dart';
import '../../finance/accounts_repository.dart';
import '../../finance/business_profile_repository.dart';
import '../../finance/expense_repository.dart';
import '../../finance/funds_repository.dart';
import '../../finance/loan_repository.dart';
import '../../finance/models/business_profile.dart';
import '../../finance/models/date_text.dart';
import '../../finance/models/expense.dart';
import '../../finance/models/fund_entry.dart';
import '../../finance/models/owner_person.dart';
import '../../finance/owners_repository.dart';
import '../import_ledger.dart';
import '../import_rules_store.dart';
import '../owner_class.dart';
import '../past_owner_review.dart';

/// The expenses that were saved as Miscellaneous or Not in P&L but may really
/// be money paid to an owner, director, shareholder or partner. Manager only.
///
/// Nothing is changed on its own. For each one the manager either classifies
/// it (the expense is voided with a reason and an owner funds entry takes its
/// place) or says it is not an owner payment, and it stops being listed.
class PastOwnerPaymentsPage extends StatefulWidget {
  const PastOwnerPaymentsPage({super.key});

  /// How many expenses look like owner payments and are still to be looked at.
  static int openCount() => PastOwnerPaymentsPageState.load(onlyLikely: true).length;

  @override
  State<PastOwnerPaymentsPage> createState() => PastOwnerPaymentsPageState();
}

class PastOwnerPaymentsPageState extends State<PastOwnerPaymentsPage> {
  static final NumberFormat _moneyFmt = NumberFormat('#,##0.00');

  final _ledger = ImportLedger();
  bool _onlyLikely = true;

  /// The expenses to review with the current people and rules.
  static List<PastOwnerCandidate> load({required bool onlyLikely}) {
    final box = ExpenseRepository.instance.box;
    if (box == null) return const [];
    final names = <String>[
      for (final p in OwnersRepository.instance.all()) p.name,
    ];
    try {
      names.addAll(ImportRulesStore().load().myNames);
    } catch (_) {
      // Only the people register is used when the rules cannot be read.
    }
    return PastOwnerReview.candidates(
      expenses: box.values,
      names: names,
      dismissed: ImportLedger().dismissedReviews(),
      onlyLikely: onlyLikely,
    );
  }

  String get _symbol {
    try {
      return context.read<AppStateController>().settings.currencySymbol;
    } catch (_) {
      return '';
    }
  }

  String _money(double v) => '$_symbol${_moneyFmt.format(v)}';

  String get _type => BusinessProfileRepository.instance.profile.type;

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _classify(PastOwnerCandidate c) async {
    final result = await showDialog<FundSaveResult>(
      context: context,
      builder: (ctx) => _ClassifyExpenseDialog(
        expense: c.expense,
        symbol: _symbol,
        type: _type,
        ledger: _ledger,
      ),
    );
    if (result == null || !mounted) return;
    _snack(result.warning ?? 'Classified. The expense was voided.');
    setState(() {});
  }

  Future<void> _dismiss(PastOwnerCandidate c) async {
    final ok = await _ledger.dismissReview(c.expense.id);
    _snack(ok
        ? 'Left as an expense. It will not be listed again.'
        : 'Could not save that on this device.');
    if (mounted) setState(() {});
  }

  Future<void> _bringBack() async {
    await _ledger.clearReviewDismissals();
    if (mounted) setState(() {});
  }

  Widget _tile(PastOwnerCandidate c) {
    final e = c.expense;
    final what = [
      if ((e.vendor ?? '').trim().isNotEmpty) e.vendor!.trim(),
      if (e.description.trim().isNotEmpty) e.description.trim(),
    ].join(' - ');
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(_money(e.amount),
                      style: const TextStyle(
                          fontWeight: FontWeight.w600, fontSize: 16)),
                ),
                Text(ymd(e.date)),
              ],
            ),
            if (what.isNotEmpty) Text(what),
            Text('Paid from ${e.paidFrom}. ${c.reason}.',
                style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                    onPressed: () => _dismiss(c),
                    child: const Text('Not an owner payment')),
                const SizedBox(width: 8),
                FilledButton(
                    onPressed: () => _classify(c),
                    child: const Text('Classify')),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final type = _type;
    if (!FundsRepository.instance.isReady || !BusinessType.isValid(type)) {
      return Scaffold(
        appBar: AppBar(title: const Text('Past owner payments')),
        body: const Padding(
          padding: EdgeInsets.all(16),
          child: Text('Save the business type first (Business type and people).'),
        ),
      );
    }
    final rows = load(onlyLikely: _onlyLikely);
    final total = rows.fold<double>(0, (s, c) => s + c.expense.amount);
    final dismissed = _ledger.dismissedReviews();
    return Scaffold(
      appBar: AppBar(title: const Text('Past owner payments')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'These expenses were saved as Miscellaneous or Not in P&L. Some may '
            'really be money paid to an owner, director, shareholder or partner, '
            'which is not a business expense. Nothing here changes by itself. '
            'Classify one to void the expense and record it in owner funds '
            'instead, or say it is not an owner payment to leave it as it is.',
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Only ones that look like owner payments'),
            subtitle: const Text(
                'Booked as Owner drawings, or the vendor or description names someone in the people register.'),
            value: _onlyLikely,
            onChanged: (v) => setState(() => _onlyLikely = v),
          ),
          if (rows.isNotEmpty)
            Card(
              child: ListTile(
                title: Text('${rows.length} to look at'),
                trailing: Text(_money(total),
                    style: const TextStyle(fontWeight: FontWeight.w600)),
              ),
            ),
          if (rows.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 12),
              child: Text('Nothing to review.'),
            )
          else
            for (final c in rows) _tile(c),
          if (dismissed.isNotEmpty)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: _bringBack,
                child: Text('Bring back the ${dismissed.length} I left as expenses'),
              ),
            ),
        ],
      ),
    );
  }
}

class _ClassifyExpenseDialog extends StatefulWidget {
  final Expense expense;
  final String symbol;
  final String type;
  final ImportLedger ledger;
  const _ClassifyExpenseDialog({
    required this.expense,
    required this.symbol,
    required this.type,
    required this.ledger,
  });

  @override
  State<_ClassifyExpenseDialog> createState() => _ClassifyExpenseDialogState();
}

class _ClassifyExpenseDialogState extends State<_ClassifyExpenseDialog> {
  final _funds = FundsRepository.instance;
  final _owners = OwnersRepository.instance;

  String? _kind;
  String? _personId;
  String? _accountId;
  String? _loanId;
  String? _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _accountId = PastOwnerReview.guessAccountId(widget.expense);
  }

  List<String> get _kinds => [
        for (final k in OwnerClass.kinds)
          if (FundKind.allowedFor(widget.type).contains(k)) k,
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

  List<LoanSnapshot> _loans() {
    final person = _personId;
    if (_kind != FundKind.loanRepayment || person == null) return const [];
    return _funds.ownerLoansFor(person);
  }

  Future<void> _save() async {
    final kind = _kind;
    final person = _personId;
    final account = _accountId;
    if (kind == null) {
      setState(() => _error = 'Choose what it was.');
      return;
    }
    if (person == null || person.isEmpty) {
      setState(() => _error = 'Choose the person.');
      return;
    }
    if (account == null || account.isEmpty) {
      setState(() => _error = 'Choose where the money came from.');
      return;
    }
    final loans = _loans();
    if (kind == FundKind.loanRepayment && loans.length > 1 && _loanId == null) {
      setState(() => _error = 'Choose which loan this repays.');
      return;
    }
    setState(() {
      _error = null;
      _saving = true;
    });
    final r = await PastOwnerReview.reclassify(
      expense: widget.expense,
      kind: kind,
      personId: person,
      accountId: account,
      loanId: _loanId ?? '',
      ledger: widget.ledger,
    );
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
    final e = widget.expense;
    final money = NumberFormat('#,##0.00').format(e.amount);
    final kind = _kind;
    final loans = _loans();
    return AlertDialog(
      title: const Text('Classify past expense'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('${widget.symbol}$money on ${ymd(e.date)}'
                '${(e.vendor ?? '').trim().isEmpty ? '' : '\n${e.vendor!.trim()}'}'
                '${e.description.trim().isEmpty ? '' : '\n${e.description.trim()}'}'),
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
                _loanId = null;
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
                decoration: const InputDecoration(labelText: 'Who received it?'),
                items: [
                  for (final p in _people())
                    DropdownMenuItem(value: p.id, child: Text(p.name)),
                ],
                onChanged: (v) => setState(() {
                  _personId = v;
                  _loanId = null;
                  _error = null;
                }),
              ),
            if (loans.length > 1)
              DropdownButtonFormField<String>(
                key: ValueKey('loan_$_personId'),
                initialValue: _loanId,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Which loan?'),
                items: [
                  for (final s in loans)
                    DropdownMenuItem(
                      value: s.loan.id,
                      child: Text('${ymd(s.loan.dateReceived)}, '
                          '${widget.symbol}${NumberFormat('#,##0.00').format(s.outstandingMinor / 100)} owed'),
                    ),
                ],
                onChanged: (v) => setState(() => _loanId = v),
              ),
            DropdownButtonFormField<String>(
              key: ValueKey('account_${_accountId ?? ''}'),
              initialValue: _accountId,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Paid from'),
              items: [
                for (final a in AccountsRepository.instance.active())
                  DropdownMenuItem(value: a.id, child: Text(a.name)),
              ],
              onChanged: (v) => setState(() => _accountId = v),
            ),
            const SizedBox(height: 8),
            Text(
              'The expense is voided with a reason and an owner funds entry for '
              'the same amount and date takes its place. Cash is counted once.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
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
            onPressed: _saving ? null : _save, child: const Text('Classify')),
      ],
    );
  }
}
