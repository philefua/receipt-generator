import 'package:flutter/material.dart' show DateUtils;
import 'package:hive/hive.dart';

import '../../models/receipt.dart';
import 'accounts_repository.dart';
import 'balance_math.dart';
import 'balance_repository.dart';
import 'bank_ledger.dart';
import 'balance_sheet.dart';
import 'business_profile_repository.dart';
import 'finance_boxes.dart';
import 'funds_repository.dart';
import 'job_delivery.dart';
import 'legacy_link_repository.dart';
import 'models/business_profile.dart';
import 'models/fund_account.dart';
import 'models/fund_entry.dart';
import 'models/stock_count.dart';
import 'obligations.dart';
import 'opening_balances.dart';
import 'opening_carry.dart';
import 'petty_cash_repository.dart';
import 'reconciliation.dart';
import 'report_adapter.dart';
import 'report_data.dart';
import 'report_engine.dart';
import 'report_period.dart';
import 'tax_payables.dart';
import 'writeoff_totals.dart';

typedef Position = ({
  BalanceSheet sheet,
  List<String> warnings,
  ReportData data,
  List<FundEntry> funds,
});

/// Reads the registers and works out the position today. Every opening
/// balance is carried forward by [carryForward].
Position buildPosition(OpeningBalances opening) {
    final today = DateUtils.dateOnly(DateTime.now());
    final start = DateUtils.dateOnly(opening.date);
    final dayBefore = DateTime(start.year, start.month, start.day - 1);
    final input = ReportAdapter.fromHive();
    // Profit since the opening date counts the change from the opening stock.
    final data = ReportEngine.generate(withOpeningStock(input, opening),
        ReportPeriod.custom(start, today),
        generatedAt: DateTime.now());
    // The registers as they stood when the opening balances were taken.
    final before = ReportEngine.generate(
        input, ReportPeriod.custom(dayBefore, dayBefore),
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

    final readings = <BankReading>[];
    for (final v in Hive.box<dynamic>(FinanceBoxes.reconciliationBox).values) {
      final m = reconciliationRecord(v as String);
      if (m['voidReason'] != '') continue;
      readings.add(BankReading(m['account'] as String,
          DateTime.parse(m['date'] as String), m['book'] as int));
    }
    final accounts = [
      for (final a in AccountsRepository.instance.all())
        if (a.id != FundAccount.cashId) a
    ];

    final counts = Hive.box<StockCount>(FinanceBoxes.stockCountsBox)
        .values
        .where((c) =>
            !DateUtils.dateOnly(c.date).isBefore(start) &&
            !DateUtils.dateOnly(c.date).isAfter(today))
        .toList()
      ..sort((a, b) => a.date.compareTo(b.date));
    final bills = ObligationsRepository.instance.all();
    int owing(bool prepaid, DateTime at) => bills
        .where((o) => (o.kind == Obligation.prepayment) == prepaid)
        .fold(0, (t, o) => t + o.balanceAt(at));
    final taxes = [
      for (final v in Hive.box<dynamic>(FinanceBoxes.taxBox).values)
        TaxEntry.decode(v as String)
    ];

    final petty = PettyCashRepository.instance;
    final carried = carryForward(CarryInput(
      opening: opening,
      floatNow: petty.balanceMinor(),
      floatBeforeOpening: petty.balanceMinor(asOf: dayBefore),
      cashSalesFrom: petty.autoSalesFrom,
      bankNames: {for (final a in accounts) a.id: a.name},
      activeBanks: {for (final a in accounts) if (a.active) a.id},
      bankMoves: bankMoves(
        input: input,
        resolver: BankResolver({for (final a in accounts) a.id: a.name},
            AccountsRepository.instance.methodBanks()),
        bills: bills,
        taxes: taxes,
        funds: funds,
      ),
      reconciliations: readings,
      latestCount: counts.isEmpty
          ? null
          : (
              date: counts.last.date,
              value: BalanceMath.toMinor(counts.last.value)
            ),
      receivablesAtOpening: before.receivables.totalMinor,
      receivablesNow: data.receivables.totalMinor - notYetOwed,
      fixedAtOpening: data.fixedAssets.rows
          .where((r) => r.purchaseDate.isBefore(start))
          .fold(0, (t, r) => t + r.costMinor - r.accumulatedAtStartMinor),
      fixedNow: data.fixedAssets.carryingMinor,
      payablesAtOpening: owing(false, dayBefore),
      payablesNow: owing(false, today),
      loansAtOpening: data.loans.balanceAtStartMinor,
      loansNow: data.loans.balanceAtEndMinor,
      inKindSinceOpening: fund(FundKind.nonCashAsset),
      noCashAdditionsSinceOpening: data.fixedAssets.additions
          .where((a) => a.isOpeningBalance)
          .fold(0, (t, a) => t + a.costMinor),
      prepaymentsAtOpening: owing(true, dayBefore),
      taxPayableAtOpening: TaxEntry.taxes
          .fold(0, (t, x) => t + TaxEntry.payable(taxes, x, dayBefore)),
    ));
    warnings.addAll(carried.warnings);

    // Charges that profit and loss does not already include.
    final taxCharges = taxes
        .where((t) =>
            !t.remittance &&
            t.voidReason.isEmpty &&
            t.tax != 'Pension' &&
            !t.date.isBefore(start))
        .fold(0, (s, t) => s + t.amount);
    final company = BusinessProfileRepository.instance.profile.type ==
        BusinessType.limited;
    final openingCapital = opening.kobo.entries
        .where((e) => e.key.startsWith('capital'))
        .fold(0, (t, e) => t + e.value);

    final sheet = BalanceSheet({
      ...carried.assets,
      'Prepayments': owing(true, today),
      'Due from directors': fund(FundKind.directorAdvance) -
          fund(FundKind.advanceReturned),
    }, {
      'Customer deposits': deposits,
      ...carried.liabilities,
      for (final t in TaxEntry.taxes)
        '$t payable': TaxEntry.payable(taxes, t, today),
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

  return (sheet: sheet, warnings: warnings, data: data, funds: funds);
}
