import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../../state/app_state_controller.dart';
import '../../finance/business_profile_repository.dart';
import '../../finance/cama_rules.dart';
import '../../finance/finance_repository.dart';
import '../../finance/fund_math.dart' show dividendPayableMinor, expenseOwedMinor;
import '../../finance/funds_repository.dart';
import '../../finance/loan_repository.dart';
import '../../finance/models/expense_category.dart';
import '../../finance/models/fund_entry.dart';
import '../../finance/models/owner_person.dart';
import '../../finance/owners_repository.dart';
import '../../finance/petty_cash_math.dart';
import '../import_batch.dart';
import '../import_review.dart';
import '../import_review_controller.dart';
import '../owner_class.dart';
import '../raw_sheet.dart';
import '../rules/import_rules.dart';
import '../rules/rules_transfer.dart';
import '../split_parts.dart';
import '../statement_loader.dart';
import '../statement_parser.dart';
import '../statement_validator.dart';
import 'import_settings_page.dart';
import 'settle_row.dart';

/// The Import tab of the Manager Expenses page.
///
/// Pick a bank statement, check what the app made of it, fix categories and
/// ticks, then post the ticked lines as expenses. Nothing is saved as an
/// expense until Post is confirmed. Post stays off while a ticked line is
/// already posted or has no category; lines flagged only because the category
/// is a guess may be posted. A posted import can be undone from the start
/// screen. Before posting, only the importer's own rules (account role, saved
/// payees, "my names") are saved on the device.
class StatementImportTab extends StatefulWidget {
  const StatementImportTab({super.key});

  @override
  State<StatementImportTab> createState() => _StatementImportTabState();
}

abstract class _Item {
  const _Item();
}

class _TopItem extends _Item {
  const _TopItem();
}

class _GroupItem extends _Item {
  final ReviewGroup group;
  const _GroupItem(this.group);
}

class _RowItem extends _Item {
  final ReviewRow row;
  const _RowItem(this.row);
}

class _NoteItem extends _Item {
  final String text;
  const _NoteItem(this.text);
}

class _LeftOutHeaderItem extends _Item {
  final int count;
  const _LeftOutHeaderItem(this.count);
}

class _LeftOutItem extends _Item {
  final LeftOutRow row;
  const _LeftOutItem(this.row);
}

class _CategoryPick {
  final String categoryId;
  final bool remember;
  const _CategoryPick(this.categoryId, this.remember);
}

class _AccountChoice {
  final String key;
  final AccountRole role;
  final bool saveRole;
  const _AccountChoice(this.key, this.role, this.saveRole);
}

class _StatementImportTabState extends State<StatementImportTab>
    with AutomaticKeepAliveClientMixin {
  late final ImportReviewController _c;
  bool _busy = false;
  String? _error;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _c = ImportReviewController(usableCategoryIds: _usableIds);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------------
  // Helpers
  // ---------------------------------------------------------------------

  Set<String>? _usableIds() {
    final repo = FinanceRepository.instance;
    if (!repo.isReady) return null;
    return {
      for (final g in ExpenseCategory.groups)
        for (final c in repo.expenseCategories(g)) c.id,
    };
  }

  String _categoryName(String? id) {
    if (id == null) return 'No category';
    final repo = FinanceRepository.instance;
    for (final g in ExpenseCategory.groups) {
      for (final c in repo.expenseCategories(g, includeArchived: true)) {
        if (c.id == id) return c.archived ? '${c.name} (archived)' : c.name;
      }
    }
    return 'A category that no longer exists';
  }

  String _groupTitle(String group) {
    switch (group) {
      case ExpenseCategory.groupDirect:
        return 'Direct costs';
      case ExpenseCategory.groupOperating:
        return 'Operating costs';
      default:
        return 'Not in P&L (drawings, tax)';
    }
  }

  String Function(double) _formatter(BuildContext context) {
    final symbol = context.read<AppStateController>().settings.currencySymbol;
    final money = NumberFormat('#,##0.00');
    return (v) => '$symbol${money.format(v)}';
  }

  void _snack(String text, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(text),
        backgroundColor:
            error ? Theme.of(context).colorScheme.error : Colors.green.shade700,
      ),
    );
  }

  static const String _notSavedText =
      'This could not be saved on this device. It applies to this import only.';

  // ---------------------------------------------------------------------
  // Picking and opening a file
  // ---------------------------------------------------------------------

  Future<void> _pickFile() async {
    setState(() => _error = null);

    final FilePickerResult? picked;
    try {
      picked = await FilePicker.platform.pickFiles(type: FileType.any);
    } catch (_) {
      if (mounted) setState(() => _error = 'The file picker could not be opened.');
      return;
    }
    if (picked == null || picked.files.isEmpty) return;
    final file = picked.files.first;
    final path = file.path;
    if (path == null) {
      setState(() => _error = 'That file could not be opened.');
      return;
    }

    setState(() => _busy = true);
    // Let the spinner paint before the (synchronous) parsing starts.
    await Future<void>.delayed(const Duration(milliseconds: 60));
    try {
      final bytes = await File(path).readAsBytes();
      final parsed = await _c.readFile(file.name, bytes);
      if (!mounted) return;
      final choice = await _askAccount(parsed);
      if (choice == null) return;
      final saved = await _c.open(
        fileName: file.name,
        parsed: parsed,
        accountKey: choice.key,
        role: choice.role,
        saveRole: choice.saveRole,
      );
      if (!saved) _snack(_notSavedText, error: true);
    } on StatementReadException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'This file could not be read.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Works out which account the statement is for and whether it is the
  /// business's or the owner's own. Asks only when the account is new.
  Future<_AccountChoice?> _askAccount(ParseResult parsed) async {
    final profileId = parsed.profile.id;
    final number = parsed.metadata.accountNumber?.trim() ?? '';

    if (number.isNotEmpty) {
      final key = accountKeyFor(profileId: profileId, accountNumber: number);
      final known = _c.rules.roleFor(key);
      if (known != null) return _AccountChoice(key, known, false);
    }

    final existing = number.isEmpty ? _c.savedKeysForProfile(profileId) : const <String>[];
    return showDialog<_AccountChoice>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _AccountDialog(
        profileId: profileId,
        bankName: bankNameFromProfileId(profileId),
        number: number.isEmpty ? null : number,
        customer: parsed.metadata.customerName,
        existingKeys: existing,
        rules: _c.rules,
      ),
    );
  }

  // ---------------------------------------------------------------------
  // Row and group actions
  // ---------------------------------------------------------------------

  Future<_CategoryPick?> _pickCategory({
    required String title,
    String? current,
    String? payee,
  }) {
    final repo = FinanceRepository.instance;
    var remember = payee != null;
    return showDialog<_CategoryPick>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          final children = <Widget>[];
          for (final g in ExpenseCategory.groups) {
            final cats = repo.expenseCategories(g);
            if (cats.isEmpty) continue;
            children.add(Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Text(_groupTitle(g),
                  style: Theme.of(ctx).textTheme.labelLarge),
            ));
            for (final c in cats) {
              children.add(ListTile(
                dense: true,
                title: Text(c.name),
                trailing: c.id == current ? const Icon(Icons.check) : null,
                onTap: () =>
                    Navigator.of(ctx).pop(_CategoryPick(c.id, remember)),
              ));
            }
          }
          return AlertDialog(
            title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
            contentPadding: const EdgeInsets.only(top: 12),
            content: SizedBox(
              width: double.maxFinite,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (payee != null)
                    CheckboxListTile(
                      value: remember,
                      dense: true,
                      controlAffinity: ListTileControlAffinity.leading,
                      title: Text('Remember for $payee'),
                      onChanged: (v) => setLocal(() => remember = v ?? false),
                    ),
                  Flexible(
                    child: ListView(shrinkWrap: true, children: children),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Cancel'),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _changeCategory(ReviewRow row) async {
    final pick = await _pickCategory(
      title: 'Category for ${row.title}',
      current: row.categoryId,
      payee: row.payee,
    );
    if (pick == null || !mounted) return;
    final ok = await _c.changeCategory(row, pick.categoryId,
        remember: pick.remember);
    if (!ok) _snack(_notSavedText, error: true);
  }

  Future<void> _markMine(ReviewRow row) async {
    final payee = row.payee;
    if (payee == null) return;
    final ok = await _c.markPayeeMine(payee);
    if (!mounted) return;
    _snack(ok
        ? '$payee is now one of your names.'
        : _notSavedText, error: !ok);
  }

  Future<void> _moveGroup(ReviewGroup group) async {
    final pick = await _pickCategory(title: 'Move ${group.rows.length} rows to');
    if (pick == null || !mounted) return;
    _c.moveGroup(group, pick.categoryId);
  }

  Future<void> _openSettings() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => const ImportSettingsPage()),
    );
    if (mounted) _c.reloadRules();
  }

  String _splitLine(ReviewRow r, String Function(double) fmt) {
    final s = r.split;
    if (s == null) return '';
    final bits = <String>[];
    for (final p in s.parts) {
      final amount = fmt(p.amountKobo / 100.0);
      switch (p.kind) {
        case SplitPartKind.expense:
          bits.add('${_categoryName(p.categoryId)} $amount');
        case SplitPartKind.loanPrincipal:
          bits.add('Loan principal $amount');
        case SplitPartKind.loanInterest:
          bits.add('Loan interest $amount');
      }
    }
    var lender = '';
    if (s.hasLoan && s.loanId != null) {
      for (final l in _c.loanChoices) {
        if (l.id == s.loanId) lender = ' (${l.lenderName})';
      }
    }
    return '${s.hasLoan ? 'Loan repayment$lender: ' : ''}${bits.join(' + ')}';
  }

  Future<void> _openSplit(ReviewRow r, String Function(double) fmt,
      {required bool loan}) async {
    final result = await showModalBottomSheet<_SplitResult>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => _SplitSheet(
        row: r,
        loans: _c.loanChoices,
        initialLoanId: r.split?.loanId ?? _c.suggestedLoanId(r),
        loanShortcut: loan,
        fmt: fmt,
        categoryName: _categoryName,
        pickCategory: (current) async {
          final pick = await _pickCategory(
              title: 'Category for this part', current: current);
          return pick?.categoryId;
        },
      ),
    );
    if (result == null || !mounted) return;
    final split = result.split;
    if (split == null) {
      _c.clearSplit(r.id);
      return;
    }
    _c.setSplit(r, split);
    final payee = r.payee;
    final loanId = split.loanId;
    if (result.remember && payee != null && loanId != null) {
      final ok = await _c.rememberPayeeLoan(payee, loanId);
      if (!ok && mounted) _snack(_notSavedText, error: true);
    }
  }

  /// One line saying how a transfer to an owner was classified.
  String _ownerLine(ReviewRow r) {
    final c = r.ownerClass;
    if (c == null) return '';
    final type = BusinessProfileRepository.instance.profile.type;
    final who =
        OwnersRepository.instance.byId(c.personId)?.name ?? 'an unknown person';
    return 'Owner payment: ${FundKind.label(c.kind, type)} to $who '
        '(saved in Director/Shareholder Funds, not an expense)';
  }

  Future<void> _openOwnerClass(
      ReviewRow r, String Function(double) fmt) async {
    final picked = await showModalBottomSheet<OwnerClass>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => _OwnerClassSheet(
        row: r,
        fmt: fmt,
        initial: r.ownerClass,
        suggestedPersonId: _c.suggestedOwnerPersonId(r),
      ),
    );
    if (picked == null || !mounted) return;
    _c.setOwnerClass(r, picked);
  }

  Future<void> _openRow(
      ReviewRow r, String Function(double) fmt, DateFormat dayFmt) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(r.title, style: theme.textTheme.titleMedium),
                const SizedBox(height: 4),
                Text('${fmt(r.amount)} \u00B7 ${dayFmt.format(r.date)}'
                    ' \u00B7 row ${r.sourceRow}'),
                if (r.subtitle != null && r.subtitle!.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(r.subtitle!),
                ],
                if (r.bankText != null && r.bankText!.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text('Bank text', style: theme.textTheme.labelLarge),
                  Text(r.bankText!, style: theme.textTheme.bodySmall),
                ],
                if (r.flagReason != null) ...[
                  const SizedBox(height: 12),
                  Text('Check: ${r.flagReason}',
                      style: TextStyle(
                          color: theme.colorScheme.error,
                          fontWeight: FontWeight.w600)),
                ],
                if (!r.selected && r.skipLabel != null) ...[
                  const SizedBox(height: 12),
                  Text('Unticked: ${r.skipLabel}'),
                ],
                const SizedBox(height: 12),
                if (r.split != null)
                  Text('Split: ${_splitLine(r, fmt)}')
                else if (r.ownerClass != null)
                  Text(_ownerLine(r))
                else if (r.pettyCash)
                  const Text(
                      'Cash withdrawal into petty cash. It adds to the float, '
                      'makes no expense and does not change profit.')
                else
                  Text('Category: ${_categoryName(r.categoryId)}'),
                const SizedBox(height: 12),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Include in the import'),
                  value: r.selected,
                  onChanged: (v) {
                    Navigator.of(ctx).pop();
                    _c.toggleRow(r.id, v);
                  },
                ),
                if (r.ownerCandidate && !r.alreadyPosted) ...[
                  FilledButton.tonalIcon(
                    onPressed: () async {
                      Navigator.of(ctx).pop();
                      await _openOwnerClass(r, fmt);
                    },
                    icon: const Icon(Icons.how_to_reg_outlined),
                    label: Text(r.ownerClass == null
                        ? 'Classify this transfer to an owner\u2026'
                        : 'Change the classification\u2026'),
                  ),
                  if (r.ownerClass != null)
                    TextButton(
                      onPressed: () {
                        Navigator.of(ctx).pop();
                        _c.clearOwnerClass(r.id);
                      },
                      child: const Text('Remove the classification'),
                    ),
                  const SizedBox(height: 8),
                ],
                if (r.split == null && !r.pettyCash && r.ownerClass == null)
                  OutlinedButton.icon(
                    onPressed: () async {
                      Navigator.of(ctx).pop();
                      await _changeCategory(r);
                    },
                    icon: const Icon(Icons.category_outlined),
                    label: Text(r.ownerCandidate
                        ? 'It was business spending: choose a category'
                        : 'Change category'),
                  ),
                if (r.type == ReviewRowType.spending && !r.alreadyPosted) ...[
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: () async {
                      Navigator.of(ctx).pop();
                      await _openSplit(r, fmt, loan: false);
                    },
                    icon: const Icon(Icons.call_split),
                    label: Text(r.split == null ? 'Split\u2026' : 'Edit the split\u2026'),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: () async {
                      Navigator.of(ctx).pop();
                      await _openSplit(r, fmt, loan: true);
                    },
                    icon: const Icon(Icons.account_balance_outlined),
                    label: const Text('Loan repayment\u2026'),
                  ),
                  const SizedBox(height: 8),
                  if (!r.pettyCash)
                    OutlinedButton.icon(
                      onPressed: () {
                        Navigator.of(ctx).pop();
                        _c.setPettyCash(r, true);
                      },
                      icon: const Icon(Icons.savings_outlined),
                      label: const Text('Cash withdrawal (petty cash)'),
                    )
                  else
                    TextButton(
                      onPressed: () {
                        Navigator.of(ctx).pop();
                        _c.setPettyCash(r, false);
                      },
                      child: const Text('Treat as an expense again'),
                    ),
                  if (r.split != null) ...[
                    const SizedBox(height: 8),
                    TextButton(
                      onPressed: () {
                        Navigator.of(ctx).pop();
                        _c.clearSplit(r.id);
                      },
                      child: const Text('Remove the split'),
                    ),
                  ],
                ],
                if (r.payee != null && !r.ownerTransfer) ...[
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: () async {
                      Navigator.of(ctx).pop();
                      await _markMine(r);
                    },
                    icon: const Icon(Icons.person_outline),
                    label: const Text('This payee is me (my own name)'),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  // ---------------------------------------------------------------------
  // Posting and undo
  // ---------------------------------------------------------------------

  Future<void> _undo(ImportBatch b, String Function(double) fmt) async {
    final n = b.expenseIds.length;
    final m = b.loanRepaymentIds.length;
    final k = b.pettyCashIds.length;
    final dep = b.cashOutIds.length;
    final own = b.fundEntryIds.length;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Undo this import?'),
        content: Text(
          'This voids ${_recordsText(n, m, topUps: k, cashDeposits: dep, ownerPayments: own)} '
          '(${fmt(b.total)}) posted from ${b.fileName}. They stay in the '
          'Expenses list, the Loans section and the petty cash history, '
          'struck through, and the statement rows can be imported again. A '
          'loan balance goes back up by the principal that was repaid'
          '${k > 0 ? ', and the petty cash float goes back down by the cash that was added' : ''}'
          '${dep > 0 ? '. A voided cash deposit puts the cash back in the petty cash float and takes it out of the bank column of the Cashflow' : ''}'
          '${own > 0 ? '. A voided owner payment goes back to what it was before in Director/Shareholder Funds, and a voided loan repayment raises the loan balance again' : ''}.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Undo import'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    setState(() => _busy = true);
    final r = await _c.undoBatch(b.id);
    if (!mounted) return;
    setState(() => _busy = false);
    if (!r.ok) {
      _snack(r.error ?? 'The import could not be undone.', error: true);
      return;
    }
    final rest = (n + m + k + dep + own) -
        (r.count +
            r.repaymentCount +
            r.topUpCount +
            r.cashOutCount +
            r.fundEntryCount);
    _snack('Undone: ${_recordsText(r.count, r.repaymentCount, topUps: r.topUpCount, cashDeposits: r.cashOutCount, ownerPayments: r.fundEntryCount)} voided'
        '${rest > 0 ? ' ($rest were already voided)' : ''}.');
  }

  String _recordsText(int expenses, int repayments,
      {int topUps = 0, int cashDeposits = 0, int ownerPayments = 0}) {
    final parts = <String>[
      if (expenses > 0 ||
          (repayments == 0 &&
              topUps == 0 &&
              cashDeposits == 0 &&
              ownerPayments == 0))
        '$expenses ${expenses == 1 ? 'expense' : 'expenses'}',
      if (repayments > 0)
        '$repayments loan ${repayments == 1 ? 'repayment' : 'repayments'}',
      if (topUps > 0)
        '$topUps petty cash ${topUps == 1 ? 'top-up' : 'top-ups'}',
      if (cashDeposits > 0)
        '$cashDeposits cash ${cashDeposits == 1 ? 'deposit' : 'deposits'}',
      if (ownerPayments > 0)
        '$ownerPayments owner funds ${ownerPayments == 1 ? 'entry' : 'entries'}',
    ];
    if (parts.length <= 2) return parts.join(' and ');
    return '${parts.sublist(0, parts.length - 1).join(', ')} and ${parts.last}';
  }

  List<Widget> _batchCards(BuildContext context) {
    final batches = _c.batches.take(10).toList();
    if (batches.isEmpty) return const [];
    final theme = Theme.of(context);
    final fmt = _formatter(context);
    final when = DateFormat('d MMM yyyy, h:mm a');
    return [
      const SizedBox(height: 12),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Earlier imports', style: theme.textTheme.titleMedium),
              const SizedBox(height: 4),
              Text(
                'Undo voids every expense, loan repayment, petty cash top-up '
                'and owner payment an import posted. Nothing is deleted.',
                style: theme.textTheme.bodySmall,
              ),
              for (final b in batches)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(b.fileName,
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text(
                    '${when.format(b.postedAt)} \u00B7 '
                    '${_recordsText(b.expenseIds.length, b.loanRepaymentIds.length, topUps: b.pettyCashIds.length, cashDeposits: b.cashOutIds.length, ownerPayments: b.fundEntryIds.length)} '
                    '\u00B7 ${fmt(b.total)}'
                    '${b.undone ? ' \u00B7 Undone' : ''}',
                  ),
                  trailing: b.undone
                      ? null
                      : TextButton(
                          onPressed: _busy ? null : () => _undo(b, fmt),
                          child: const Text('Undo'),
                        ),
                ),
            ],
          ),
        ),
      ),
    ];
  }

  Future<void> _post(String Function(double) fmt) async {
    final repo = FinanceRepository.instance;
    final options =
        repo.isReady ? repo.settings.paidFromOptions : const <String>[];
    if (options.isEmpty) {
      _snack('No "paid from" choices are set up on this device.', error: true);
      return;
    }

    final s = _c.summary;
    final expensePart = s.selectedTotal -
        s.repaymentTotal -
        s.pettyCashTotal -
        s.ownerPaymentTotal;
    final failedChecks = _c.validation?.hasErrors ?? false;
    final remembered = _c.rememberedPaidFrom;
    var selected = (remembered != null && options.contains(remembered))
        ? remembered
        : options.firstWhere(
            (o) => o.toLowerCase().contains('bank'),
            orElse: () => options.first,
          );

    final paidFrom = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text(
              'Post ${s.selectedRows + s.cashDepositRows + s.ownerReceiptRows} '
              '${s.selectedRows + s.cashDepositRows + s.ownerReceiptRows == 1 ? 'row' : 'rows'}?'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (s.repaymentRows == 0 &&
                    s.pettyCashRows == 0 &&
                    s.cashDepositRows == 0 &&
                    s.ownerPaymentRows == 0 &&
                    s.ownerReceiptRows == 0)
                  Text('${fmt(s.selectedTotal)} will be saved as expenses.')
                else ...[
                  if (expensePart > 0.004)
                    Text('${fmt(expensePart)} will be saved as expenses.'),
                  if (s.repaymentRows > 0) ...[
                    const SizedBox(height: 4),
                    Text('${fmt(s.repaymentTotal)} will be saved as '
                        '${s.repaymentRows} loan '
                        '${s.repaymentRows == 1 ? 'repayment' : 'repayments'}: '
                        'the principal lowers the loan, and the interest is a '
                        'finance cost. No expense is made for the loan part.'),
                  ],
                  if (s.pettyCashRows > 0) ...[
                    const SizedBox(height: 4),
                    Text('${fmt(s.pettyCashTotal)} will be added to petty cash '
                        'from ${s.pettyCashRows} cash '
                        '${s.pettyCashRows == 1 ? 'withdrawal' : 'withdrawals'}. '
                        'No expense is made, and profit does not change.'),
                  ],
                  if (s.ownerPaymentRows > 0) ...[
                    const SizedBox(height: 4),
                    Text('${fmt(s.ownerPaymentTotal)} will be saved in '
                        'Director/Shareholder Funds as '
                        '${s.ownerPaymentRows} owner '
                        '${s.ownerPaymentRows == 1 ? 'payment' : 'payments'} '
                        'out of the bank account chosen below. They are not '
                        'expenses, so profit does not change.'),
                    if (drawsOnPettyCash(selected))
                      Text(
                        'Choose the bank account the money left, not Cash.',
                        style: TextStyle(
                          color: Theme.of(ctx).colorScheme.error,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                  ],
                  if (s.ownerReceiptRows > 0) ...[
                    const SizedBox(height: 4),
                    Text('${fmt(s.ownerReceiptTotal)} from an owner will be '
                        'saved in Director/Shareholder Funds, into the bank '
                        'account chosen below. It is not income, so profit '
                        'does not change.'),
                    if (drawsOnPettyCash(selected))
                      Text(
                        'Choose the bank account the money went into, not Cash.',
                        style: TextStyle(
                          color: Theme.of(ctx).colorScheme.error,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                  ],
                  if (s.cashDepositRows > 0) ...[
                    const SizedBox(height: 4),
                    Text('${fmt(s.cashDepositTotal)} from '
                        '${s.cashDepositRows} cash '
                        '${s.cashDepositRows == 1 ? 'deposit' : 'deposits'} '
                        'will be taken out of petty cash and put into the '
                        'account chosen below. It is not income (the sales '
                        'were already counted) and not an expense, so profit '
                        'does not change.'),
                    if (drawsOnPettyCash(selected))
                      Text(
                        'Choose the bank account the cash was paid into, '
                        'not Cash.',
                        style: TextStyle(
                          color: Theme.of(ctx).colorScheme.error,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                  ],
                ],
                if (s.softFlaggedRows > 0) ...[
                  const SizedBox(height: 12),
                  Text(
                    '${s.softFlaggedRows} flagged '
                    '${s.softFlaggedRows == 1 ? 'row has' : 'rows have'} no '
                    'sure category and will be posted under the category '
                    'shown (Miscellaneous where nothing matched). Cancel and '
                    'use Flagged only to check them first.',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ],
                const SizedBox(height: 12),
                Text('Paid from', style: Theme.of(ctx).textTheme.labelLarge),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final o in options)
                      ChoiceChip(
                        label: Text(o),
                        selected: o == selected,
                        onSelected: (_) => setLocal(() => selected = o),
                      ),
                  ],
                ),
                if (failedChecks) ...[
                  const SizedBox(height: 12),
                  Text(
                    'The statement checks failed, so some rows may be wrong. '
                    'Look at them before you post.',
                    style: TextStyle(
                      color: Theme.of(ctx).colorScheme.error,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                const Text(
                    'A posted expense cannot be edited. A mistake is fixed by voiding it.'),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: ((s.cashDepositRows > 0 ||
                          s.ownerPaymentRows > 0 ||
                          s.ownerReceiptRows > 0) &&
                      drawsOnPettyCash(selected))
                  ? null
                  : () => Navigator.of(ctx).pop(selected),
              child: Text(failedChecks ? 'Post anyway' : 'Post'),
            ),
          ],
        ),
      ),
    );
    if (paidFrom == null || !mounted) return;

    final result = await _c.post(paidFrom: paidFrom);
    if (!mounted) return;
    if (!result.ok) {
      _snack(result.error ?? 'The expenses could not be posted.', error: true);
      return;
    }
    final what = _recordsText(result.expenseCount, result.repaymentCount,
        topUps: result.topUpCount,
        cashDeposits: result.cashDepositCount,
        ownerPayments: result.fundEntryCount);
    // With no ticked money out, show what came in instead of zero.
    final onlyCredits = result.expenseCount +
            result.repaymentCount +
            result.topUpCount +
            result.fundEntryCount -
            result.ownerReceiptCount ==
        0;
    final shown = onlyCredits
        ? result.cashDepositTotal + result.ownerReceiptTotal
        : result.total;
    final done = 'Posted ${result.count} '
        '${result.count == 1 ? 'row' : 'rows'} (${fmt(shown)}) as '
        '$what. You can undo this import from the start screen.';
    _snack(
      result.historySaved
          ? done
          : '$done This import could not be remembered on this device, so '
              'importing the same statement again would post duplicates.',
      error: !result.historySaved,
    );
  }

  // ---------------------------------------------------------------------
  // Screen
  // ---------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return ListenableBuilder(
      listenable: _c,
      builder: (context, _) {
        if (!FinanceRepository.instance.isReady) {
          return const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text('Finance data is not available on this device.'),
            ),
          );
        }
        return _c.hasStatement ? _reviewView(context) : _startView(context);
      },
    );
  }

  Widget _startView(BuildContext context) {
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Import a bank statement',
                    style: theme.textTheme.titleMedium),
                const SizedBox(height: 8),
                Text(
                  'Choose the Excel (.xlsx) or CSV file from your bank. '
                  'The app reads every row, suggests a category for each '
                  'one and lets you check it first. Nothing is saved as an '
                  'expense until you confirm.',
                  style: theme.textTheme.bodyMedium,
                ),
                const SizedBox(height: 16),
                if (_busy)
                  const Center(
                    child: Padding(
                      padding: EdgeInsets.all(8),
                      child: Column(
                        children: [
                          CircularProgressIndicator(),
                          SizedBox(height: 8),
                          Text('Reading the statement...'),
                        ],
                      ),
                    ),
                  )
                else
                  FilledButton.icon(
                    onPressed: _pickFile,
                    icon: const Icon(Icons.file_open_outlined),
                    label: const Text('Choose statement file'),
                  ),
                const SizedBox(height: 8),
                TextButton.icon(
                  onPressed: _busy ? null : _openSettings,
                  icon: const Icon(Icons.tune),
                  label: const Text('Import settings'),
                ),
              ],
            ),
          ),
        ),
        ..._batchCards(context),
        if (_error != null) ...[
          const SizedBox(height: 12),
          Card(
            color: theme.colorScheme.errorContainer,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Text(_error!,
                  style: TextStyle(color: theme.colorScheme.onErrorContainer)),
            ),
          ),
        ],
      ],
    );
  }

  List<_Item> _items() {
    final items = <_Item>[const _TopItem()];
    final groups = _c.groups(_categoryName);
    if (_c.review.rows.isEmpty) {
      items.add(const _NoteItem('No spending rows were found in this statement.'));
    } else if (groups.isEmpty) {
      items.add(const _NoteItem('No flagged rows. Every ticked row has a category.'));
    }
    for (final g in groups) {
      items.add(_GroupItem(g));
      for (final r in g.rows) {
        items.add(_RowItem(r));
      }
    }
    final leftOut = _c.review.leftOut;
    if (_c.showLeftOut && !_c.flaggedOnly && leftOut.isNotEmpty) {
      items.add(_LeftOutHeaderItem(leftOut.length));
      for (final r in leftOut) {
        items.add(_LeftOutItem(r));
      }
    }
    return items;
  }

  Widget _reviewView(BuildContext context) {
    final fmt = _formatter(context);
    final dayFmt = DateFormat('d MMM yyyy');
    final items = _items();
    return Column(
      children: [
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.fromLTRB(0, 8, 0, 8),
            itemCount: items.length,
            itemBuilder: (context, i) {
              final item = items[i];
              if (item is _TopItem) return _top(context, fmt, dayFmt);
              if (item is _GroupItem) return _groupHeader(context, item.group, fmt);
              if (item is _RowItem) return _rowTile(context, item.row, fmt, dayFmt);
              if (item is _LeftOutHeaderItem) {
                return Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                  child: Text(
                    'Left out of the import (${item.count}). Tap money in '
                    'that is cash you banked to mark it as a cash deposit.',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                );
              }
              if (item is _LeftOutItem) {
                return _leftOutTile(context, item.row, fmt, dayFmt);
              }
              if (item is _NoteItem) {
                return Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(item.text),
                );
              }
              return const SizedBox.shrink();
            },
          ),
        ),
        _summaryBar(context, fmt),
      ],
    );
  }

  Widget _top(BuildContext context, String Function(double) fmt, DateFormat dayFmt) {
    final theme = Theme.of(context);
    final parsed = _c.parsed!;
    final summary = _c.summary;

    DateTime? first;
    DateTime? last;
    for (final t in parsed.transactions) {
      if (first == null || t.date.isBefore(first)) first = t.date;
      if (last == null || t.date.isAfter(last)) last = t.date;
    }
    final bank = bankNameFromProfileId(parsed.profile.id);
    final account = _c.accountKey == null ? '' : accountKeyLabel(_c.accountKey!);
    final customer = parsed.metadata.customerName;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.description_outlined),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _c.fileName ?? 'Statement',
                          style: theme.textTheme.titleSmall,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      IconButton(
                        tooltip: 'Refresh suggestions',
                        icon: const Icon(Icons.refresh),
                        onPressed: _c.reloadRules,
                      ),
                      IconButton(
                        tooltip: 'Import settings',
                        icon: const Icon(Icons.tune),
                        onPressed: _openSettings,
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text('$bank statement \u00B7 $account'),
                  if (customer != null && customer.isNotEmpty) Text(customer),
                  Text(
                    '${parsed.transactions.length} rows'
                    '${first == null ? '' : ' \u00B7 ${dayFmt.format(first)} to ${dayFmt.format(last!)}'}'
                    ' \u00B7 money out ${fmt(parsed.totalDebit)}',
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 12),
                  SegmentedButton<AccountRole>(
                    segments: const [
                      ButtonSegment<AccountRole>(
                          value: AccountRole.business, label: Text('Business')),
                      ButtonSegment<AccountRole>(
                          value: AccountRole.personal, label: Text('Personal')),
                    ],
                    selected: {_c.role},
                    onSelectionChanged: (s) async {
                      final ok = await _c.setRole(s.first);
                      if (!ok) _snack(_notSavedText, error: true);
                    },
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _c.role == AccountRole.personal
                        ? 'Rows from a personal account start unticked, so '
                            'spending already counted from the business '
                            'account is not counted twice. Tick any back in.'
                        : 'Ticked rows are the ones that would be posted as '
                            'business expenses.',
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: _c.close,
                      icon: const Icon(Icons.swap_horiz),
                      label: const Text('Choose another file'),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          _validationCard(context),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 8,
                  children: [
                    FilterChip(
                      label: Text('Flagged only (${summary.flaggedRows})'),
                      selected: _c.flaggedOnly,
                      onSelected: _c.setFlaggedOnly,
                    ),
                    FilterChip(
                      label: Text('Left out (${summary.leftOutRows})'),
                      selected: _c.showLeftOut,
                      onSelected: _c.setShowLeftOut,
                    ),
                  ],
                ),
              ),
              PopupMenuButton<String>(
                tooltip: 'More',
                onSelected: (v) {
                  if (v == 'skip_flagged') _c.skipAllFlagged();
                  if (v == 'reset') _c.resetTicks();
                },
                itemBuilder: (_) => const [
                  PopupMenuItem<String>(
                      value: 'skip_flagged', child: Text('Untick all flagged rows')),
                  PopupMenuItem<String>(
                      value: 'reset', child: Text('Reset ticks to suggestions')),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _validationCard(BuildContext context) {
    final theme = Theme.of(context);
    final report = _c.validation!;
    final issues = _c.classification?.issues ?? const <ParseIssue>[];

    final errors = report.findings
        .where((f) => f.severity == FindingSeverity.error)
        .length;
    final warnings = report.findings
            .where((f) => f.severity == FindingSeverity.warning)
            .length +
        issues.length;
    final infos = report.findings
        .where((f) => f.severity == FindingSeverity.info)
        .toList();

    if (errors == 0 && warnings == 0 && infos.isEmpty) {
      return Card(
        margin: EdgeInsets.zero,
        child: ListTile(
          leading: Icon(Icons.check_circle, color: Colors.green.shade700),
          title: const Text('Statement checks passed'),
        ),
      );
    }
    if (errors == 0 && warnings == 0) {
      return Card(
        margin: EdgeInsets.zero,
        child: ListTile(
          leading: const Icon(Icons.info_outline),
          title: Text(infos.first.message),
        ),
      );
    }

    const maxShown = 30;
    final lines = <Widget>[];
    var shown = 0;
    var hidden = 0;
    void addLine(IconData icon, String text) {
      if (shown >= maxShown) {
        hidden++;
        return;
      }
      shown++;
      lines.add(ListTile(
        dense: true,
        leading: Icon(icon, size: 20),
        title: Text(text),
      ));
    }

    for (final f in report.findings) {
      addLine(
        f.severity == FindingSeverity.error
            ? Icons.error_outline
            : f.severity == FindingSeverity.warning
                ? Icons.warning_amber_outlined
                : Icons.info_outline,
        f.message,
      );
    }
    for (final i in issues) {
      addLine(Icons.warning_amber_outlined, i.toString());
    }
    if (hidden > 0) {
      lines.add(Padding(
        padding: const EdgeInsets.all(16),
        child: Text('...and $hidden more.'),
      ));
    }

    final bad = errors > 0;
    final title = bad
        ? '$errors check${errors == 1 ? '' : 's'} failed'
            '${warnings > 0 ? ', $warnings to look at' : ''}'
        : '$warnings thing${warnings == 1 ? '' : 's'} to look at';
    return Card(
      margin: EdgeInsets.zero,
      color: bad
          ? theme.colorScheme.errorContainer
          : theme.colorScheme.tertiaryContainer,
      child: ExpansionTile(
        initiallyExpanded: bad,
        leading: Icon(bad ? Icons.error_outline : Icons.warning_amber_outlined),
        title: Text(title),
        subtitle: const Text('You can still review the rows. None were dropped.'),
        children: lines,
      ),
    );
  }

  Widget _groupHeader(
      BuildContext context, ReviewGroup g, String Function(double) fmt) {
    final theme = Theme.of(context);
    return Container(
      color: theme.colorScheme.surfaceContainerHighest,
      padding: const EdgeInsets.only(left: 16),
      child: Row(
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(g.name, style: theme.textTheme.titleSmall),
                  Text(
                    '${g.rows.length} row${g.rows.length == 1 ? '' : 's'}'
                    ' \u00B7 ${g.selectedCount} ticked'
                    ' \u00B7 ${fmt(g.selectedTotal)}',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ),
          PopupMenuButton<String>(
            tooltip: 'Actions for this group',
            onSelected: (v) {
              if (v == 'skip') _c.setGroupSelected(g, false);
              if (v == 'tick') _c.setGroupSelected(g, true);
              if (v == 'move') _moveGroup(g);
            },
            itemBuilder: (_) => [
              const PopupMenuItem<String>(
                  value: 'skip', child: Text('Untick all in this group')),
              const PopupMenuItem<String>(
                  value: 'tick', child: Text('Tick all in this group')),
              if (!g.isSplitGroup && !g.isPettyCashGroup && !g.isOwnerGroup)
                const PopupMenuItem<String>(
                    value: 'move',
                    child: Text('Move all to another category')),
            ],
          ),
        ],
      ),
    );
  }

  Widget _rowTile(BuildContext context, ReviewRow r,
      String Function(double) fmt, DateFormat dayFmt) {
    final theme = Theme.of(context);
    final dim = !r.selected;
    final dimStyle = dim ? TextStyle(color: theme.disabledColor) : null;
    return ListTile(
      tileColor: r.blockPost
          ? theme.colorScheme.errorContainer
          : r.flagged
              ? theme.colorScheme.tertiaryContainer
              : null,
      contentPadding: const EdgeInsets.only(left: 4, right: 12),
      leading: Checkbox(
        value: r.selected,
        onChanged: (v) => _c.toggleRow(r.id, v ?? false),
      ),
      title: Text(r.title,
          maxLines: 2, overflow: TextOverflow.ellipsis, style: dimStyle),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (r.subtitle != null && r.subtitle!.isNotEmpty)
            Text(r.subtitle!, maxLines: 2, overflow: TextOverflow.ellipsis),
          Text('${dayFmt.format(r.date)} \u00B7 row ${r.sourceRow}'),
          if (r.split != null)
            Text(_splitLine(r, fmt),
                maxLines: 3, overflow: TextOverflow.ellipsis),
          if (r.pettyCash)
            const Text('Cash withdrawal into petty cash (not an expense)'),
          if (r.ownerClass != null) Text(_ownerLine(r)),
          if (r.flagReason != null)
            Text(
              'Check: ${r.flagReason}',
              style: TextStyle(
                color: r.blockPost
                    ? theme.colorScheme.onErrorContainer
                    : theme.colorScheme.onTertiaryContainer,
                fontWeight: FontWeight.w600,
              ),
            ),
          if (!r.selected && r.skipLabel != null)
            Text('Unticked: ${r.skipLabel}', style: theme.textTheme.bodySmall),
        ],
      ),
      trailing: Text(
        fmt(r.amount),
        style: TextStyle(
          fontWeight: FontWeight.w600,
          color: dim ? theme.disabledColor : null,
        ),
      ),
      onTap: () => _openRow(r, fmt, dayFmt),
      onLongPress: () => settleRow(context, _c, r),
    );
  }

  Widget _leftOutTile(BuildContext context, LeftOutRow r,
      String Function(double) fmt, DateFormat dayFmt) {
    final tappable = r.canBeDeposit || r.cashDeposit;
    final owner = r.ownerIn;
    final reason = owner != null
        ? _receiptLine(owner)
        : r.cashDeposit
            ? 'Cash deposit (cash banked, not income)'
            : r.canBeDeposit
                ? '${r.reason}, tap if this is banked cash or owner money'
                : r.reason;
    return ListTile(
      dense: true,
      leading: Padding(
        padding: const EdgeInsets.only(left: 12),
        child: Icon(owner != null
            ? Icons.person_outline
            : r.cashDeposit
                ? Icons.account_balance_outlined
                : Icons.remove_circle_outline),
      ),
      title: Text(r.title, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Text('$reason \u00B7 ${dayFmt.format(r.date)}'
          ' \u00B7 row ${r.txn.sourceRow}'),
      trailing: Text(fmt(r.amount)),
      onTap: tappable ? () => _openDeposit(r, fmt, dayFmt) : null,
    );
  }

  /// The sheet for one bank credit: mark it as cash banked from the till or
  /// float (a cash deposit), or take the mark off.
  Future<void> _openDeposit(
      LeftOutRow r, String Function(double) fmt, DateFormat dayFmt) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(r.title, style: theme.textTheme.titleMedium),
                const SizedBox(height: 4),
                Text('${fmt(r.amount)} \u00B7 ${dayFmt.format(r.date)}'
                    ' \u00B7 row ${r.txn.sourceRow}'),
                if (r.txn.description.trim().isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text('Bank text', style: theme.textTheme.labelLarge),
                  Text(r.txn.description, style: theme.textTheme.bodySmall),
                ],
                const SizedBox(height: 12),
                const Text(
                    'Mark this only when it is cash from your till or petty '
                    'cash that you paid into the bank. Cash taken out of the '
                    'float is not income (the sale was already counted when '
                    'the customer paid) and not an expense, so profit does not '
                    'change. A customer paying by transfer or an outside loan '
                    'is not a cash deposit: leave those alone. For money from '
                    'an owner, use the button for that below.'),
                const SizedBox(height: 12),
                if (!r.cashDeposit)
                  FilledButton.icon(
                    onPressed: () {
                      Navigator.of(ctx).pop();
                      _c.setCashDeposit(r, true);
                    },
                    icon: const Icon(Icons.account_balance_outlined),
                    label: const Text('Mark as cash deposit'),
                  )
                else
                  OutlinedButton(
                    onPressed: () {
                      Navigator.of(ctx).pop();
                      _c.setCashDeposit(r, false);
                    },
                    child: const Text('Not a cash deposit'),
                  ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () {
                    Navigator.of(ctx).pop();
                    _openReceipt(r, fmt);
                  },
                  icon: const Icon(Icons.person_outline),
                  label: Text(r.ownerIn == null
                      ? 'Money from an owner'
                      : 'Change owner money'),
                ),
                if (r.ownerIn != null)
                  TextButton(
                    onPressed: () {
                      Navigator.of(ctx).pop();
                      _c.setOwnerReceipt(r, null);
                    },
                    child: const Text('Not money from an owner'),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// One line saying how a credit from an owner was classified.
  String _receiptLine(OwnerClass c) {
    final type = BusinessProfileRepository.instance.profile.type;
    final who = OwnersRepository.instance.byId(c.personId)?.name ??
        (c.sourceName.isEmpty ? null : c.sourceName);
    return '${FundKind.label(c.kind, type)}'
        '${who == null ? '' : ' from $who'} (not income)';
  }

  Future<void> _openReceipt(
      LeftOutRow r, String Function(double) fmt) async {
    final picked = await showModalBottomSheet<OwnerClass>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => _OwnerReceiptSheet(
        row: r,
        fmt: fmt,
        suggestedPersonId: _c.personMatching(r.txn.counterparty),
      ),
    );
    if (picked != null && mounted) _c.setOwnerReceipt(r, picked);
  }

  Widget _summaryBar(BuildContext context, String Function(double) fmt) {
    final theme = Theme.of(context);
    final s = _c.summary;
    final report = _c.validation;
    final failed = report?.hasErrors ?? false;
    final check = report == null
        ? ''
        : failed
            ? 'Checks failed'
            : report.hasWarnings
                ? 'Checks: warnings'
                : 'Checks passed';
    return Material(
      elevation: 8,
      color: theme.colorScheme.surface,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '${s.selectedRows} of ${s.totalRows} ticked \u00B7 '
                      '${fmt(s.selectedTotal)}',
                      style: theme.textTheme.titleSmall,
                    ),
                    Text(
                      'Unticked ${s.skippedRows} \u00B7 Flagged ${s.flaggedRows}'
                      ' \u00B7 Left out ${s.leftOutRows}'
                      '${s.cashDepositRows == 0 ? '' : ' \u00B7 Cash deposits ${s.cashDepositRows}'}'
                      '${s.ownerReceiptRows == 0 ? '' : ' \u00B7 Owner money in ${s.ownerReceiptRows}'}'
                      '${s.alreadyPostedRows == 0 ? '' : ' \u00B7 Already posted ${s.alreadyPostedRows}'}'
                      '${check.isEmpty ? '' : ' \u00B7 $check'}',
                      style: theme.textTheme.bodySmall,
                    ),
                    Text(
                      _c.postBlocker ??
                          (s.softFlaggedRows > 0
                              ? 'Ready to post. ${s.softFlaggedRows} flagged '
                                  '${s.softFlaggedRows == 1 ? 'row uses' : 'rows use'} '
                                  'a suggested category.'
                              : 'Ready to post. Nothing is saved until you tap Post.'),
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              FilledButton(
                onPressed: _c.canPost ? () => _post(fmt) : null,
                child: _c.posting
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Post'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Asks which account a statement is for, and whether it is a business or a
/// personal account. Shown only when the account is new.
class _AccountDialog extends StatefulWidget {
  const _AccountDialog({
    required this.profileId,
    required this.bankName,
    required this.number,
    required this.customer,
    required this.existingKeys,
    required this.rules,
  });

  final String profileId;
  final String bankName;
  final String? number;
  final String? customer;
  final List<String> existingKeys;
  final ImportRules rules;

  @override
  State<_AccountDialog> createState() => _AccountDialogState();
}

class _AccountDialogState extends State<_AccountDialog> {
  String? _existing;
  AccountRole _role = AccountRole.business;
  final TextEditingController _name = TextEditingController();
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.existingKeys.isNotEmpty) _existing = widget.existingKeys.first;
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _submit() {
    if (_existing != null) {
      final key = _existing!;
      Navigator.of(context).pop(_AccountChoice(
          key, widget.rules.roleFor(key) ?? AccountRole.business, false));
      return;
    }
    if (widget.number == null &&
        widget.existingKeys.isNotEmpty &&
        _name.text.trim().isEmpty) {
      setState(() => _error = 'Give this account a name to tell it apart.');
      return;
    }
    final key = accountKeyFor(
      profileId: widget.profileId,
      accountNumber: widget.number,
      label: _name.text,
    );
    Navigator.of(context).pop(_AccountChoice(key, _role, true));
  }

  @override
  Widget build(BuildContext context) {
    final hasExisting = widget.existingKeys.isNotEmpty;
    final isNew = _existing == null;
    final customer = widget.customer;
    return AlertDialog(
      title: const Text('Which account is this?'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.number != null
                ? '${widget.bankName} account ${widget.number}'
                    '${customer != null && customer.isNotEmpty ? ' ($customer)' : ''}.'
                : 'This ${widget.bankName} statement does not print an '
                    'account number.'),
            const SizedBox(height: 12),
            if (hasExisting)
              Wrap(
                spacing: 8,
                children: [
                  for (final k in widget.existingKeys)
                    ChoiceChip(
                      label: Text(accountKeyLabel(k)),
                      selected: _existing == k,
                      onSelected: (_) => setState(() => _existing = k),
                    ),
                  ChoiceChip(
                    label: const Text('A different account'),
                    selected: isNew,
                    onSelected: (_) => setState(() => _existing = null),
                  ),
                ],
              ),
            if (isNew) ...[
              if (widget.number == null) ...[
                const SizedBox(height: 8),
                TextField(
                  controller: _name,
                  textCapitalization: TextCapitalization.words,
                  decoration: InputDecoration(
                    labelText: 'Name for this account',
                    helperText: 'For example: Shop wallet. Optional.',
                    errorText: _error,
                  ),
                ),
              ],
              const SizedBox(height: 12),
              const Text('Is this a business or a personal account?'),
              const SizedBox(height: 8),
              SegmentedButton<AccountRole>(
                segments: const [
                  ButtonSegment<AccountRole>(
                      value: AccountRole.business, label: Text('Business')),
                  ButtonSegment<AccountRole>(
                      value: AccountRole.personal, label: Text('Personal')),
                ],
                selected: {_role},
                onSelectionChanged: (s) => setState(() => _role = s.first),
              ),
            ] else ...[
              const SizedBox(height: 8),
              Text('Saved as a ${widget.rules.roleFor(_existing!) == AccountRole.personal ? 'personal' : 'business'} account.'),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _submit, child: const Text('Continue')),
      ],
    );
  }
}

/// What the split sheet hands back: a split, or null to take the split off.
/// Chooses what a transfer to an owner was (loan repayment, dividend, advance
/// or drawings) and who it went to. Only choices that can be saved are
/// offered: a dividend goes to a shareholder who holds shares on that date, an
/// advance to a director, a loan repayment to someone the company still owes.
class _OwnerClassSheet extends StatefulWidget {
  final ReviewRow row;
  final String Function(double) fmt;
  final OwnerClass? initial;
  final String? suggestedPersonId;

  const _OwnerClassSheet({
    required this.row,
    required this.fmt,
    this.initial,
    this.suggestedPersonId,
  });

  @override
  State<_OwnerClassSheet> createState() => _OwnerClassSheetState();
}

class _OwnerClassSheetState extends State<_OwnerClassSheet> {
  late final String _type;
  late final List<String> _kinds;
  String? _kind;
  String? _personId;
  String? _loanId;

  /// Tax withheld on a dividend paid, as typed. Empty means none.
  final TextEditingController _withheld = TextEditingController();

  @override
  void dispose() {
    _withheld.dispose();
    super.dispose();
  }

  /// The tax withheld in minor units: zero when nothing is typed, null when
  /// what is typed is not an amount.
  int? get _withheldMinor {
    final t = _withheld.text.replaceAll(',', '').trim();
    if (t.isEmpty) return 0;
    final v = double.tryParse(t);
    if (v == null || !v.isFinite || v < 0) return null;
    return (v * 100).round();
  }

  @override
  void initState() {
    super.initState();
    _type = BusinessProfileRepository.instance.profile.type;
    final allowed = FundKind.acceptedFor(_type);
    _kinds = [
      for (final k in OwnerClass.statementKinds)
        if (allowed.contains(k)) k,
    ];
    final init = widget.initial;
    if (init != null && init.withheldMinor > 0) {
      _withheld.text = (init.withheldMinor / 100).toStringAsFixed(2);
    }
    if (init != null && _kinds.contains(init.kind)) {
      _kind = init.kind;
      _personId = init.personId;
      _loanId = init.loanId.isEmpty ? null : init.loanId;
    } else if (_kinds.length == 1) {
      _kind = _kinds.single;
    }
    _settlePerson();
  }

  bool _canReceive(OwnerPerson p, String kind) {
    if (kind == FundKind.dividend) {
      return p.hasRole(OwnerRole.shareholder) && p.sharesAt(widget.row.date) > 0;
    }
    if (kind == FundKind.directorAdvance) return p.hasRole(OwnerRole.director);
    if (kind == FundKind.loanRepayment) {
      return FundsRepository.instance.ownerLoansFor(p.id).isNotEmpty;
    }
    if (kind == FundKind.dividendPaid) {
      // Only a shareholder with a declared dividend still unpaid on the day.
      return p.hasRole(OwnerRole.shareholder) &&
          dividendPayableMinor(FundsRepository.instance.all(), p.id,
                  asOf: widget.row.date) >
              0;
    }
    if (kind == FundKind.expenseRepaid) {
      return expenseOwedMinor(FundsRepository.instance.all(),
              personId: p.id, asOf: widget.row.date) >
          0;
    }
    return true;
  }

  List<OwnerPerson> _people() {
    final kind = _kind;
    final owners = OwnersRepository.instance;
    if (kind == null || !owners.isReady) return const [];
    return [
      for (final p in owners.active())
        if (_canReceive(p, kind)) p,
    ];
  }

  List<LoanSnapshot> _loans() {
    final pid = _personId;
    if (_kind != FundKind.loanRepayment || pid == null) return const [];
    return FundsRepository.instance.ownerLoansFor(pid);
  }

  /// Keeps the person and the loan to choices that are still offered.
  void _settlePerson() {
    final people = _people();
    if (!people.any((p) => p.id == _personId)) {
      final s = widget.suggestedPersonId;
      if (s != null && people.any((p) => p.id == s)) {
        _personId = s;
      } else if (people.length == 1) {
        _personId = people.single.id;
      } else {
        _personId = null;
      }
    }
    final loans = _loans();
    if (!loans.any((l) => l.loan.id == _loanId)) _loanId = null;
  }

  String _noOneText(String kind) {
    if (kind == FundKind.dividend) {
      return 'No one can be paid a dividend on this date: it goes to a '
          'shareholder who holds shares that day. Check the people register.';
    }
    if (kind == FundKind.directorAdvance) {
      return 'No director is in the people register. Add one first.';
    }
    if (kind == FundKind.loanRepayment) {
      return 'No one is owed on a loan. Enter the loan under '
          'Director/Shareholder Funds first.';
    }
    if (kind == FundKind.dividendPaid) {
      return 'No shareholder has a declared dividend still unpaid on this '
          'date. Declare the dividend under Director/Shareholder Funds first.';
    }
    if (kind == FundKind.expenseRepaid) {
      return 'The business owes no one for expenses they paid, as at this '
          'date. Enter the expense under Director/Shareholder Funds first.';
    }
    return 'No one is in the people register. Add the owner first.';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final kind = _kind;
    final people = _people();
    final loans = _loans();
    final needLoanChoice = loans.length > 1;
    final ready = kind != null &&
        _personId != null &&
        _withheldMinor != null &&
        (!needLoanChoice || _loanId != null);
    final dayFmt = DateFormat('d MMM yyyy');

    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
            16, 16, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Transfer to an owner', style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            Text('${widget.row.title} \u00B7 ${widget.fmt(widget.row.amount)}'
                ' \u00B7 ${dayFmt.format(widget.row.date)}'),
            const SizedBox(height: 8),
            const Text(
                'This is not a business expense. It is saved in '
                'Director/Shareholder Funds, out of the bank account you '
                'choose when you post.'),
            const SizedBox(height: 12),
            if (_kinds.isEmpty)
              const Text(
                  'Choose and save the business type first, then classify '
                  'this transfer.')
            else ...[
              Text('What was it?', style: theme.textTheme.labelLarge),
              const SizedBox(height: 4),
              Wrap(
                spacing: 8,
                children: [
                  for (final k in _kinds)
                    ChoiceChip(
                      label: Text(FundKind.label(k, _type)),
                      selected: k == kind,
                      onSelected: (_) => setState(() {
                        _kind = k;
                        _settlePerson();
                      }),
                    ),
                ],
              ),
              if (kind != null) ...[
                const SizedBox(height: 4),
                Text(FundKind.help(kind), style: theme.textTheme.bodySmall),
                if (kind == FundKind.directorAdvance) ...[
                  const SizedBox(height: 4),
                  Text(camaAdvanceEntryWarning,
                      style: TextStyle(color: theme.colorScheme.error)),
                ],
                const SizedBox(height: 12),
                if (people.isEmpty)
                  Text(_noOneText(kind),
                      style: TextStyle(color: theme.colorScheme.error))
                else
                  DropdownButtonFormField<String>(
                    key: ValueKey('person_$kind'),
                    initialValue: _personId,
                    decoration: const InputDecoration(
                      labelText: 'Paid to',
                      border: OutlineInputBorder(),
                    ),
                    items: [
                      for (final p in people)
                        DropdownMenuItem(value: p.id, child: Text(p.name)),
                    ],
                    onChanged: (v) => setState(() {
                      _personId = v;
                      _settlePerson();
                    }),
                  ),
                if (needLoanChoice) ...[
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    key: ValueKey('loan_$_personId'),
                    initialValue: _loanId,
                    decoration: const InputDecoration(
                      labelText: 'Which loan',
                      border: OutlineInputBorder(),
                    ),
                    items: [
                      for (final l in loans)
                        DropdownMenuItem(
                          value: l.loan.id,
                          child: Text(
                              '${dayFmt.format(l.loan.dateReceived)}: '
                              '${widget.fmt(l.outstandingMinor / 100.0)} owed'),
                        ),
                    ],
                    onChanged: (v) => setState(() => _loanId = v),
                  ),
                ],
                if (kind == FundKind.dividendPaid) ...[
                  const SizedBox(height: 12),
                  TextField(
                    controller: _withheld,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                      labelText: 'Tax withheld (optional)',
                      helperText: 'The statement shows only the cash paid. '
                          'If tax was withheld, enter it: the dividend '
                          'settled is the cash plus this.',
                      helperMaxLines: 3,
                      errorText: _withheldMinor == null
                          ? 'Enter an amount, or leave it empty'
                          : null,
                      border: const OutlineInputBorder(),
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ],
              ],
            ],
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Cancel'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton(
                    onPressed: !ready
                        ? null
                        : () => Navigator.of(context).pop(OwnerClass(
                              kind: kind,
                              personId: _personId!,
                              loanId: kind == FundKind.loanRepayment
                                  ? (loans.length == 1
                                      ? loans.single.loan.id
                                      : (_loanId ?? ''))
                                  : '',
                              withheldMinor: kind == FundKind.dividendPaid
                                  ? (_withheldMinor ?? 0)
                                  : 0,
                            )),
                    child: const Text('Use this'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Asks what a credit from an owner was, and who paid it.
class _OwnerReceiptSheet extends StatefulWidget {
  final LeftOutRow row;
  final String Function(double) fmt;
  final String? suggestedPersonId;

  const _OwnerReceiptSheet({
    required this.row,
    required this.fmt,
    this.suggestedPersonId,
  });

  @override
  State<_OwnerReceiptSheet> createState() => _OwnerReceiptSheetState();
}

class _OwnerReceiptSheetState extends State<_OwnerReceiptSheet> {
  late final String _type = BusinessProfileRepository.instance.profile.type;
  late final List<String> _kinds = [
    for (final k in OwnerClass.incomingKinds)
      if (FundKind.acceptedFor(_type).contains(k)) k,
  ];
  late String? _kind = widget.row.ownerIn?.kind;
  late String? _personId =
      widget.row.ownerIn?.personId ?? widget.suggestedPersonId;

  /// Who gave an outside grant. Starts as the name on the statement.
  late final TextEditingController _source = TextEditingController(
    text: (widget.row.ownerIn?.sourceName.isNotEmpty ?? false)
        ? widget.row.ownerIn!.sourceName
        : _clip(widget.row.title.trim()),
  );

  static String _clip(String s) => s.length <= FundsRepository.maxNameLength
      ? s
      : s.substring(0, FundsRepository.maxNameLength);

  @override
  void dispose() {
    _source.dispose();
    super.dispose();
  }

  List<OwnerPerson> _people() {
    final owners = OwnersRepository.instance;
    if (!owners.isReady) return const [];
    return [
      for (final p in owners.active())
        if (((_kind != FundKind.shares && _kind != FundKind.depositForShares) ||
                p.hasRole(OwnerRole.shareholder)) &&
            (_kind != FundKind.advanceReturned ||
                p.hasRole(OwnerRole.director)))
          p,
    ];
  }

  /// True when owner funds already holds money in of the same amount within
  /// three days, which may be this credit typed in by hand.
  bool _maybeEntered() => FundsRepository.instance.all().any((e) =>
      !e.isVoided &&
      FundKind.isMoneyIn(e.kind) &&
      e.amountMinor == (widget.row.amount * 100).round() &&
      e.date.difference(widget.row.date).inDays.abs() <= 3);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final kind = _kind;
    final people = _people();
    final person = people.any((p) => p.id == _personId) ? _personId : null;
    final isGrant = kind == FundKind.outsideGrant;
    final source = _source.text.trim();
    final ready = kind != null &&
        (isGrant
            ? source.isNotEmpty && source.length <= FundsRepository.maxNameLength
            : (person != null || kind == FundKind.undecided));
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Money from an owner', style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            Text('${widget.row.title} \u00B7 ${widget.fmt(widget.row.amount)}'
                ' \u00B7 ${DateFormat('d MMM yyyy').format(widget.row.date)}'),
            const SizedBox(height: 8),
            const Text('This is not income. It is saved in '
                'Director/Shareholder Funds when you post.'),
            if (_maybeEntered())
              Text(
                'Owner funds already has money in of this amount near this '
                'date. If it is the same money, do not add it again.',
                style: TextStyle(color: theme.colorScheme.error),
              ),
            const SizedBox(height: 12),
            if (_kinds.isEmpty)
              const Text('Choose and save the business type first.')
            else
              Wrap(
                spacing: 8,
                children: [
                  for (final k in _kinds)
                    ChoiceChip(
                      label: Text(FundKind.label(k, _type)),
                      selected: k == kind,
                      onSelected: (_) => setState(() => _kind = k),
                    ),
                ],
              ),
            if (kind != null) ...[
              Text(FundKind.help(kind), style: theme.textTheme.bodySmall),
              const SizedBox(height: 12),
              if (isGrant)
                TextField(
                  controller: _source,
                  maxLength: FundsRepository.maxNameLength,
                  decoration: const InputDecoration(
                    labelText: 'Who gave it',
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (_) => setState(() {}),
                )
              else if (people.isEmpty)
                const Text('No one suitable is in the people register.')
              else
                DropdownButtonFormField<String>(
                  key: ValueKey('from_$kind'),
                  initialValue: person,
                  decoration: InputDecoration(
                    labelText: kind == FundKind.undecided
                        ? 'From (optional)'
                        : 'From',
                    border: const OutlineInputBorder(),
                  ),
                  items: [
                    for (final p in people)
                      DropdownMenuItem(value: p.id, child: Text(p.name)),
                  ],
                  onChanged: (v) => setState(() => _personId = v),
                ),
            ],
            const SizedBox(height: 16),
            FilledButton(
              onPressed: !ready
                  ? null
                  : () => Navigator.of(context)
                      .pop(OwnerClass(
                      kind: kind,
                      personId: isGrant ? '' : (person ?? ''),
                      sourceName: isGrant ? source : '')),
              child: const Text('Use this'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancel'),
            ),
          ],
        ),
      ),
    );
  }
}

class _SplitResult {
  final RowSplit? split;
  final bool remember;

  const _SplitResult(this.split, this.remember);
}

class _PartEdit {
  SplitPartKind kind;
  String? categoryId;
  final TextEditingController amount;

  _PartEdit(this.kind, this.categoryId, String text)
      : amount = TextEditingController(text: text);
}

/// Splits one statement debit into parts: expense categories, loan principal
/// and loan interest. Shows what is still unassigned as the user types.
class _SplitSheet extends StatefulWidget {
  final ReviewRow row;
  final List<LoanChoice> loans;
  final String? initialLoanId;

  /// Starts a loan repayment: a principal part and an interest part, where
  /// the interest is the debit minus the principal.
  final bool loanShortcut;
  final String Function(double) fmt;
  final String Function(String? categoryId) categoryName;
  final Future<String?> Function(String? current) pickCategory;

  const _SplitSheet({
    required this.row,
    required this.loans,
    required this.initialLoanId,
    required this.loanShortcut,
    required this.fmt,
    required this.categoryName,
    required this.pickCategory,
  });

  @override
  State<_SplitSheet> createState() => _SplitSheetState();
}

class _SplitSheetState extends State<_SplitSheet> {
  final List<_PartEdit> _parts = [];
  String? _loanId;
  bool _remember = true;
  bool _autoInterest = false;

  int get _debit => (widget.row.amount * 100).round();

  static String _text(int kobo) => (kobo / 100.0).toStringAsFixed(2);

  static int _koboOf(String text) {
    final v = double.tryParse(text.replaceAll(',', '').trim());
    if (v == null || v.isNaN || v.isInfinite || v < 0) return 0;
    return (v * 100).round();
  }

  @override
  void initState() {
    super.initState();
    _loanId = widget.initialLoanId;
    final initial = widget.row.split;
    if (initial != null) {
      for (final p in initial.parts) {
        _parts.add(_PartEdit(p.kind, p.categoryId, _text(p.amountKobo)));
      }
    } else if (widget.loanShortcut) {
      _parts.add(_PartEdit(SplitPartKind.loanPrincipal, null, ''));
      _parts.add(_PartEdit(SplitPartKind.loanInterest, null, _text(_debit)));
      _autoInterest = true;
    } else {
      _parts.add(
          _PartEdit(SplitPartKind.expense, widget.row.categoryId, _text(_debit)));
      _parts.add(_PartEdit(SplitPartKind.expense, null, ''));
    }
  }

  @override
  void dispose() {
    for (final p in _parts) {
      p.amount.dispose();
    }
    super.dispose();
  }

  int get _assigned {
    var sum = 0;
    for (final p in _parts) {
      sum += _koboOf(p.amount.text);
    }
    return sum;
  }

  bool get _hasLoanPart => _parts.any(
      (p) => p.kind != SplitPartKind.expense && _koboOf(p.amount.text) > 0);

  void _afterAmountEdit(_PartEdit edited) {
    if (edited.kind == SplitPartKind.loanInterest) _autoInterest = false;
    if (_autoInterest) {
      var principal = 0;
      for (final p in _parts) {
        if (p.kind == SplitPartKind.loanPrincipal) {
          principal += _koboOf(p.amount.text);
        }
      }
      final rest = _debit - principal;
      for (final p in _parts) {
        if (p.kind == SplitPartKind.loanInterest) {
          p.amount.text = rest > 0 ? _text(rest) : '';
        }
      }
    }
    setState(() {});
  }

  void _useTheRest() {
    final rest = _debit - _assigned;
    if (rest <= 0 || _parts.isEmpty) return;
    final last = _parts.last;
    last.amount.text = _text(_koboOf(last.amount.text) + rest);
    setState(() {});
  }

  Future<void> _chooseCategory(_PartEdit p) async {
    final id = await widget.pickCategory(p.categoryId);
    if (id == null || !mounted) return;
    setState(() => p.categoryId = id);
  }

  RowSplit _build() {
    return RowSplit(
      parts: [
        for (final p in _parts)
          if (_koboOf(p.amount.text) > 0)
            switch (p.kind) {
              SplitPartKind.expense =>
                SplitPart.expense(p.categoryId, _koboOf(p.amount.text)),
              SplitPartKind.loanPrincipal =>
                SplitPart.principal(_koboOf(p.amount.text)),
              SplitPartKind.loanInterest =>
                SplitPart.interest(_koboOf(p.amount.text)),
            },
      ],
      loanId: _loanId,
    ).normalized();
  }

  String _lenderType(String t) =>
      t.isEmpty ? t : '${t[0].toUpperCase()}${t.substring(1)}';

  Widget _partCard(BuildContext context, int i) {
    final p = _parts[i];
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Wrap(
                    spacing: 8,
                    children: [
                      for (final k in SplitPartKind.values)
                        ChoiceChip(
                          label: Text(switch (k) {
                            SplitPartKind.expense => 'Expense',
                            SplitPartKind.loanPrincipal => 'Loan principal',
                            SplitPartKind.loanInterest => 'Loan interest',
                          }),
                          selected: p.kind == k,
                          onSelected: (_) => setState(() => p.kind = k),
                        ),
                    ],
                  ),
                ),
                if (_parts.length > 1)
                  IconButton(
                    tooltip: 'Remove this part',
                    icon: const Icon(Icons.close),
                    onPressed: () => setState(() {
                      _parts.removeAt(i).amount.dispose();
                    }),
                  ),
              ],
            ),
            if (p.kind == SplitPartKind.expense) ...[
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: () => _chooseCategory(p),
                child: Text(
                  p.categoryId == null
                      ? 'Choose a category'
                      : widget.categoryName(p.categoryId),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
            const SizedBox(height: 8),
            TextField(
              controller: p.amount,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(
                labelText: 'Amount',
                border: OutlineInputBorder(),
              ),
              onChanged: (_) => _afterAmountEdit(p),
            ),
          ],
        ),
      ),
    );
  }

  Widget _loanSection(BuildContext context) {
    final theme = Theme.of(context);
    if (widget.loans.isEmpty) {
      return Text(
        'Add the loan in the Loans section first. The import never creates '
        'a loan.',
        style: TextStyle(
            color: theme.colorScheme.error, fontWeight: FontWeight.w600),
      );
    }
    final day = DateFormat('d MMM yyyy');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Which loan is this repayment for?',
            style: theme.textTheme.labelLarge),
        for (final l in widget.loans)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(l.id == _loanId
                ? Icons.radio_button_checked
                : Icons.radio_button_unchecked),
            title: Text('${l.lenderName} (${_lenderType(l.lenderType)})'),
            subtitle: Text(
              'Received ${day.format(l.dateReceived)}\n'
              'Original ${widget.fmt(l.principalKobo / 100.0)} \u00B7 '
              'Still owed ${widget.fmt(l.outstandingKobo / 100.0)}',
            ),
            isThreeLine: true,
            onTap: () => setState(() => _loanId = l.id),
          ),
        if (widget.row.payee != null && _loanId != null)
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: _remember,
            title: Text('Remember this loan for ${widget.row.payee}'),
            onChanged: (v) => setState(() => _remember = v ?? false),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final rest = _debit - _assigned;
    final balanced = rest == 0;
    final canApply = _build().parts.isNotEmpty;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Split ${widget.row.title}',
                  style: theme.textTheme.titleMedium),
              const SizedBox(height: 4),
              Text('Statement debit: ${widget.fmt(widget.row.amount)}'),
              const SizedBox(height: 12),
              for (var i = 0; i < _parts.length; i++) _partCard(context, i),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => setState(() =>
                      _parts.add(_PartEdit(SplitPartKind.expense, null, ''))),
                  icon: const Icon(Icons.add),
                  label: const Text('Add a part'),
                ),
              ),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      balanced
                          ? 'Everything is assigned.'
                          : rest > 0
                              ? 'Left to assign: ${widget.fmt(rest / 100.0)}'
                              : 'Too much by ${widget.fmt(-rest / 100.0)}',
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: balanced ? null : theme.colorScheme.error,
                      ),
                    ),
                  ),
                  if (rest > 0)
                    TextButton(
                      onPressed: _useTheRest,
                      child: const Text('Put the rest in the last part'),
                    ),
                ],
              ),
              if (_hasLoanPart) ...[
                const Divider(),
                _loanSection(context),
              ],
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Cancel'),
                  ),
                  if (widget.row.split != null)
                    TextButton(
                      onPressed: () =>
                          Navigator.of(context).pop(const _SplitResult(null, false)),
                      child: const Text('Remove split'),
                    ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: canApply
                        ? () {
                            final split = _build();
                            Navigator.of(context).pop(_SplitResult(
                                split, _remember && split.loanId != null));
                          }
                        : null,
                    child: const Text('Apply'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
