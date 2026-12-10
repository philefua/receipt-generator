import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../finance/finance_repository.dart';
import '../../finance/models/expense_category.dart';
import '../import_rules_store.dart';
import '../rules/category_type.dart';
import '../rules/import_rules.dart';
import '../rules/rules_transfer.dart';

/// Manager-only: what the statement importer remembers between imports.
/// Reached from the Finance card in the Manager Backend, behind the password.
///
/// Every change is saved at once (no Save button). Nothing here touches an
/// expense: these settings only decide what the importer suggests.
class ImportSettingsPage extends StatefulWidget {
  const ImportSettingsPage({super.key});

  @override
  State<ImportSettingsPage> createState() => _ImportSettingsPageState();
}

class _ImportSettingsPageState extends State<ImportSettingsPage> {
  final ImportRulesStore _store = ImportRulesStore();
  late ImportRules _rules;
  String? _problem;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _rules = _store.load();
    _problem = _store.loadProblem;
  }

  // ---------------------------------------------------------------------
  // Helpers
  // ---------------------------------------------------------------------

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

  /// Categories a spending type can map to (not the Not in P&L group), or
  /// every group when [spendingOnly] is false.
  List<ExpenseCategory> _categories({
    required bool spendingOnly,
    bool includeArchived = false,
  }) {
    final repo = FinanceRepository.instance;
    final groups = spendingOnly
        ? const [ExpenseCategory.groupDirect, ExpenseCategory.groupOperating]
        : ExpenseCategory.groups;
    return [
      for (final g in groups)
        ...repo.expenseCategories(g, includeArchived: includeArchived),
    ];
  }

  String _categoryName(String id) {
    for (final c in _categories(spendingOnly: false, includeArchived: true)) {
      if (c.id == id) return c.archived ? '${c.name} (archived)' : c.name;
    }
    return 'A category that no longer exists';
  }

  Future<void> _save(ImportRules next) async {
    bool ok;
    try {
      ok = await _store.save(next);
    } catch (_) {
      ok = false;
    }
    if (!mounted) return;
    if (!ok) {
      _snack('Could not save. Please try again.', error: true);
      return;
    }
    setState(() {
      _rules = next;
      _problem = null;
    });
  }

  Future<String?> _askText({
    required String title,
    required String label,
    String? hint,
  }) async {
    final ctrl = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          decoration: InputDecoration(labelText: label, helperText: hint),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.of(ctx).pop(ctrl.text),
              child: const Text('Add')),
        ],
      ),
    );
    ctrl.dispose();
    return result;
  }

  // ---------------------------------------------------------------------
  // Sections
  // ---------------------------------------------------------------------

  Widget _typeTile(CategoryType type, List<ExpenseCategory> cats) {
    final theme = Theme.of(context);
    final mapped = _rules.typeMap[type];
    final selected = cats.any((c) => c.id == mapped) ? mapped : null;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          DropdownButtonFormField<String?>(
            key: ValueKey('type_${type.id}_$selected'),
            initialValue: selected,
            isExpanded: true,
            decoration: InputDecoration(labelText: type.label),
            items: [
              const DropdownMenuItem<String?>(
                  value: null, child: Text('Not set')),
              for (final c in cats)
                DropdownMenuItem<String?>(
                  value: c.id,
                  child: Text(c.name, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged:
                _busy ? null : (v) => _save(_rules.withTypeMapping(type, v)),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 2, left: 12),
            child: Text(
              mapped != null && selected == null
                  ? 'The category chosen before is archived or gone. Choose another.'
                  : 'Looks for: ${type.keywords.take(5).join(', ')}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: mapped != null && selected == null
                    ? theme.colorScheme.error
                    : null,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// A list of short texts the manager can add to and remove from.
  Widget _listEditor({
    required List<String> items,
    required String emptyText,
    required String addLabel,
    required String dialogTitle,
    required String fieldLabel,
    String? hint,
    required void Function(List<String>) onChanged,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (items.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child:
                Text(emptyText, style: Theme.of(context).textTheme.bodySmall),
          ),
        for (final s in items)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text(s),
            trailing: IconButton(
              tooltip: 'Remove',
              icon: const Icon(Icons.close),
              onPressed: _busy
                  ? null
                  : () => onChanged([
                        for (final x in items)
                          if (x != s) x,
                      ]),
            ),
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: _busy
                ? null
                : () async {
                    final v = await _askText(
                        title: dialogTitle, label: fieldLabel, hint: hint);
                    final text = v?.trim() ?? '';
                    if (text.isEmpty) return;
                    if (items.any((x) => x.toLowerCase() == text.toLowerCase())) {
                      return;
                    }
                    onChanged([...items, text]);
                  },
            icon: const Icon(Icons.add),
            label: Text(addLabel),
          ),
        ),
      ],
    );
  }

  Widget _accountsCard() {
    final theme = Theme.of(context);
    final keys = _rules.accountRoles.keys.toList()..sort();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Accounts', style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(
              'Business accounts are posted as expenses. Rows from a Personal '
              'account start unticked, so spending already counted from the '
              'business account is not counted twice.',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            if (keys.isEmpty)
              Text(
                'Accounts appear here after you import a statement and say '
                'whether it is a business or personal account.',
                style: theme.textTheme.bodySmall,
              ),
            for (final key in keys)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(accountKeyLabel(key)),
                    const SizedBox(height: 4),
                    SegmentedButton<AccountRole>(
                      segments: const [
                        ButtonSegment<AccountRole>(
                            value: AccountRole.business,
                            label: Text('Business')),
                        ButtonSegment<AccountRole>(
                            value: AccountRole.personal,
                            label: Text('Personal')),
                      ],
                      selected: {_rules.accountRoles[key] ?? AccountRole.business},
                      onSelectionChanged: _busy
                          ? null
                          : (s) => _save(_rules.withAccountRole(key, s.first)),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _payeeRulesCard() {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Saved payees', style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(
              'Payments to these people or companies always go to the category '
              'shown. A rule is saved when you correct a category while '
              'reviewing an import. Remove one here if it is wrong.',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            if (_rules.payeeRules.isEmpty)
              Text('No saved payees yet.', style: theme.textTheme.bodySmall),
            for (final r in _rules.payeeRules)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text(r.payee),
                subtitle: Text(_categoryName(r.categoryId)),
                trailing: IconButton(
                  tooltip: 'Remove',
                  icon: const Icon(Icons.delete_outline),
                  onPressed:
                      _busy ? null : () => _save(_rules.withoutPayeeRule(r.key)),
                ),
              ),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------
  // Export and import of the rules
  // ---------------------------------------------------------------------

  Future<void> _exportRules() async {
    setState(() => _busy = true);
    try {
      final dir = await getTemporaryDirectory();
      final name = rulesExportFileName(DateTime.now());
      final file = File('${dir.path}/$name');
      await file.writeAsString(_rules.toJsonString(), flush: true);
      if (!mounted) return;
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path, name: name)],
          text: 'Printiverse statement import rules ($name)',
        ),
      );
    } catch (e) {
      _snack('Could not export the rules: $e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool?> _askMergeOrReplace() {
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Use this rules file'),
        content: const Text(
          'Merge adds the file to your rules and keeps yours where they do '
          'not clash. Replace swaps your rules for the ones in the file '
          '(your account roles are kept).',
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel')),
          OutlinedButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Merge')),
          FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Replace')),
        ],
      ),
    );
  }

  Future<void> _importRules() async {
    setState(() => _busy = true);
    try {
      final picked = await FilePicker.platform.pickFiles(type: FileType.any);
      final path = picked?.files.single.path;
      if (picked == null || path == null) return;

      final String text;
      try {
        text = await File(path).readAsString();
      } catch (_) {
        _snack('That file could not be read as text.', error: true);
        return;
      }
      if (!mounted) return;

      final replace = await _askMergeOrReplace();
      if (replace == null) return;

      final result = importRules(
        text,
        _rules,
        usableCategoryIds: {
          for (final c in _categories(spendingOnly: false)) c.id,
        },
        replace: replace,
      );
      await _save(result.rules);

      final dropped = result.droppedMappings + result.droppedPayeeRules;
      _snack(dropped == 0
          ? 'Rules imported.'
          : 'Rules imported. $dropped rule(s) were left out because they '
              'use categories this device does not have.');
    } on FormatException catch (e) {
      _snack(e.message, error: true);
    } catch (e) {
      _snack('Could not import the rules: $e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ---------------------------------------------------------------------
  // Screen
  // ---------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ready = FinanceRepository.instance.isReady;
    final cats = ready
        ? _categories(spendingOnly: true)
        : const <ExpenseCategory>[];

    return Scaffold(
      appBar: AppBar(title: const Text('Statement import settings')),
      body: !ready
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text('Finance data is not available on this device.'),
              ),
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
              children: [
                if (_problem != null)
                  Card(
                    color: theme.colorScheme.errorContainer,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        '$_problem The settings below are the defaults. The '
                        'unreadable copy is kept, and saving a change will '
                        'not erase it.',
                      ),
                    ),
                  ),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Spending types',
                            style: theme.textTheme.titleMedium),
                        const SizedBox(height: 4),
                        Text(
                          'Choose which of your categories each kind of '
                          'spending goes to. The importer uses this when a '
                          'bank row or a transfer note mentions it. A type '
                          'left on Not set is suggested as Miscellaneous '
                          'and flagged.',
                          style: theme.textTheme.bodySmall,
                        ),
                        const SizedBox(height: 12),
                        for (final t in CategoryType.values) _typeTile(t, cats),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('My names', style: theme.textTheme.titleMedium),
                        const SizedBox(height: 4),
                        Text(
                          'Your own names and the names on your own accounts, '
                          'as a bank prints them. Word order and capital '
                          'letters do not matter.',
                          style: theme.textTheme.bodySmall,
                        ),
                        _listEditor(
                          items: _rules.myNames,
                          emptyText: 'No names added yet.',
                          addLabel: 'Add a name',
                          dialogTitle: 'Add a name',
                          fieldLabel: 'Name',
                          onChanged: (v) => _save(_rules.copyWith(myNames: v)),
                        ),
                        const Divider(),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text(
                              'Flag transfers to my own accounts to classify'),
                          subtitle: const Text(
                              'A transfer from the business account to one of '
                              'your names is not an expense. It is flagged so '
                              'you can say what it was: a loan repayment, a '
                              'dividend, an advance or drawings. It is saved '
                              'in Director/Shareholder Funds and never counted '
                              'as an expense. Turn off to leave these '
                              'transfers unticked.'),
                          value: _rules.countOwnerTransfers,
                          onChanged: _busy
                              ? null
                              : (v) => _save(
                                  _rules.copyWith(countOwnerTransfers: v)),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                _accountsCard(),
                const SizedBox(height: 12),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Rows to leave out',
                            style: theme.textTheme.titleMedium),
                        const SizedBox(height: 4),
                        Text(
                          'A row whose bank label contains one of these words '
                          'starts unticked (by default savings moves). You '
                          'can still tick any row back in while reviewing.',
                          style: theme.textTheme.bodySmall,
                        ),
                        _listEditor(
                          items: _rules.skipPatterns,
                          emptyText: 'Nothing is left out by word.',
                          addLabel: 'Add a word',
                          dialogTitle: 'Add a word to leave out',
                          fieldLabel: 'Word or phrase',
                          onChanged: (v) =>
                              _save(_rules.copyWith(skipPatterns: v)),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                _payeeRulesCard(),
                const SizedBox(height: 12),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text('Move these settings',
                            style: theme.textTheme.titleMedium),
                        const SizedBox(height: 4),
                        Text(
                          'Export the settings above as a file to use on '
                          'another tablet, or bring in a file you exported. '
                          'Categories are matched by id, so a rule that '
                          'points to a category the other device does not '
                          'have is left out.',
                          style: theme.textTheme.bodySmall,
                        ),
                        const SizedBox(height: 12),
                        OutlinedButton.icon(
                          onPressed: _busy ? null : _exportRules,
                          icon: const Icon(Icons.ios_share),
                          label: const Text('Export settings'),
                        ),
                        const SizedBox(height: 8),
                        OutlinedButton.icon(
                          onPressed: _busy ? null : _importRules,
                          icon: const Icon(Icons.file_open_outlined),
                          label: const Text('Import settings from a file'),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}
