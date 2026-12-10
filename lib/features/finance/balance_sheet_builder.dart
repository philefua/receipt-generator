import 'package:flutter/material.dart' show DateUtils;
import 'package:hive/hive.dart';

import '../../models/receipt.dart';
import 'accounts_repository.dart';
import 'balance_math.dart';
import 'balance_repository.dart';
import 'bank_ledger.dart';
import 'balance_sheet.dart';
import 'business_profile_repository.dart';
import 'cama_rules.dart';
import 'dividend_withholding.dart';
import 'finance_boxes.dart';
import 'fund_math.dart';
import 'funds_repository.dart';
import 'job_delivery.dart';
import 'legacy_link_repository.dart';
import 'models/business_profile.dart';
import 'models/fund_account.dart';
import 'models/fund_entry.dart';
import 'models/owner_person.dart';
import 'models/stock_count.dart';
import 'obligations.dart';
import 'opening_balances.dart';
import 'opening_carry.dart';
import 'owners_repository.dart';
import 'petty_cash_math.dart';
import 'petty_cash_repository.dart';
import 'profit_sharing.dart';
import 'reconciliation.dart';
import 'share_dividend_lines.dart';
import 'statements.dart';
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
  Map<String, int> flow,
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

    // Cash the owner took out of petty cash that no owner-funds entry has
    // classified yet: it has left Cash, but nothing else shows it.
    final classified = {
      for (final e in funds)
        if (!e.isVoided && e.cashOutId.isNotEmpty) e.cashOutId
    };
    final notClassified = PettyCashRepository.instance
        .allCashOuts()
        .where((o) =>
            !o.isVoided &&
            o.reason == CashOutReason.ownerTook &&
            !classified.contains(o.id) &&
            !DateUtils.dateOnly(o.date).isBefore(start) &&
            !DateUtils.dateOnly(o.date).isAfter(today))
        .fold(0, (t, o) => t + o.amountMinor);
    if (notClassified != 0) {
      warnings.add('${carryMoney(notClassified)} of cash taken by the owner is '
          'not yet classified. Classify it in Owner funds as drawings, a '
          'dividend or an advance.');
    }
    // Petty cash added or taken out as "Other": not explained anywhere else.
    final other = data.cashflow.netUnclassifiedMinor;
    if (other != 0) {
      warnings.add('${carryMoney(other)} of petty cash marked "Other" is not '
          'yet explained. Record where it came from or went.');
    }
    // Expenses booked as drawings are not in profit, so they come off equity
    // here. Other "Not in P&L" expenses reduce cash and nothing else.
    final drawingsBooked = input.expenses
        .where((x) =>
            !x.voided &&
            x.categoryId == ReportEngine.drawingsCategoryId &&
            !DateUtils.dateOnly(x.date).isBefore(start) &&
            !DateUtils.dateOnly(x.date).isAfter(today))
        .fold(0, (t, x) => t + x.amountMinor);
    // Tax paid through Tax payables is already off the liability, so only
    // expenses typed in as "Not in P&L" are warned about.
    final notInPnl = input.expenses
        .where((x) =>
            !x.voided &&
            !x.nonCash &&
            !x.cashOnly &&
            x.group != 'direct' &&
            x.group != 'operating' &&
            x.categoryId != ReportEngine.drawingsCategoryId &&
            !DateUtils.dateOnly(x.date).isBefore(start) &&
            !DateUtils.dateOnly(x.date).isAfter(today))
        .fold(0, (t, x) => t + x.amountMinor);
    if (notInPnl != 0) {
      warnings.add('${carryMoney(notInPnl)} of '
          '"Not in P&L" expenses since the opening date reduce cash and '
          'nothing else. Record tax paid in Tax payables instead.');
    }

    // VAT worked out from sales, less input VAT on costs, since the opening
    // date. Profit already leaves it out, so it is owed here. VAT typed into
    // Tax payables as a charge would be counted a second time.
    final vatFromSales = data.filing.vatEnabled
        ? data.pnl.vatOnSalesMinor - data.pnl.inputVatRecoverableMinor
        : 0;
    if (data.filing.vatEnabled &&
        taxes.any((t) =>
            t.tax == 'VAT' &&
            !t.remittance &&
            t.voidReason.isEmpty &&
            !t.date.isBefore(start))) {
      warnings.add('VAT is switched on, so VAT owed is worked out from sales. '
          'VAT charges typed into Tax payables are added on top of it. Void '
          'them if they cover the same sales. Keep VAT payments (remittances).');
    }

    // Charges that profit and loss does not already include.
    final taxCharges = taxes
        .where((t) =>
            !t.remittance &&
            t.voidReason.isEmpty &&
            t.tax != 'Pension' &&
            // Tax withheld on a dividend: the payment already took the whole
            // dividend off the payable, so it is not a second cost.
            !isDividendWithholding(t) &&
            !t.date.isBefore(start))
        .fold(0, (s, t) => s + t.amount);
    final company = BusinessProfileRepository.instance.profile.type ==
        BusinessType.limited;
    final openingCapital = opening.kobo.entries
        .where((e) => e.key.startsWith('capital'))
        .fold(0, (t, e) => t + e.value);

    // Expenses people paid personally: in profit already, with no business
    // cash. What the business owes back is a liability; the rest is capital.
    final inWindow = [
      for (final e in funds)
        if (!e.date.isBefore(start) && !e.date.isAfter(today)) e
    ];
    final owedForExpenses = expenseOwedMinor(inWindow);
    final capitalForExpenses =
        expensePaidMinor(inWindow, FundKind.treatmentCapital);
    // Share deposits, allotments and dividends declared then paid.
    final sd = shareDividendLines(funds, start, today);
    final depositAsLiability = company &&
        BusinessProfileRepository.instance.profile.depositForSharesAsLiability;
    final depositForShares = open('share_deposit') + sd.depositsHeldMinor;

    // Profit shared with the partners moves from "not yet shared" into each
    // partner's current account, so equity as a whole is unchanged.
    final partnerShares = <String, int>{};
    if (BusinessProfileRepository.instance.profile.type ==
        BusinessType.partnership) {
      var netShared = 0;
      for (final person in OwnersRepository.instance.all()) {
        final mine = partnerProfitShareMinor(funds, person.id, start, today);
        if (mine == 0) continue;
        var key = '$partnerCurrentPrefix${person.name}';
        while (partnerShares.containsKey(key)) {
          key = '$key ';
        }
        partnerShares[key] = mine;
        netShared += mine;
      }
      if (netShared != 0) {
        partnerShares['Less profit shared with partners'] = -netShared;
      }
    }

    final sheet = BalanceSheet({
      ...carried.assets,
      'Cash taken by owner, not yet classified': notClassified,
      'Prepayments': owing(true, today),
      'Due from directors': fund(FundKind.directorAdvance) -
          fund(FundKind.advanceReturned),
    }, {
      'Customer deposits': deposits,
      ...carried.liabilities,
      for (final t in TaxEntry.taxes)
        '$t payable': TaxEntry.payable(taxes, t, today) +
            (t == 'VAT' ? vatFromSales : 0),
      'Owed to owners for expenses paid': owedForExpenses,
      if (company) 'Dividend payable': sd.dividendPayableMinor,
      if (depositAsLiability) 'Deposit for shares': depositForShares,
      'Outside grants': fund(FundKind.outsideGrant),
      'Funds awaiting classification': fund(FundKind.undecided),
      'Petty cash "Other", not yet explained': other,
    }, {
      company ? 'Share capital' : 'Capital':
          openingCapital + sd.capitalAddedMinor + fund(FundKind.capital),
      if (company) 'Share premium': open('share_premium') + sd.premiumAddedMinor,
      if (company && !depositAsLiability) 'Deposit for shares': depositForShares,
      'Capital contributions':
          fund(FundKind.ownerGrant) +
              fund(FundKind.nonCashAsset) +
              capitalForExpenses,
      'Retained earnings at start': open(OpeningBalances.retained),
      'Profit since start': data.pnl.netProfitBeforeTaxMinor,
      'Less undelivered jobs': -(deposits + notYetOwed),
      'Less tax charges': -taxCharges,
      'Less drawings and dividends':
          -(fund(FundKind.drawings) +
              fund(FundKind.dividend) +
              sd.dividendsDeclaredMinor +
              drawingsBooked),
      ...partnerShares,
    });

    // Dividends and drawings above what retained earnings can bear.
    final retainedAfter = [
      'Retained earnings at start',
      'Profit since start',
      'Less undelivered jobs',
      'Less tax charges',
      'Less drawings and dividends',
    ].fold<int>(0, (t, k) => t + (sheet.equity[k] ?? 0));
    final overRetained = dividendOverRetainedWarning(
      retainedAfterMinor: retainedAfter,
      dividendsMinor: fund(FundKind.dividend) + sd.dividendsDeclaredMinor,
      money: carryMoney,
    );
    if (overRetained != null) warnings.add(overRetained);

    // The people register is not changed by an allotment, so check it agrees.
    if (company) {
      final owners = OwnersRepository.instance;
      final register = owners.shareCapitalMinor(asOf: today);
      final books = sheet.equity['Share capital'] ?? 0;
      final capitalWarning = shareCapitalRegisterWarning(
          booksMinor: books, registerMinor: register, money: carryMoney);
      // Nothing to compare while no capital is recorded in either place.
      if (capitalWarning != null && (books != 0 || register != 0)) {
        warnings.add(capitalWarning);
      }
      final people = {for (final p in owners.all()) p.id: p};
      warnings.addAll(shareholderRegisterWarnings(
        funds,
        isShareholder: (id) {
          final p = people[id];
          return p != null &&
              (p.hasRole(OwnerRole.shareholder) || p.sharesAt(today) > 0);
        },
        nameOf: (id) => people[id]?.name ?? 'an unknown person',
      ));
    }

    // Advances to directors: what each one still owes. CAMA 2020 restricts
    // loans to directors, so the balance sheet warns while any is outstanding.
    if (company) {
      final advances = <DirectorAdvance>[];
      for (final person in OwnersRepository.instance.all()) {
        final own = funds.where((e) => e.personId == person.id);
        final due = fundTotal(own, FundKind.directorAdvance, start, today) -
            fundTotal(own, FundKind.advanceReturned, start, today);
        if (due > 0) advances.add((name: person.name, minor: due));
      }
      final cama = camaDirectorAdvanceWarning(advances, carryMoney);
      if (cama != null) warnings.add(cama);
    }

    // Cash flow. Entries classifying a cash-out are left out: the report
    // already counts the cash-out as drawings.
    final unlinked = [for (final e in funds) if (e.cashOutId.isEmpty) e];
    final linkedAdvances = fundTotal(
        [for (final e in funds) if (e.cashOutId.isNotEmpty) e],
        FundKind.directorAdvance,
        start,
        today);
    bool isCashOrBank(String k) => k == 'Cash' || k.startsWith('Bank');
    final c = data.cashflow;
    final flow = cashFlow(
      operating: c.netOperatingMinor,
      investing: c.netInvestingMinor,
      financing: c.netFinancingMinor,
      fund: (kind) => fundTotal(unlinked, kind, start, today),
      linkedAdvances: linkedAdvances,
      notClassified: c.netUnclassifiedMinor,
      cashAtOpening: opening.kobo.entries
          .where((e) =>
              e.key == OpeningBalances.cash ||
              e.key.startsWith(OpeningBalances.bankPrefix))
          .fold<int>(0, (t, e) => t + e.value),
      cashToday: carried.assets.entries
          .where((e) => isCashOrBank(e.key))
          .fold<int>(0, (t, e) => t + e.value),
    );

  return (
      sheet: sheet, warnings: warnings, data: data, funds: funds, flow: flow);
}

/// Net profit (before tax, as in the profit and loss) from [from] to [to].
/// Used to suggest the amount to share between partners for a year.
int profitBetween(OpeningBalances opening, DateTime from, DateTime to) {
  final input = ReportAdapter.fromHive();
  final data = ReportEngine.generate(
      withOpeningStock(input, opening), ReportPeriod.custom(from, to),
      generatedAt: DateTime.now());
  return data.pnl.netProfitBeforeTaxMinor;
}
