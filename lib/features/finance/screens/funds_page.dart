import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../../state/app_state_controller.dart';
import '../accounts_repository.dart';
import '../balance_sheet_builder.dart' show profitBetween;
import '../business_profile_repository.dart';
import '../finance_repository.dart';
import '../fund_math.dart';
import '../funds_repository.dart';
import '../dividend_withholding.dart';
import '../models/business_profile.dart';
import '../models/date_text.dart';
import '../models/expense_category.dart';
import '../models/fund_entry.dart';
import '../models/owner_person.dart';
import '../opening_balances.dart';
import '../owners_repository.dart';
import '../profit_sharing.dart';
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
///
/// A limited company also has share money and dividends in two steps (Phase
/// 6b): a deposit for shares that is later allotted, and a dividend that is
/// declared and later paid. These are offered only on this screen; cash taken
/// by the owner and the statement importer keep their own lists.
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

  /// When each allotment's return was filed with the CAC, read on each build.
  Map<String, DateTime> _filings = const {};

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
    setState(() {});
    final saved = _entryById(result.id);
    if (saved != null &&
        saved.kind == FundKind.allotDeposit &&
        result.warning != null) {
      await _allotmentReminder(saved, result.warning!);
      return;
    }
    _snack(result.warning ?? 'Entry saved.');
  }

  FundEntry? _entryById(String? id) {
    if (id == null) return null;
    for (final e in _funds.all()) {
      if (e.id == id) return e;
    }
    return null;
  }

  /// Shown after an allotment is saved: the register and the CAC are not
  /// updated by the app, so the manager is asked to do both.
  Future<void> _allotmentReminder(FundEntry e, String message) async {
    final count = NumberFormat('#,##0').format(e.shareCount);
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Shares allotted'),
        content: Text(
          '$count shares for ${_personName(e.personId)}: share capital '
          '${_money(shareCapitalPartMinor(e))}, share premium '
          '${_money(sharePremiumPartMinor(e))}.\n\n$message',
        ),
        actions: [
          FilledButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('OK')),
        ],
      ),
    );
  }

  // ---- void ------------------------------------------------------------------

  Future<void> _void(FundEntry e) async {
    final wholeYear = FundKind.isProfitShare(e.kind);
    final reasonCtl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(wholeYear
            ? 'Void the profit shared for ${ymd(e.date)}?'
            : 'Void this entry?'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(wholeYear
                  ? 'This voids every partner\'s share for the year ended '
                      '${ymd(e.date)}, so the year can be shared again. The '
                      'entries stay in the list as voided.'
                  : '${FundKind.label(e.kind, _type)}, ${_money(e.amountMinor)}, '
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
    final err = wholeYear
        ? await _funds.voidProfitShare(e.date, reason)
        : await _funds.voidEntry(e.id, reason);
    _snack(err ?? (wholeYear ? 'Profit sharing voided.' : 'Entry voided.'));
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

  /// Partnership only: shares the profit (or loss) for a year between the
  /// partners and lists the years already shared.
  Widget _profitShareCard() {
    if (_type != BusinessType.partnership) return const SizedBox.shrink();
    final shared = _funds.profitSharedDates().toList()
      ..sort((a, b) => b.compareTo(a));
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Share the profit between partners',
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(
              'At the end of a year, the profit (or loss) is shared by each '
              'partner\'s profit share and credited to their current account. '
              'No money moves.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            for (final d in shared)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text('Shared for the year ended ${ymd(d)}'),
                trailing: TextButton(
                  onPressed: () => _voidSharedYear(d),
                  child: const Text('Void'),
                ),
              ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: _shareProfit,
                child: const Text('Share the profit for a year'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _voidSharedYear(DateTime yearEnd) async {
    final reasonCtl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Void the profit shared for ${ymd(yearEnd)}?'),
        content: TextField(
          controller: reasonCtl,
          autofocus: true,
          maxLength: FundsRepository.maxReasonLength,
          decoration: const InputDecoration(labelText: 'Reason (required)'),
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
    if (ok != true || !mounted) return;
    final err = await _funds.voidProfitShare(yearEnd, reason);
    _snack(err ?? 'Profit sharing voided.');
    if (mounted) setState(() {});
  }

  Future<void> _shareProfit() async {
    final opening = OpeningBalancesRepository.instance.confirmed;
    if (opening == null) {
      _snack('Confirm the opening balances first.');
      return;
    }
    final profile = BusinessProfileRepository.instance.profile;
    final today = onlyDate(DateTime.now());
    final openDate = onlyDate(opening.date);
    final done = _funds.profitSharedDates();
    final options = profile.hasYearEnd
        ? [
            for (final d in yearEndsBetween(
                day: profile.yearEndDay,
                month: profile.yearEndMonth,
                from: openDate,
                to: today))
              if (!done.contains(d)) d
          ].reversed.toList()
        : <DateTime>[];
    if (profile.hasYearEnd && options.isEmpty) {
      _snack('Every financial year that has ended is already shared.');
      return;
    }

    DateTime? yearEnd = options.isEmpty ? null : options.first;
    final profitCtl = TextEditingController();
    String? error;

    // The profit since the last year shared (or the opening date).
    DateTime periodStart(DateTime end) {
      DateTime? last;
      for (final d in done) {
        if (d.isBefore(end) && (last == null || d.isAfter(last))) last = d;
      }
      return last == null
          ? openDate
          : DateTime(last.year, last.month, last.day + 1);
    }

    void suggest(DateTime end) {
      final from = periodStart(end);
      final profit = end.isBefore(from) ? 0 : profitBetween(opening, from, end);
      profitCtl.text = (profit / 100).toStringAsFixed(2);
    }

    if (yearEnd != null) suggest(yearEnd);

    final people = OwnersRepository.instance.all();
    List<Widget> preview(DateTime? end) {
      if (end == null) return const [];
      final bp = <String, int>{
        for (final p in people)
          if (p.profitShareBpAt(end) > 0) p.id: p.profitShareBpAt(end),
      };
      final problem = profitShareProblem(bp);
      if (problem != null) {
        return [
          Text(problem,
              style: TextStyle(color: Theme.of(context).colorScheme.error))
        ];
      }
      final v = double.tryParse(profitCtl.text.replaceAll(',', '').trim());
      if (v == null || v == 0) return const [];
      return [
        for (final l in planProfitShares((v * 100).round(), bp))
          Text('${_personName(l.personId)} '
              '(${(l.basisPoints / 100).toStringAsFixed(2)}%): '
              '${_money(l.amountMinor)}'),
      ];
    }

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('Share the profit for a year'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (options.isNotEmpty)
                  DropdownButtonFormField<DateTime>(
                    initialValue: yearEnd,
                    decoration:
                        const InputDecoration(labelText: 'Year ended'),
                    items: [
                      for (final d in options)
                        DropdownMenuItem(value: d, child: Text(ymd(d))),
                    ],
                    onChanged: (d) => setLocal(() {
                      yearEnd = d;
                      error = null;
                      if (d != null) suggest(d);
                    }),
                  )
                else
                  OutlinedButton(
                    onPressed: () async {
                      final d = await showDatePicker(
                        context: ctx,
                        initialDate: today,
                        firstDate: openDate,
                        lastDate: today,
                        helpText: 'Last day of the year to share',
                      );
                      if (d == null) return;
                      setLocal(() {
                        yearEnd = onlyDate(d);
                        error = null;
                        suggest(yearEnd!);
                      });
                    },
                    child: Text(yearEnd == null
                        ? 'Choose the last day of the year'
                        : 'Year ended ${ymd(yearEnd!)}'),
                  ),
                const SizedBox(height: 12),
                TextField(
                  controller: profitCtl,
                  keyboardType: const TextInputType.numberWithOptions(
                      decimal: true, signed: true),
                  decoration: InputDecoration(
                    labelText: 'Profit to share (a loss is negative)',
                    prefixText: _symbol.isEmpty ? null : '$_symbol ',
                    helperText: 'Worked out from the profit and loss. Change '
                        'it if your accountant adjusts the profit.',
                  ),
                  onChanged: (_) => setLocal(() => error = null),
                ),
                const SizedBox(height: 8),
                ...preview(yearEnd),
                if (error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(error!,
                        style: TextStyle(
                            color: Theme.of(context).colorScheme.error)),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('Cancel')),
            FilledButton(
              onPressed: () {
                final v =
                    double.tryParse(profitCtl.text.replaceAll(',', '').trim());
                if (yearEnd == null) {
                  setLocal(() => error = 'Choose the year to share.');
                } else if (v == null || v == 0) {
                  setLocal(() => error = 'Enter the profit or loss to share.');
                } else {
                  Navigator.of(ctx).pop(true);
                }
              },
              child: const Text('Share'),
            ),
          ],
        ),
      ),
    );
    final profitText = profitCtl.text;
    final chosen = yearEnd;
    if (ok != true || chosen == null || !mounted) return;
    final v = double.tryParse(profitText.replaceAll(',', '').trim());
    if (v == null) return;
    final err = await _funds.shareProfit(
        yearEnd: chosen, profitMinor: (v * 100).round());
    _snack(err ?? 'Profit shared between the partners.');
    if (mounted) setState(() {});
  }

  /// Allotments whose return has not been filed with the CAC yet, each with a
  /// way to record the filing date. Hidden when there are none.
  Widget _cacCard() {
    final open = _funds.unfiledAllotments();
    if (open.isEmpty) return const SizedBox.shrink();
    final countFmt = NumberFormat('#,##0');
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Returns of allotment to file with the CAC',
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(
              'After an allotment, the return of allotment is filed with the '
              'CAC. Record the date when you have filed it.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            for (final e in open)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text('${_personName(e.personId)}: '
                    '${countFmt.format(e.shareCount)} shares'),
                subtitle: Text('Allotted ${ymd(e.date)}'),
                trailing: TextButton(
                  onPressed: () => _recordFiling(e),
                  child: const Text('Record filing date'),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _recordFiling(FundEntry allotment) async {
    final today = onlyDate(DateTime.now());
    final picked = await showDatePicker(
      context: context,
      initialDate: today,
      firstDate: allotment.date,
      lastDate: today,
      helpText: 'Date the return of allotment was filed',
    );
    if (picked == null || !mounted) return;
    final err = await _funds.recordCacFiling(allotment.id, picked);
    _snack(err ?? 'Filing date recorded.');
    if (mounted) setState(() {});
  }

  Future<void> _clearFiling(FundEntry allotment) async {
    final err = await _funds.clearCacFiling(allotment.id);
    _snack(err ?? 'Filing date cleared. The return shows as not filed.');
    if (mounted) setState(() {});
  }

  Widget _summaryCard(List<FundEntry> entries) {
    final today = DateTime.now();
    final type = _type;
    int total(String kind) => totalOfKindMinor(entries, kind, asOf: today);
    final grants = total(FundKind.ownerGrant) + total(FundKind.outsideGrant);
    final limited = type == BusinessType.limited;
    // Share deposits and allotments, and dividends in two steps (Phase 6b).
    // Shown only once such an entry exists, so the card is unchanged before.
    var allotCapital = 0, allotPremium = 0;
    for (final e in entries) {
      if (e.kind != FundKind.allotDeposit || e.isVoided) continue;
      if (e.date.isAfter(onlyDate(today))) continue;
      allotCapital += shareCapitalPartMinor(e);
      allotPremium += sharePremiumPartMinor(e);
    }
    final depositsHeld = totalDepositsHeldMinor(entries, asOf: today);
    final declared = total(FundKind.dividendDeclared);
    final rows = <MapEntry<String, int>>[
      MapEntry(
          limited
              ? 'Owed to directors and shareholders (loans)'
              : 'Owed to the owner or partners (loans)',
          totalLoanOwedMinor(entries, asOf: today)),
      if (limited) ...[
        MapEntry('Money received for shares', total(FundKind.shares)),
        if (depositsHeld != 0 || allotCapital != 0 || allotPremium != 0) ...[
          MapEntry('Deposits for shares held (not yet allotted)', depositsHeld),
          MapEntry('Shares allotted: share capital', allotCapital),
          MapEntry('Shares allotted: share premium', allotPremium),
        ],
        if (declared != 0) ...[
          MapEntry('Dividends declared', declared),
          MapEntry('Dividends declared, not yet paid',
              totalDividendPayableMinor(entries, asOf: today)),
        ],
        MapEntry('Dividends paid',
            total(FundKind.dividend) + total(FundKind.dividendPaid)),
        if (totalWithheldMinor(entries, asOf: today) != 0)
          MapEntry('Tax withheld on dividends',
              totalWithheldMinor(entries, asOf: today)),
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
        if (s.depositsMinor != 0 || s.allottedMinor != 0)
          'Deposit for shares held ${_money(s.depositBalanceMinor)}',
        if (s.allottedMinor != 0)
          'Allotted: capital ${_money(s.allottedCapitalMinor)}, '
              'premium ${_money(s.allottedPremiumMinor)}',
        if (s.dividendsMinor != 0) 'Dividends ${_money(s.dividendsMinor)}',
        if (s.dividendsDeclaredMinor != 0 || s.dividendsPaidMinor != 0)
          'Dividends declared ${_money(s.dividendsDeclaredMinor)}, '
              'still owed ${_money(s.dividendPayableMinor)}',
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
      if (e.shareCount > 0 && e.nominalMinor > 0) ...[
        '${NumberFormat('#,##0').format(e.shareCount)} shares at '
            '${_money(e.nominalMinor)}',
        'Capital ${_money(shareCapitalPartMinor(e))}, '
            'premium ${_money(sharePremiumPartMinor(e))}',
      ],
      if (e.withheldMinor > 0)
        'Dividend ${_money(e.grossMinor)}, tax withheld '
            '${_money(e.withheldMinor)}',
      if (e.kind == FundKind.allotDeposit && !e.isVoided)
        _filings.containsKey(e.id)
            ? 'CAC return filed ${ymd(_filings[e.id]!)}'
            : 'CAC return not yet filed',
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
                  if (v == 'clear_filing') _clearFiling(e);
                },
                itemBuilder: (_) => [
                  if (e.kind == FundKind.allotDeposit &&
                      _filings.containsKey(e.id))
                    const PopupMenuItem(
                        value: 'clear_filing',
                        child: Text('Clear CAC filing date')),
                  PopupMenuItem(
                      value: 'void',
                      child: Text(FundKind.isProfitShare(e.kind)
                          ? 'Void the year\'s profit sharing'
                          : 'Void')),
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
    _filings = _funds.cacFilings();
    final newestFirst = entries.reversed.toList();
    final twoStepNote = type == BusinessType.limited
        ? ' A deposit for shares is held until you allot the shares, and a '
            'declared dividend is owed until you record the payment.'
        : '';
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
            'Cash the owner took out of petty cash is classified under "Cash taken by owner".$twoStepNote',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: 12),
          _ownerCashCard(),
          _pastOwnerPaymentsCard(),
          _profitShareCard(),
          _cacCard(),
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
///
/// For a limited company it also offers the two-step share and dividend kinds
/// (Phase 6b): deposit for shares, allot shares for a deposit, dividend
/// declared and dividend paid. Money for shares and an allotment can carry a
/// number of shares and a nominal value, with a live split into share capital
/// and share premium. The repository checks every rule again on save.
class _AddFundDialog extends StatefulWidget {
  final String symbol;
  final String type;
  const _AddFundDialog({required this.symbol, required this.type});

  @override
  State<_AddFundDialog> createState() => _AddFundDialogState();
}

class _AddFundDialogState extends State<_AddFundDialog> {
  static final NumberFormat _moneyFmt = NumberFormat('#,##0.00');

  final _funds = FundsRepository.instance;
  final _owners = OwnersRepository.instance;

  final _amountCtl = TextEditingController();
  final _sourceCtl = TextEditingController();
  final _descCtl = TextEditingController();
  final _noteCtl = TextEditingController();
  final _countCtl = TextEditingController();
  final _nominalCtl = TextEditingController();
  final _withheldCtl = TextEditingController();

  String? _kind;
  DateTime _date = onlyDate(DateTime.now());
  String? _personId;
  String? _accountId;
  String? _loanId;
  String? _categoryId;
  String? _treatment;
  String? _error;
  bool _saving = false;

  /// True once the manager has typed a nominal value, so a change of person or
  /// date no longer replaces it with the register's figure.
  bool _nominalEdited = false;

  /// For a declared dividend: declare one total to every shareholder, split
  /// by the shares each holds on the date, instead of to one person.
  bool _declareAll = false;

  @override
  void dispose() {
    _amountCtl.dispose();
    _sourceCtl.dispose();
    _descCtl.dispose();
    _noteCtl.dispose();
    _countCtl.dispose();
    _nominalCtl.dispose();
    _withheldCtl.dispose();
    super.dispose();
  }

  String _money(int minor) {
    final sign = minor < 0 ? '-' : '';
    return '$sign${widget.symbol}${_moneyFmt.format(minor.abs() / 100)}';
  }

  /// A typed money figure in minor units, or null when it is not a number.
  static int? _minorOf(String text) {
    final v = double.tryParse(text.replaceAll(',', '').trim());
    return v == null ? null : (v * 100).round();
  }

  /// A typed whole number of shares, or null when it is not one.
  static int? _countOf(String text) =>
      int.tryParse(text.replaceAll(',', '').trim());

  List<OwnerPerson> _peopleFor(String? kind) {
    final people = _owners.active();
    if (kind == FundKind.shares ||
        kind == FundKind.dividend ||
        kind == FundKind.depositForShares ||
        kind == FundKind.allotDeposit ||
        kind == FundKind.dividendDeclared ||
        kind == FundKind.dividendPaid) {
      return [for (final p in people) if (p.hasRole(OwnerRole.shareholder)) p];
    }
    if (kind == FundKind.directorAdvance || kind == FundKind.advanceReturned) {
      return [for (final p in people) if (p.hasRole(OwnerRole.director)) p];
    }
    return people;
  }

  /// Fills the nominal value from the person's holding in the people register
  /// on the entry date (or their latest holding), unless the manager has typed
  /// one. Left empty when the register has none.
  void _prefillNominal() {
    final kind = _kind;
    if (_nominalEdited || kind == null || !FundKind.usesShareCount(kind)) {
      return;
    }
    final pid = _personId;
    final p = pid == null ? null : _owners.byId(pid);
    var nominal = 0;
    if (p != null) {
      nominal = p.nominalMinorAt(_date);
      if (nominal <= 0 && p.holdings.isNotEmpty) {
        nominal = p.holdings.last.nominalMinor;
      }
    }
    _nominalCtl.text = nominal > 0 ? (nominal / 100).toStringAsFixed(2) : '';
  }

  Future<void> _pickDate() async {
    final d = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2000),
      lastDate: DateTime.now(),
    );
    if (d != null && mounted) {
      setState(() {
        _date = d;
        _prefillNominal();
      });
    }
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

    // Number of shares and nominal value: required for an allotment, optional
    // for money for shares (used only when a number of shares is typed).
    var shareCount = 0;
    var nominalMinor = 0;
    if (FundKind.usesShareCount(kind)) {
      final countText = _countCtl.text.trim();
      if (kind == FundKind.allotDeposit || countText.isNotEmpty) {
        final c = _countOf(countText);
        if (c == null || c <= 0) {
          setState(() => _error = 'Enter the number of shares as a whole number.');
          return;
        }
        final n = _minorOf(_nominalCtl.text);
        if (n == null || n <= 0) {
          setState(() => _error = 'Enter the nominal value of one share.');
          return;
        }
        shareCount = c;
        nominalMinor = n;
      }
    }

    if (kind == FundKind.dividendDeclared && _declareAll) {
      await _saveDeclareAll(amount);
      return;
    }

    // Tax withheld on a dividend payment (optional).
    var withheld = 0.0;
    if (FundKind.usesWithholding(kind)) {
      final w = _withheldCtl.text.replaceAll(',', '').trim();
      if (w.isNotEmpty) {
        final v = double.tryParse(w);
        if (v == null) {
          setState(() => _error = 'Enter the tax withheld as a number.');
          return;
        }
        withheld = v;
      }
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
      shareCount: shareCount,
      nominalMinor: nominalMinor,
      withheld: withheld,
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

  /// Saves one declared dividend per shareholder, split by shares held on the
  /// date. All are saved or none.
  Future<void> _saveDeclareAll(double amount) async {
    setState(() {
      _error = null;
      _saving = true;
    });
    final r = await _funds.declareToAllShareholders(
      date: _date,
      amount: amount,
      note: _noteCtl.text,
    );
    if (!mounted) return;
    if (!r.ok) {
      setState(() {
        _saving = false;
        _error = r.error;
      });
      return;
    }
    final n = r.ids.length;
    Navigator.of(context).pop(FundSaveResult.saved(
      r.ids.first,
      warning: 'Dividend declared to $n shareholder${n == 1 ? '' : 's'}, '
          'split by shares held on ${ymd(_date)}.',
    ));
  }

  /// For "declare to all shareholders": each shareholder's shares on the date
  /// and their part of the amount typed.
  Widget _declareAllPreview() {
    final amount = _minorOf(_amountCtl.text);
    final small = Theme.of(context).textTheme.bodySmall;
    final shareFmt = NumberFormat('#,##0');
    final day = onlyDate(_date);
    final holders = [
      for (final p in _owners.all())
        if (p.sharesAt(day) > 0) p,
    ];
    if (holders.isEmpty) {
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text(
          'No one holds shares on ${ymd(_date)} in the people register.',
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
      );
    }
    final parts = amount == null || amount <= 0
        ? const <String, int>{}
        : _funds.dividendPartsByShares(_date, amount / 100);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Split by shares held on ${ymd(_date)}:', style: small),
          for (final p in holders)
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${p.name} (${shareFmt.format(p.sharesAt(day))} shares)',
                    style: small,
                  ),
                ),
                Text(
                  parts.containsKey(p.id) ? _money(parts[p.id]!) : '-',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ],
            ),
        ],
      ),
    );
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

  /// For an allotment, what the person has deposited and not yet allotted on
  /// the entry date; for a dividend payment, what is declared and not yet
  /// paid. Shown in red when the amount typed is more. The repository refuses
  /// such an entry on save.
  Widget _balanceLine() {
    final kind = _kind;
    final pid = _personId;
    if (pid == null || pid.isEmpty) return const SizedBox.shrink();
    final String label;
    final int balance;
    if (kind == FundKind.allotDeposit) {
      label = 'Deposit held, not yet allotted, on ${ymd(_date)}';
      balance = depositBalanceMinor(_funds.all(), pid, asOf: _date);
    } else if (kind == FundKind.dividendPaid) {
      label = 'Dividend declared and still owed on ${ymd(_date)}';
      balance = dividendPayableMinor(_funds.all(), pid, asOf: _date);
    } else {
      return const SizedBox.shrink();
    }
    final typed = _minorOf(_amountCtl.text);
    final over = typed != null && typed > balance;
    final errColor = Theme.of(context).colorScheme.error;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Text(
        over
            ? '$label: ${_money(balance)}. The amount is more than this.'
            : '$label: ${_money(balance)}.',
        style: TextStyle(
          color: over ? errColor : null,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  /// Number of shares and nominal value, with a live split of the amount into
  /// share capital and share premium.
  List<Widget> _shareFields(String kind) {
    final mustHave = kind == FundKind.allotDeposit;
    final amount = _minorOf(_amountCtl.text);
    final count = _countOf(_countCtl.text);
    final nominal = _minorOf(_nominalCtl.text);
    Widget? preview;
    if (amount != null &&
        amount > 0 &&
        count != null &&
        count > 0 &&
        nominal != null &&
        nominal > 0) {
      final capital = count * nominal;
      final errColor = Theme.of(context).colorScheme.error;
      preview = capital > amount
          ? Text(
              'Share capital (${_money(capital)}) is more than the amount. '
              'Check the number of shares and the nominal value.',
              style: TextStyle(color: errColor),
            )
          : Text(
              'Share capital ${_money(capital)} · '
              'Share premium ${_money(amount - capital)}',
              style: const TextStyle(fontWeight: FontWeight.w600),
            );
    } else if (!mustHave && _countCtl.text.trim().isEmpty) {
      preview = Text(
        'Leave the number of shares empty to treat the whole amount as share '
        'capital.',
        style: Theme.of(context).textTheme.bodySmall,
      );
    }
    return [
      TextField(
        controller: _countCtl,
        keyboardType: TextInputType.number,
        decoration: InputDecoration(
          labelText:
              mustHave ? 'Number of shares' : 'Number of shares (optional)',
        ),
        onChanged: (_) => setState(() {}),
      ),
      TextField(
        controller: _nominalCtl,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: InputDecoration(
          labelText: 'Nominal value of one share',
          prefixText: widget.symbol.isEmpty ? null : '${widget.symbol} ',
          helperText: 'Filled from the people register when it has one.',
        ),
        onChanged: (_) => setState(() => _nominalEdited = true),
      ),
      if (preview != null)
        Padding(padding: const EdgeInsets.only(top: 8), child: preview),
    ];
  }

  /// Tax withheld on a dividend payment, typed by the manager (no rate is
  /// built in), with what the shareholder is paid in cash.
  List<Widget> _withholdingFields() {
    final gross = _minorOf(_amountCtl.text);
    final withheld = _minorOf(_withheldCtl.text) ?? 0;
    Widget? preview;
    if (gross != null && gross > 0 && withheld > 0) {
      preview = withheld >= gross
          ? Text('The tax withheld must be less than the dividend.',
              style: TextStyle(color: Theme.of(context).colorScheme.error))
          : Text(
              'Cash paid ${_money(gross - withheld)} · '
              'Tax withheld ${_money(withheld)} · '
              'Dividend settled ${_money(gross)}',
              style: const TextStyle(fontWeight: FontWeight.w600),
            );
    }
    return [
      TextField(
        controller: _withheldCtl,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: InputDecoration(
          labelText: 'Tax withheld (optional)',
          prefixText: widget.symbol.isEmpty ? null : '${widget.symbol} ',
          helperText: 'Kept back for the tax office. It is added to WHT in '
              'Tax payables until you remit it.',
        ),
        onChanged: (_) => setState(() {}),
      ),
      if (preview != null)
        Padding(padding: const EdgeInsets.only(top: 8), child: preview),
    ];
  }

  String _amountLabel(String? kind) {
    if (kind == FundKind.nonCashAsset) return 'Value';
    if (kind == FundKind.dividendDeclared && _declareAll) {
      return 'Total dividend declared';
    }
    if (kind == FundKind.allotDeposit) return 'Amount allotted from the deposit';
    if (kind == FundKind.dividendDeclared) return 'Dividend declared';
    if (kind == FundKind.dividendPaid) {
      return 'Dividend paid (before any tax withheld)';
    }
    return 'Amount';
  }

  @override
  Widget build(BuildContext context) {
    final kind = _kind;
    final people = _peopleFor(kind);
    final declareAll = kind == FundKind.dividendDeclared && _declareAll;
    final showPerson =
        kind != null && kind != FundKind.outsideGrant && !declareAll;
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
                for (final k in FundKind.acceptedFor(widget.type))
                  DropdownMenuItem(
                      value: k, child: Text(FundKind.label(k, widget.type))),
              ],
              onChanged: (v) => setState(() {
                _kind = v;
                _personId = null;
                _loanId = null;
                _error = null;
                _countCtl.clear();
                _nominalCtl.clear();
                _nominalEdited = false;
                _declareAll = false;
                _withheldCtl.clear();
              }),
            ),
            if (kind != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(FundKind.help(kind),
                    style: Theme.of(context).textTheme.bodySmall),
              ),
            const SizedBox(height: 8),
            if (kind == FundKind.dividendDeclared)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Declare to all shareholders'),
                subtitle: const Text(
                    'Split by shares held on the date. One entry is saved per '
                    'shareholder.'),
                value: _declareAll,
                onChanged: (v) => setState(() {
                  _declareAll = v;
                  _personId = null;
                  _error = null;
                }),
              ),
            OutlinedButton.icon(
              onPressed: _pickDate,
              icon: const Icon(Icons.event),
              label: Text('Date: ${ymd(_date)}'),
            ),
            TextField(
              controller: _amountCtl,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: _amountLabel(kind),
                prefixText: widget.symbol.isEmpty ? null : '${widget.symbol} ',
              ),
              onChanged: (_) => setState(() {}),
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
                  _prefillNominal();
                }),
              ),
            if (declareAll) _declareAllPreview(),
            if (kind == FundKind.loanRepayment) _loanPicker(),
            if (kind == FundKind.allotDeposit || kind == FundKind.dividendPaid)
              _balanceLine(),
            if (kind != null && FundKind.usesWithholding(kind))
              ..._withholdingFields(),
            if (kind != null && FundKind.usesShareCount(kind))
              ..._shareFields(kind),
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
