import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../../state/app_state_controller.dart';
import '../accounts_repository.dart';
import '../business_profile_repository.dart';
import '../finance_repository.dart';
import '../fund_math.dart';
import '../funds_repository.dart';
import '../models/business_profile.dart';
import '../models/date_text.dart';
import '../models/expense_category.dart';
import '../models/fund_entry.dart';
import '../models/owner_person.dart';
import '../owners_repository.dart';
import '../widgets/account_picker.dart';
import '../../statement_import/screens/past_owner_payments_page.dart';
import 'owner_cash_outs_page.dart';

/// Manager-only: the owner funds screen. For a limited company it is
/// Director/Shareholder Funds (loans, money for shares, grants, repayments,
/// dividends, advances and returns, non-cash assets); for a sole proprietor it
/// is Owner Funds and for a partnership Partner Funds (capital, drawings,
/// loans, repayments, non-cash assets). Reached from the Finance card in the
/// Manager Backend, behind the password.
///
/// Nothing here is edited or deleted. A mistake is voided with a reason and
/// entered again. Loans from a person and their repayments are also kept in
/// the Loans list (as loans from an owner), which is also what moves petty
/// cash for money paid in Cash; voiding here voids them there too.
class FundsPage extends StatefulWidget {
  const FundsPage({super.key});

  @override
  State<FundsPage> createState() => _FundsPageState();
}

class _FundsPageState extends State<FundsPage> {
  static final NumberFormat _moneyFmt = NumberFormat('#,##0.00');

  final _funds = FundsRepository.instance;
  final _owners = OwnersRepository.instance;
  final _accounts = AccountsRepository.instance;

  String get _symbol {
    try {
      return context.read<AppStateController>().settings.currencySymbol;
    } catch (_) {
      return '';
    }
  }

  String _money(int minor) => '$_symbol${_moneyFmt.format(minor / 100)}';

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  String get _type => BusinessProfileRepository.instance.profile.type;

  String _personName(String id) =>
      id.isEmpty ? '' : (_owners.byId(id)?.name ?? 'Unknown person');

  // ---- add -------------------------------------------------------------------

  Future<void> _add() async {
    final result = await showDialog<FundSaveResult>(
      context: context,
      builder: (ctx) => _AddFundDialog(symbol: _symbol, type: _type),
    );
    if (result == null || !mounted) return;
    _snack(result.warning ?? 'Entry saved.');
    setState(() {});
  }

  // ---- void ------------------------------------------------------------------

  Future<void> _void(FundEntry e) async {
    final reasonCtl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Void this entry?'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('${FundKind.label(e.kind, _type)}, ${_money(e.amountMinor)}, '
                  '${ymd(e.date)}. It stays in the list as voided and no longer counts.'),
              const SizedBox(height: 8),
              TextField(
                controller: reasonCtl,
                autofocus: true,
                maxLength: FundsRepository.maxReasonLength,
                decoration: const InputDecoration(labelText: 'Reason (required)'),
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
              child: const Text('Void')),
        ],
      ),
    );
    final reason = reasonCtl.text;
    // reasonCtl.dispose();
    if (ok != true || !mounted) return;
    final err = await _funds.voidEntry(e.id, reason);
    _snack(err ?? 'Entry voided.');
    if (mounted) setState(() {});
  }

  // ---- parts of the screen ---------------------------------------------------

  /// A way into the list of cash the owner took out of petty cash, with how
  /// many of those are still to be classified. Hidden when there are none.
  Widget _ownerCashCard() {
    final rows = _funds.ownerCashOuts();
    if (rows.isEmpty) return const SizedBox.shrink();
    final open = rows.where((r) => r.entry == null).length;
    return Card(
      child: ListTile(
        leading: Icon(open > 0 ? Icons.help_outline : Icons.check_circle,
            color: open > 0 ? Theme.of(context).colorScheme.error : Colors.green),
        title: const Text('Cash taken by owner'),
        subtitle: Text(open > 0
            ? '$open not classified yet. Tap to say what each was.'
            : 'All classified.'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () async {
          await Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const OwnerCashOutsPage()));
          if (mounted) setState(() {});
        },
      ),
    );
  }

  /// A way into the review of past expenses that look like payments to an
  /// owner. Hidden when there are none.
  Widget _pastOwnerPaymentsCard() {
    final open = PastOwnerPaymentsPage.openCount();
    if (open == 0) return const SizedBox.shrink();
    return Card(
      child: ListTile(
        leading: Icon(Icons.help_outline,
            color: Theme.of(context).colorScheme.error),
        title: const Text('Past expenses that may be owner payments'),
        subtitle: Text('$open to look at. Nothing changes until you classify it.'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () async {
          await Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => const PastOwnerPaymentsPage()));
          if (mounted) setState(() {});
        },
      ),
    );
  }

  Widget _summaryCard(List<FundEntry> entries) {
    final today = DateTime.now();
    final type = _type;
    int total(String kind) => totalOfKindMinor(entries, kind, asOf: today);
    final grants = total(FundKind.ownerGrant) + total(FundKind.outsideGrant);
    final limited = type == BusinessType.limited;
    final rows = <MapEntry<String, int>>[
      MapEntry(
          limited
              ? 'Owed to directors and shareholders (loans)'
              : 'Owed to the owner or partners (loans)',
          totalLoanOwedMinor(entries, asOf: today)),
      if (limited) ...[
        MapEntry('Money received for shares', total(FundKind.shares)),
        MapEntry('Dividends paid', total(FundKind.dividend)),
        MapEntry('Directors owe the business (advances)',
            totalAdvanceOutstandingMinor(entries, asOf: today)),
      ] else ...[
        MapEntry('Capital put in', total(FundKind.capital)),
        MapEntry('Drawings taken', total(FundKind.drawings)),
      ],
      if (limited || grants != 0) MapEntry('Grants received', grants),
      MapEntry('Money in, not yet decided', total(FundKind.undecided)),
      MapEntry('Non-cash assets put in', total(FundKind.nonCashAsset)),
      if (expenseOwedMinor(entries, asOf: today) != 0)
        MapEntry('Owed to people for expenses they paid',
            expenseOwedMinor(entries, asOf: today)),
    ];
    final undecided = total(FundKind.undecided);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Where things stand today',
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            for (final r in rows)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  children: [
                    Expanded(child: Text(r.key)),
                    Text(_money(r.value),
                        style: const TextStyle(fontWeight: FontWeight.w600)),
                  ],
                ),
              ),
            if (undecided > 0) ...[
              const SizedBox(height: 8),
              Text(
                'Some money is still "not yet decided". Void it and enter it again once you know what it is.',
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _peopleCard(List<FundEntry> entries) {
    final today = DateTime.now();
    final lines = <Widget>[];
    for (final p in _owners.all()) {
      final s = summarisePerson(entries, p.id, asOf: today);
      if (s.isEmpty) continue;
      final parts = <String>[
        if (s.loansMinor != 0 || s.repaidMinor != 0)
          'Loans owed ${_money(s.loanBalanceMinor)}',
        if (s.sharesPaidMinor != 0) 'Paid for shares ${_money(s.sharesPaidMinor)}',
        if (s.ownerGrantsMinor != 0) 'Grants ${_money(s.ownerGrantsMinor)}',
        if (s.dividendsMinor != 0) 'Dividends ${_money(s.dividendsMinor)}',
        if (s.advancesMinor != 0 || s.advancesReturnedMinor != 0)
          'Owes on advances ${_money(s.advanceBalanceMinor)}',
        if (s.capitalMinor != 0) 'Capital ${_money(s.capitalMinor)}',
        if (s.drawingsMinor != 0) 'Drawings ${_money(s.drawingsMinor)}',
        if (s.nonCashMinor != 0) 'Non-cash ${_money(s.nonCashMinor)}',
        if (s.expensesOwedMinor != 0 || s.expensesRepaidMinor != 0)
          'Owed for expenses ${_money(s.expenseBalanceMinor)}',
        if (s.expensesCapitalMinor != 0)
          'Expenses paid as capital ${_money(s.expensesCapitalMinor)}',
      ];
      lines.add(ListTile(
        dense: true,
        contentPadding: EdgeInsets.zero,
        title: Text(p.name),
        subtitle: Text(parts.join(' · ')),
      ));
    }
    if (lines.isEmpty) return const SizedBox.shrink();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('By person', style: Theme.of(context).textTheme.titleMedium),
            ...lines,
          ],
        ),
      ),
    );
  }

  /// The name of an expense category, or a plain label when it is gone.
  String _categoryName(String id) {
    final repo = FinanceRepository.instance;
    for (final g in [
      ExpenseCategory.groupDirect,
      ExpenseCategory.groupOperating
    ]) {
      for (final c in repo.expenseCategories(g)) {
        if (c.id == id) return c.name;
      }
    }
    return 'Expense';
  }

  Widget _entryTile(FundEntry e) {
    final who = e.kind == FundKind.outsideGrant ? e.sourceName : _personName(e.personId);
    final parts = <String>[
      ymd(e.date),
      if (who.isNotEmpty) who,
      if (e.accountId.isNotEmpty) _accounts.nameOf(e.accountId),
      if (e.categoryId.isNotEmpty) _categoryName(e.categoryId),
      if (e.treatment.isNotEmpty)
        e.treatment == FundKind.treatmentLoan ? 'Owed back' : 'Taken as capital',
      if (e.description.isNotEmpty) e.description,
      if (e.note.isNotEmpty) e.note,
      if (e.isLinkedToLoans) 'In the Loans list',
      if (e.cashOutId.isNotEmpty) 'From cash taken by owner',
    ];
    final out = FundKind.isMoneyOut(e.kind);
    final sign = FundKind.needsAccount(e.kind) ? (out ? '-' : '+') : '';
    final muted = Theme.of(context).disabledColor;
    return Card(
      child: ListTile(
        isThreeLine: e.isVoided,
        title: Text(
          FundKind.label(e.kind, _type),
          style: e.isVoided
              ? TextStyle(color: muted, decoration: TextDecoration.lineThrough)
              : null,
        ),
        subtitle: Text(
          [
            parts.join(' · '),
            if (e.isVoided) 'Voided: ${e.voidReason ?? ''}',
          ].join('\n'),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '$sign${_money(e.amountMinor)}',
              style: TextStyle(
                fontWeight: FontWeight.w600,
                color: e.isVoided ? muted : null,
                decoration: e.isVoided ? TextDecoration.lineThrough : null,
              ),
            ),
            if (!e.isVoided)
              PopupMenuButton<String>(
                onSelected: (v) {
                  if (v == 'void') _void(e);
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'void', child: Text('Void')),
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
    final title = BusinessType.fundsTitle(type);

    if (!_funds.isReady) {
      return Scaffold(
        appBar: AppBar(title: Text(title)),
        body: const Padding(
          padding: EdgeInsets.all(16),
          child: Text('This screen is not available on this device.'),
        ),
      );
    }
    if (!BusinessType.isValid(type)) {
      return Scaffold(
        appBar: AppBar(title: Text(title)),
        body: const Padding(
          padding: EdgeInsets.all(16),
          child: Text('Save the business type first (Business type and people).'),
        ),
      );
    }

    final entries = _funds.all();
    final newestFirst = entries.reversed.toList();
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _add,
        icon: const Icon(Icons.add),
        label: const Text('Add entry'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
        children: [
          Text(
            'Record money and assets that the people behind the business put in or take out. '
            'Entries are never edited. If one is wrong, void it with a reason and enter it again. '
            'Loans and repayments also appear in the Loans list, and money in or out of Cash changes petty cash. '
            'Cash the owner took out of petty cash is classified under "Cash taken by owner".',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: 12),
          _ownerCashCard(),
          _pastOwnerPaymentsCard(),
          _summaryCard(entries),
          _peopleCard(entries),
          const SizedBox(height: 8),
          if (newestFirst.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 12),
              child: Text('No entries yet. Tap "Add entry".'),
            )
          else
            for (final e in newestFirst) _entryTile(e),
        ],
      ),
    );
  }
}

/// The "Add entry" dialog. It saves the entry itself and shows any problem
/// inside the dialog, so nothing the manager typed is lost on a mistake.
class _AddFundDialog extends StatefulWidget {
  final String symbol;
  final String type;
  const _AddFundDialog({required this.symbol, required this.type});

  @override
  State<_AddFundDialog> createState() => _AddFundDialogState();
}

class _AddFundDialogState extends State<_AddFundDialog> {
  final _funds = FundsRepository.instance;
  final _owners = OwnersRepository.instance;

  final _amountCtl = TextEditingController();
  final _sourceCtl = TextEditingController();
  final _descCtl = TextEditingController();
  final _noteCtl = TextEditingController();

  String? _kind;
  DateTime _date = onlyDate(DateTime.now());
  String? _personId;
  String? _accountId;
  String? _loanId;
  String? _categoryId;
  String? _treatment;
  String? _error;
  bool _saving = false;

  @override
  void dispose() {
    _amountCtl.dispose();
    _sourceCtl.dispose();
    _descCtl.dispose();
    _noteCtl.dispose();
    super.dispose();
  }

  List<OwnerPerson> _peopleFor(String? kind) {
    final people = _owners.active();
    if (kind == FundKind.shares || kind == FundKind.dividend) {
      return [for (final p in people) if (p.hasRole(OwnerRole.shareholder)) p];
    }
    if (kind == FundKind.directorAdvance || kind == FundKind.advanceReturned) {
      return [for (final p in people) if (p.hasRole(OwnerRole.director)) p];
    }
    return people;
  }

  Future<void> _pickDate() async {
    final d = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2000),
      lastDate: DateTime.now(),
    );
    if (d != null && mounted) setState(() => _date = d);
  }

  Future<void> _save() async {
    final kind = _kind;
    if (kind == null) {
      setState(() => _error = 'Choose what kind of entry this is.');
      return;
    }
    final text = _amountCtl.text.replaceAll(',', '').trim();
    final amount = double.tryParse(text);
    if (amount == null) {
      setState(() => _error = 'Enter the amount as a number.');
      return;
    }
    setState(() {
      _error = null;
      _saving = true;
    });
    final r = await _funds.add(FundDraft(
      kind: kind,
      date: _date,
      amount: amount,
      personId: FundKind.needsPerson(kind) || kind == FundKind.undecided
          ? (_personId ?? '')
          : '',
      accountId: FundKind.needsAccount(kind) ? (_accountId ?? '') : '',
      sourceName: _sourceCtl.text,
      description: _descCtl.text,
      note: _noteCtl.text,
      loanId: kind == FundKind.loanRepayment ? (_loanId ?? '') : '',
      categoryId: FundKind.needsExpense(kind) ? (_categoryId ?? '') : '',
      treatment: FundKind.needsExpense(kind) ? (_treatment ?? '') : '',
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

  /// Which loan a repayment is for. Shown once a person is chosen and that
  /// person has loans in the Loans list that are still owed. With only one,
  /// it is used on its own; with several the manager picks.
  Widget _loanPicker() {
    final pid = _personId;
    if (pid == null || pid.isEmpty) return const SizedBox.shrink();
    final loans = _funds.ownerLoansFor(pid);
    if (loans.length < 2) return const SizedBox.shrink();
    final money = NumberFormat('#,##0.00');
    final sym = widget.symbol.isEmpty ? '' : '${widget.symbol} ';
    return DropdownButtonFormField<String>(
      key: ValueKey('loan_$pid'),
      initialValue: _loanId,
      isExpanded: true,
      decoration: const InputDecoration(labelText: 'Which loan is this for?'),
      items: [
        for (final s in loans)
          DropdownMenuItem(
            value: s.loan.id,
            child: Text(
              '${ymd(s.loan.dateReceived)}, $sym${money.format(s.loan.principal)} '
              '(still owed $sym${money.format(s.outstandingMinor / 100)})',
              overflow: TextOverflow.ellipsis,
            ),
          ),
      ],
      onChanged: (v) => setState(() => _loanId = v),
    );
  }

  @override
  Widget build(BuildContext context) {
    final kind = _kind;
    final people = _peopleFor(kind);
    final showPerson = kind != null && kind != FundKind.outsideGrant;
    return AlertDialog(
      title: const Text('Add entry'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DropdownButtonFormField<String>(
              initialValue: _kind,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'What is it?'),
              items: [
                for (final k in FundKind.allowedFor(widget.type))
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
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _pickDate,
              icon: const Icon(Icons.event),
              label: Text('Date: ${ymd(_date)}'),
            ),
            TextField(
              controller: _amountCtl,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: kind == FundKind.nonCashAsset ? 'Value' : 'Amount',
                prefixText: widget.symbol.isEmpty ? null : '${widget.symbol} ',
              ),
            ),
            if (showPerson)
              DropdownButtonFormField<String>(
                key: ValueKey('person_$kind'),
                initialValue: _personId,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: kind == FundKind.undecided ? 'Person (optional)' : 'Person',
                ),
                items: [
                  for (final p in people)
                    DropdownMenuItem(value: p.id, child: Text(p.name)),
                ],
                onChanged: (v) => setState(() {
                  _personId = v;
                  _loanId = null;
                }),
              ),
            if (kind == FundKind.loanRepayment) _loanPicker(),
            if (kind != null && FundKind.needsExpense(kind)) ...[
              DropdownButtonFormField<String>(
                key: const ValueKey('expense_category'),
                initialValue: _categoryId,
                isExpanded: true,
                decoration:
                    const InputDecoration(labelText: 'What was it spent on?'),
                items: [
                  for (final g in [
                    ExpenseCategory.groupDirect,
                    ExpenseCategory.groupOperating
                  ])
                    for (final c in FinanceRepository.instance
                        .expenseCategories(g, includeArchived: false))
                      DropdownMenuItem(value: c.id, child: Text(c.name)),
                ],
                onChanged: (v) => setState(() => _categoryId = v),
              ),
              const SizedBox(height: 8),
              const Text('What does the business do about it?'),
              Wrap(
                spacing: 8,
                children: [
                  for (final t in FundKind.treatments)
                    ChoiceChip(
                      label: Text(FundKind.treatmentLabel(t, widget.type)),
                      selected: _treatment == t,
                      onSelected: (_) => setState(() => _treatment = t),
                    ),
                ],
              ),
            ],
            if (kind == FundKind.outsideGrant)
              TextField(
                controller: _sourceCtl,
                textCapitalization: TextCapitalization.words,
                maxLength: FundsRepository.maxNameLength,
                decoration: const InputDecoration(labelText: 'Who gave it?'),
              ),
            if (kind == FundKind.nonCashAsset)
              TextField(
                controller: _descCtl,
                textCapitalization: TextCapitalization.sentences,
                maxLength: FundsRepository.maxDescriptionLength,
                decoration: const InputDecoration(
                  labelText: 'What was put in?',
                  hintText: 'For example: Printing machine',
                ),
              ),
            if (kind != null && FundKind.needsAccount(kind))
              AccountPicker(
                selectedId: _accountId,
                label: FundKind.isMoneyOut(kind)
                    ? 'Paid from account'
                    : 'Received into account',
                onChanged: (v) => setState(() => _accountId = v),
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
