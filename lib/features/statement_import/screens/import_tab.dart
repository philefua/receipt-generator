import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../../state/app_state_controller.dart';
import '../../finance/finance_repository.dart';
import '../../finance/models/expense_category.dart';
import '../import_batch.dart';
import '../import_review.dart';
import '../import_review_controller.dart';
import '../raw_sheet.dart';
import '../rules/import_rules.dart';
import '../rules/rules_transfer.dart';
import '../statement_loader.dart';
import '../statement_parser.dart';
import '../statement_validator.dart';
import 'import_settings_page.dart';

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
                OutlinedButton.icon(
                  onPressed: () async {
                    Navigator.of(ctx).pop();
                    await _changeCategory(r);
                  },
                  icon: const Icon(Icons.category_outlined),
                  label: const Text('Change category'),
                ),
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
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Undo this import?'),
        content: Text(
          'This voids the $n ${n == 1 ? 'expense' : 'expenses'} '
          '(${fmt(b.total)}) posted from ${b.fileName}. They stay in the '
          'Expenses list, struck through, and the statement rows can be '
          'imported again.',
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
    final rest = n - r.count;
    _snack('Undone: ${r.count} ${r.count == 1 ? 'expense' : 'expenses'} voided'
        '${rest > 0 ? ' ($rest were already voided)' : ''}.');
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
                'Undo voids every expense an import posted. Nothing is '
                'deleted.',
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
                    '${b.expenseIds.length} '
                    '${b.expenseIds.length == 1 ? 'expense' : 'expenses'} '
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
              'Post ${s.selectedRows} ${s.selectedRows == 1 ? 'expense' : 'expenses'}?'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${fmt(s.selectedTotal)} will be saved as expenses.'),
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
              onPressed: () => Navigator.of(ctx).pop(selected),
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
    final noun = result.count == 1 ? 'expense' : 'expenses';
    final done = 'Posted ${result.count} $noun (${fmt(result.total)}). '
        'They are on the Expenses tab. You can undo this import from the '
        'start screen.';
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
                    'Left out of the import (${item.count})',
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
            itemBuilder: (_) => const [
              PopupMenuItem<String>(
                  value: 'skip', child: Text('Untick all in this group')),
              PopupMenuItem<String>(
                  value: 'tick', child: Text('Tick all in this group')),
              PopupMenuItem<String>(
                  value: 'move', child: Text('Move all to another category')),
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
      tileColor: r.flagged ? theme.colorScheme.tertiaryContainer : null,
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
          if (r.flagReason != null)
            Text(
              'Check: ${r.flagReason}',
              style: TextStyle(
                color: theme.colorScheme.onTertiaryContainer,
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
    );
  }

  Widget _leftOutTile(BuildContext context, LeftOutRow r,
      String Function(double) fmt, DateFormat dayFmt) {
    return ListTile(
      dense: true,
      leading: const Padding(
        padding: EdgeInsets.only(left: 12),
        child: Icon(Icons.remove_circle_outline),
      ),
      title: Text(r.title, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Text('${r.reason} \u00B7 ${dayFmt.format(r.date)}'
          ' \u00B7 row ${r.txn.sourceRow}'),
      trailing: Text(fmt(r.amount)),
    );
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
