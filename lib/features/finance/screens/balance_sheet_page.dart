import 'package:flutter/material.dart';
import 'package:hive/hive.dart';

import '../../../models/receipt.dart';
import '../accounts_repository.dart';
import '../balance_math.dart';
import '../balance_repository.dart';
import '../balance_sheet.dart';
import '../business_profile_repository.dart';
import '../finance_boxes.dart';
import '../funds_repository.dart';
import '../job_delivery.dart';
import '../legacy_link_repository.dart';
import '../models/business_profile.dart';
import '../models/fund_account.dart';
import '../models/fund_entry.dart';
import '../models/stock_count.dart';
import '../obligations.dart';
import '../opening_balances.dart';
import '../petty_cash_repository.dart';
import '../reconciliation.dart';
import '../report_adapter.dart';
import '../report_engine.dart';
import '../report_period.dart';
import '../tax_payables.dart';
import '../writeoff_totals.dart';

/// The position today, built from the opening date onwards.
class BalanceSheetPage extends StatelessWidget {
  const BalanceSheetPage({super.key});

  @override
  Widget build(BuildContext context) {
    final opening = OpeningBalancesRepository.instance.confirmed;
    return Scaffold(
      appBar: AppBar(title: const Text('Balance sheet (today)')),
      body: opening == null
          ? const Center(child: Text('Confirm your opening balances first.'))
          : _sheet(context, opening),
    );
  }

  Widget _sheet(BuildContext context, OpeningBalances opening) {
    final today = DateUtils.dateOnly(DateTime.now());
    final start = opening.date;
    final data = ReportEngine.generate(
        ReportAdapter.fromHive(), ReportPeriod.custom(start, today),
        generatedAt: DateTime.now());
    final warnings = <String>[];
    int open(String k) => opening.kobo[k] ?? 0;
    final funds = FundsRepository.instance.all();
    int fund(String kind) => fundTotal(funds, kind, start, today);

    // Jobs not delivered: not yet earned, so held as customer deposits.
    final receipts =
        Hive.box<Receipt>(BalanceRepository.receiptsBoxName).values.toList();
    final owed = BalanceRepository.outstandingByCode(receipts);
    final off = WriteoffTotals.read();
    final linked =
        LegacyLinkRepository.instance.adjustmentsFor(receipts).linkedCodes;
    var deposits = 0, notYetOwed = 0;
    for (final r in receipts) {
      if (r.isBalancePayment ||
          linked.contains(r.receiptCode) ||
          !JobDeliveryRepository.instance.isPending(r.receiptCode)) {
        continue;
      }
      final job = CustomerJob(
          r.receiptCode,
          BalanceMath.toMinor(r.totalPayable),
          owed[r.receiptCode] ?? 0,
          off[r.receiptCode] ?? 0);
      deposits += job.paidMinor;
      notYetOwed += job.outstandingMinor;
    }

    // Banks: the book balance on the latest reconciliation of each account.
    final latest = <String, Map<String, dynamic>>{};
    for (final v in Hive.box<dynamic>(FinanceBoxes.reconciliationBox).values) {
      final m = reconciliationRecord(v as String);
      if (m['voidReason'] != '') continue;
      final old = latest[m['account']];
      if (old == null ||
          (m['date'] as String).compareTo(old['date'] as String) >= 0) {
        latest[m['account'] as String] = m;
      }
    }
    final banks = <String, int>{};
    for (final a in AccountsRepository.instance.all()) {
      if (a.id == FundAccount.cashId || !a.active) continue;
      final m = latest[a.id];
      if (m == null) {
        warnings.add('${a.name} has no reconciliation, so it shows as nil.');
      } else {
        final d = (m['date'] as String).substring(0, 10);
        banks['Bank: ${a.name} (books at $d)'] = m['book'] as int;
      }
    }

    final cash = PettyCashRepository.instance.balanceMinor();
    if (cash == null) warnings.add('The petty cash float could not be read.');
    final counts = Hive.box<StockCount>(FinanceBoxes.stockCountsBox)
        .values
        .where((c) => !c.date.isAfter(DateTime.now()))
        .toList()
      ..sort((a, b) => a.date.compareTo(b.date));
    final bills = ObligationsRepository.instance.all();
    int owing(bool prepaid) => bills
        .where((o) => (o.kind == Obligation.prepayment) == prepaid)
        .fold(0, (t, o) => t + o.balanceAt(today));
    final taxes = [
      for (final v in Hive.box<dynamic>(FinanceBoxes.taxBox).values)
        TaxEntry.decode(v as String)
    ];
    // Charges that profit and loss does not already include.
    final taxCharges = taxes
        .where((t) =>
            !t.remittance &&
            t.voidReason.isEmpty &&
            t.tax != 'Pension' &&
            !t.date.isBefore(start))
        .fold(0, (s, t) => s + t.amount);
    if (fund(FundKind.nonCashAsset) > 0) {
      warnings.add('Check assets contributed in kind: counted as capital.');
    }
    final company = BusinessProfileRepository.instance.profile.type ==
        BusinessType.limited;
    final openingCapital = opening.kobo.entries
        .where((e) => e.key.startsWith('capital'))
        .fold(0, (t, e) => t + e.value);

    final sheet = BalanceSheet({
      'Cash (petty cash)': cash ?? 0,
      ...banks,
      'Stock (latest count)':
          counts.isEmpty ? 0 : BalanceMath.toMinor(counts.last.value),
      'Receivables': data.receivables.totalMinor - notYetOwed,
      'Prepayments': owing(true),
      'Fixed assets': data.fixedAssets.carryingMinor,
      'Due from directors': fund(FundKind.directorAdvance) -
          fund(FundKind.advanceReturned),
    }, {
      'Customer deposits': deposits,
      'Suppliers and accruals': owing(false),
      for (final t in TaxEntry.taxes)
        '$t payable': TaxEntry.payable(taxes, t, today),
      'Loans': data.loans.balanceAtEndMinor,
      'Outside grants': fund(FundKind.outsideGrant),
      'Funds awaiting classification': fund(FundKind.undecided),
    }, {
      company ? 'Share capital' : 'Capital':
          openingCapital + fund(FundKind.shares) + fund(FundKind.capital),
      if (company) 'Share premium': open('share_premium'),
      if (company) 'Deposit for shares': open('share_deposit'),
      'Capital contributions':
          fund(FundKind.ownerGrant) + fund(FundKind.nonCashAsset),
      'Retained earnings at start': open(OpeningBalances.retained),
      'Profit since start': data.pnl.netProfitBeforeTaxMinor,
      'Less undelivered jobs': -(deposits + notYetOwed),
      'Less tax charges': -taxCharges,
      'Less drawings and dividends':
          -(fund(FundKind.drawings) + fund(FundKind.dividend)),
    });

    String money(int k) => '₦${(k / 100).toStringAsFixed(2)}';
    List<Widget> section(String title, Map<String, int> lines) => [
          ListTile(
              title: Text(title,
                  style: const TextStyle(fontWeight: FontWeight.bold)),
              trailing: Text(money(BalanceSheet.total(lines)))),
          for (final e in lines.entries)
            if (e.value != 0)
              ListTile(
                  dense: true,
                  title: Text(e.key),
                  trailing: Text(money(e.value))),
        ];

    return ListView(
      children: [
        if (sheet.difference != 0)
          ListTile(
            tileColor: Theme.of(context).colorScheme.errorContainer,
            title: Text('Does not balance by ${money(sheet.difference)}'),
            subtitle: const Text('Assets less liabilities and equity. '
                'Nothing has been added to hide it.'),
          ),
        for (final w in warnings)
          ListTile(leading: const Icon(Icons.warning), title: Text(w)),
        ...section('Assets', sheet.assets),
        ...section('Liabilities', sheet.liabilities),
        ...section('Equity', sheet.equity),
      ],
    );
  }
}
