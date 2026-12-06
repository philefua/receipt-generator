import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../../state/app_state_controller.dart';
import '../business_profile_repository.dart';
import '../models/business_profile.dart';

import '../models/owner_person.dart';
import '../owners_repository.dart';

/// Manager-only: choose the business type and year end, and keep the register
/// of owners, partners, directors and shareholders. Reached from the Finance
/// card in the Manager Backend, behind the password.
class BusinessTypePage extends StatefulWidget {
  const BusinessTypePage({super.key});

  @override
  State<BusinessTypePage> createState() => _BusinessTypePageState();
}

class _PersonInput {
  final String name;
  final Set<String> roles;
  final bool active;
  final String sharesText;
  final String nominalText;
  final DateTime asAt;

  const _PersonInput({
    required this.name,
    required this.roles,
    required this.active,
    required this.sharesText,
    required this.nominalText,
    required this.asAt,
  });
}

class _BusinessTypePageState extends State<BusinessTypePage> {
  static const List<String> _months = [
    'January', 'February', 'March', 'April', 'May', 'June',
    'July', 'August', 'September', 'October', 'November', 'December',
  ];

  final _profiles = BusinessProfileRepository.instance;
  final _owners = OwnersRepository.instance;

  String _type = BusinessType.unset;
  DateTime? _effective;
  int? _yearEndMonth;
  bool _depositAsLiability = false;
  final _yearEndDay = TextEditingController();
  bool _saving = false;

  static final DateFormat _dateFmt = DateFormat('d MMM yyyy');
  static final NumberFormat _intFmt = NumberFormat('#,##0');
  static final NumberFormat _moneyFmt = NumberFormat('#,##0.00');

  @override
  void initState() {
    super.initState();
    final p = _profiles.profile;
    _type = p.type;
    _effective = p.effectiveDate;
    _yearEndMonth = p.hasYearEnd ? p.yearEndMonth : null;
    _yearEndDay.text = p.hasYearEnd ? '${p.yearEndDay}' : '';
    _depositAsLiability = p.depositForSharesAsLiability;
  }

  @override
  void dispose() {
    _yearEndDay.dispose();
    super.dispose();
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<DateTime?> _pickDate(DateTime initial) {
    return showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
  }

  Future<bool> _confirm(String title, String body) async {
    final r = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Continue')),
        ],
      ),
    );
    return r == true;
  }

  // ---------------------------------------------------------------------
  // Business type
  // ---------------------------------------------------------------------

  Future<void> _saveProfile() async {
    if (!BusinessType.isValid(_type)) {
      _snack('Choose the business type.');
      return;
    }
    final eff = _effective;
    if (eff == null) {
      _snack('Choose the date this takes effect.');
      return;
    }
    final month = _yearEndMonth;
    final day = int.tryParse(_yearEndDay.text.trim());
    if (month == null || day == null) {
      _snack('Enter the year-end date.');
      return;
    }
    final current = _profiles.profile;
    if (current.hasType && current.type != _type) {
      final ok = await _confirm(
        'Change business type?',
        'Old records and past reports keep the old type '
            '(${BusinessType.label(current.type)}). The new type applies from '
            '${_dateFmt.format(eff)}. Continue?',
      );
      if (!ok) return;
    }
    setState(() => _saving = true);
    final err = await _profiles.save(
      type: _type,
      effectiveDate: eff,
      yearEndDay: day,
      yearEndMonth: month,
      depositForSharesAsLiability: _depositAsLiability,
    );
    if (!mounted) return;
    setState(() => _saving = false);
    _snack(err ?? 'Business type saved.');
  }

  Widget _profileCard() {
    final startMonth = (_yearEndMonth == null) ? null : (_yearEndMonth! % 12) + 1;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Business type', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: BusinessType.isValid(_type) ? _type : null,
              decoration: const InputDecoration(
                  labelText: 'Type of business', border: OutlineInputBorder()),
              items: [
                for (final t in BusinessType.choices)
                  DropdownMenuItem(value: t, child: Text(BusinessType.label(t))),
              ],
              onChanged: (v) => setState(() => _type = v ?? BusinessType.unset),
            ),
            const SizedBox(height: 12),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Takes effect on'),
              subtitle: Text(_effective == null
                  ? 'Not set'
                  : _dateFmt.format(_effective!)),
              trailing: const Icon(Icons.calendar_today_outlined),
              onTap: () async {
                final d = await _pickDate(_effective ?? DateTime.now());
                if (d != null) setState(() => _effective = d);
              },
            ),
            const SizedBox(height: 4),
            Text('Year-end date in your CAC annual return accounts',
                style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  flex: 3,
                  child: DropdownButtonFormField<int>(
                    initialValue: _yearEndMonth,
                    decoration: const InputDecoration(
                        labelText: 'Month', border: OutlineInputBorder()),
                    items: [
                      for (var i = 1; i <= 12; i++)
                        DropdownMenuItem(value: i, child: Text(_months[i - 1])),
                    ],
                    onChanged: (v) => setState(() => _yearEndMonth = v),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 2,
                  child: TextField(
                    controller: _yearEndDay,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                        labelText: 'Day', border: OutlineInputBorder()),
                  ),
                ),
              ],
            ),
            if (startMonth != null) ...[
              const SizedBox(height: 8),
              Text(
                'The financial year starts in ${_months[startMonth - 1]}. '
                'Saving updates the start month in Finance Settings.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
            if (_type == BusinessType.limited) ...[
              const SizedBox(height: 8),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Show deposit for shares as a liability'),
                subtitle: const Text(
                    'Off means equity. Your accountant decides which applies.'),
                value: _depositAsLiability,
                onChanged: (v) => setState(() => _depositAsLiability = v),
              ),
            ],
            const SizedBox(height: 12),
            FilledButton(
              onPressed: _saving ? null : _saveProfile,
              child: Text(_saving ? 'Saving...' : 'Save business type'),
            ),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------
  // People
  // ---------------------------------------------------------------------

  String _personSubtitle(OwnerPerson p, String type, DateTime today, int issued) {
    final roles = p.roles.map(OwnerRole.label).join(' and ');
    if (type == BusinessType.limited) {
      final shares = p.sharesAt(today);
      final pct = issued > 0 ? (shares * 100 / issued).toStringAsFixed(2) : '0.00';
      return '$roles · ${_intFmt.format(shares)} shares ($pct%)';
    }
    if (type == BusinessType.partnership) {
      final bp = p.profitShareBpAt(today);
      return '$roles · profit share ${(bp / 100).toStringAsFixed(2)}%';
    }
    return roles;
  }

  Widget _peopleCard() {
    final profile = _profiles.profile;
    final symbol = context.read<AppStateController>().settings.currencySymbol;
    if (!profile.hasType) {
      return const Card(
        child: Padding(
          padding: EdgeInsets.all(16),
          child: Text('Save the business type above to add people.'),
        ),
      );
    }
    final type = profile.type;
    final today = DateTime.now();
    final people = _owners.all();
    final issued = _owners.issuedShares(asOf: today);
    final capital = _owners.shareCapitalMinor(asOf: today);
    final problem = _owners.profitShareProblem(asOf: today);
    final heading = type == BusinessType.sole
        ? 'Owner'
        : type == BusinessType.partnership
            ? 'Partners'
            : 'Directors and shareholders';

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(heading, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            if (type == BusinessType.limited)
              Text(
                'Issued shares: ${_intFmt.format(issued)}   ·   '
                'Share capital: $symbol${_moneyFmt.format(capital / 100)}',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            if (problem != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(problem,
                    style: TextStyle(color: Theme.of(context).colorScheme.error)),
              ),
            if (people.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text('No one has been added yet.'),
              ),
            for (final p in people)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(p.name),
                subtitle: Text(_personSubtitle(p, type, today, issued)),
                trailing: p.active
                    ? const Icon(Icons.edit_outlined)
                    : const Chip(label: Text('Inactive')),
                onTap: () => _personDialog(p),
              ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: () => _personDialog(null),
                  icon: const Icon(Icons.person_add_alt_outlined),
                  label: const Text('Add person'),
                ),
                if (type == BusinessType.limited)
                  OutlinedButton.icon(
                    onPressed: _transferDialog,
                    icon: const Icon(Icons.swap_horiz),
                    label: const Text('Transfer shares'),
                  ),
                if (type == BusinessType.partnership)
                  OutlinedButton.icon(
                    onPressed: _profitSharesDialog,
                    icon: const Icon(Icons.percent),
                    label: const Text('Set profit shares'),
                  ),
              ],
            ),
            if (type == BusinessType.limited)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  'A share transfer only changes who holds the shares. It does not move company cash.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _personDialog(OwnerPerson? existing) async {
    final profile = _profiles.profile;
    final type = profile.type;
    final today = DateTime.now();
    final nameCtl = TextEditingController(text: existing?.name ?? '');
    final sharesCtl = TextEditingController(
        text: existing == null || existing.holdings.isEmpty
            ? ''
            : '${existing.currentShares}');
    final nominalCtl = TextEditingController(
        text: existing == null || existing.holdings.isEmpty
            ? ''
            : _nominalText(existing.holdings.last.nominalMinor));
    final roles = <String>{...?existing?.roles};
    var active = existing?.active ?? true;
    var asAt = profile.effectiveDate ?? today;

    final input = await showDialog<_PersonInput>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text(existing == null ? 'Add person' : 'Edit person'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: nameCtl,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(labelText: 'Name'),
                ),
                if (type == BusinessType.limited) ...[
                  const SizedBox(height: 8),
                  for (final r in OwnerRole.limitedRoles)
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(OwnerRole.label(r)),
                      value: roles.contains(r),
                      onChanged: (v) => setLocal(() {
                        if (v == true) {
                          roles.add(r);
                        } else {
                          roles.remove(r);
                        }
                      }),
                    ),
                  if (roles.contains(OwnerRole.shareholder)) ...[
                    TextField(
                      controller: sharesCtl,
                      keyboardType: TextInputType.number,
                      decoration:
                          const InputDecoration(labelText: 'Shares held'),
                    ),
                    TextField(
                      controller: nominalCtl,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(
                          labelText: 'Nominal value per share'),
                    ),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Holding as at'),
                      subtitle: Text(_dateFmt.format(asAt)),
                      trailing: const Icon(Icons.calendar_today_outlined),
                      onTap: () async {
                        final d = await showDatePicker(
                          context: ctx,
                          initialDate: asAt,
                          firstDate: DateTime(2000),
                          lastDate: DateTime(2100),
                        );
                        if (d != null) setLocal(() => asAt = d);
                      },
                    ),
                  ],
                ],
                if (existing != null)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Active'),
                    value: active,
                    onChanged: (v) => setLocal(() => active = v),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Cancel')),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(_PersonInput(
                name: nameCtl.text,
                roles: {...roles},
                active: active,
                sharesText: sharesCtl.text,
                nominalText: nominalCtl.text,
                asAt: asAt,
              )),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    nameCtl.dispose();
    sharesCtl.dispose();
    nominalCtl.dispose();
    if (input == null || !mounted) return;

    String? err;
    String? id = existing?.id;
    if (existing == null) {
      final r = await _owners.addPerson(
          name: input.name, roles: input.roles.toList());
      err = r.error;
      id = r.id;
    } else {
      err = await _owners.updatePerson(existing.id,
          name: input.name, roles: input.roles.toList());
      if (err == null && input.active != existing.active) {
        err = await _owners.setActive(existing.id, input.active);
      }
    }
    if (err != null) {
      _snack(err);
      setState(() {});
      return;
    }

    if (type == BusinessType.limited &&
        id != null &&
        input.roles.contains(OwnerRole.shareholder) &&
        (input.sharesText.trim().isNotEmpty ||
            input.nominalText.trim().isNotEmpty)) {
      final shares = int.tryParse(input.sharesText.replaceAll(',', '').trim());
      final nominal = double.tryParse(input.nominalText.replaceAll(',', '').trim());
      if (shares == null || nominal == null) {
        _snack('Person saved, but the shares or nominal value could not be read.');
      } else {
        final minor = (nominal * 100).round();
        final unchanged = existing != null &&
            existing.holdings.isNotEmpty &&
            existing.currentShares == shares &&
            existing.holdings.last.nominalMinor == minor;
        if (!unchanged) {
          final herr = await _owners.setHolding(id,
              shares: shares, nominalMinor: minor, date: input.asAt);
          if (herr != null) _snack('Person saved, but the holding was not: $herr');
        }
      }
    }
    if (mounted) setState(() {});
  }

  static String _nominalText(int minor) {
    final v = minor / 100;
    return v == v.roundToDouble() ? '${v.round()}' : v.toStringAsFixed(2);
  }

  Future<void> _transferDialog() async {
    final today = DateTime.now();
    final holders = [
      for (final p in _owners.all())
        if (p.active && p.hasRole(OwnerRole.shareholder)) p,
    ];
    if (holders.length < 2) {
      _snack('Add at least two shareholders first.');
      return;
    }
    String? fromId;
    String? toId;
    var date = today;
    final sharesCtl = TextEditingController();

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('Transfer shares'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: fromId,
                  decoration: const InputDecoration(labelText: 'From'),
                  items: [
                    for (final p in holders)
                      DropdownMenuItem(
                          value: p.id,
                          child: Text(
                              '${p.name} (${_intFmt.format(p.sharesAt(today))})')),
                  ],
                  onChanged: (v) => setLocal(() => fromId = v),
                ),
                DropdownButtonFormField<String>(
                  initialValue: toId,
                  decoration: const InputDecoration(labelText: 'To'),
                  items: [
                    for (final p in holders)
                      DropdownMenuItem(value: p.id, child: Text(p.name)),
                  ],
                  onChanged: (v) => setLocal(() => toId = v),
                ),
                TextField(
                  controller: sharesCtl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Number of shares'),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Effective date'),
                  subtitle: Text(_dateFmt.format(date)),
                  trailing: const Icon(Icons.calendar_today_outlined),
                  onTap: () async {
                    final d = await showDatePicker(
                      context: ctx,
                      initialDate: date,
                      firstDate: DateTime(2000),
                      lastDate: DateTime(2100),
                    );
                    if (d != null) setLocal(() => date = d);
                  },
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
                child: const Text('Transfer')),
          ],
        ),
      ),
    );
    final text = sharesCtl.text;
    sharesCtl.dispose();
    if (ok != true || !mounted) return;
    final shares = int.tryParse(text.replaceAll(',', '').trim());
    if (fromId == null || toId == null || shares == null) {
      _snack('Choose both people and enter the number of shares.');
      return;
    }
    final err = await _owners.transferShares(
        fromId: fromId!, toId: toId!, shares: shares, date: date);
    _snack(err ?? 'Shares transferred.');
    if (mounted) setState(() {});
  }

  Future<void> _profitSharesDialog() async {
    final today = DateTime.now();
    final partners = [
      for (final p in _owners.active())
        if (p.hasRole(OwnerRole.partner)) p,
    ];
    if (partners.length < 2) {
      _snack('Add at least two partners first.');
      return;
    }
    final ctls = <String, TextEditingController>{
      for (final p in partners)
        p.id: TextEditingController(
            text: p.profitShares.isEmpty
                ? ''
                : (p.profitShareBpAt(today) / 100).toStringAsFixed(2)),
    };
    var date = _profiles.profile.effectiveDate ?? today;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('Profit shares (must total 100%)'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final p in partners)
                  TextField(
                    controller: ctls[p.id],
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(labelText: '${p.name} (%)'),
                  ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Effective date'),
                  subtitle: Text(_dateFmt.format(date)),
                  trailing: const Icon(Icons.calendar_today_outlined),
                  onTap: () async {
                    final d = await showDatePicker(
                      context: ctx,
                      initialDate: date,
                      firstDate: DateTime(2000),
                      lastDate: DateTime(2100),
                    );
                    if (d != null) setLocal(() => date = d);
                  },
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
      ),
    );
    final values = {for (final e in ctls.entries) e.key: e.value.text};
    for (final c in ctls.values) {
      c.dispose();
    }
    if (ok != true || !mounted) return;
    final bps = <String, int>{};
    for (final e in values.entries) {
      final v = double.tryParse(e.value.replaceAll(',', '').trim());
      if (v == null) {
        _snack('Enter a percentage for every partner.');
        return;
      }
      bps[e.key] = (v * 100).round();
    }
    final err = await _owners.setProfitShares(bps, date: date);
    _snack(err ?? 'Profit shares saved.');
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Business type and people')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _profileCard(),
          const SizedBox(height: 12),
          _peopleCard(),
        ],
      ),
    );
  }
}
