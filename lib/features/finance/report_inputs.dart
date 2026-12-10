import 'petty_cash_math.dart';
import 'depreciation.dart';
import 'legacy_balance_resolver.dart';
import 'loan_math.dart';

/// Plain records the report engine reads. Pure Dart: a later adapter builds
/// them from Hive. All money is whole minor units (amount x 100).
///
/// The adapter is also where old data is tidied. A receipt whose deposit and
/// balance owed were both saved as zero should be given a deposit equal to its
/// total, so it is not read as unpaid.

class ReportSettings {
  /// 1 to 12.
  final int financialYearStartMonth;
  final bool vatEnabled;

  /// VAT rate in percent. Receipt totals are taken to include VAT.
  final double vatRatePercent;

  /// Estimated income tax rate in percent. 0 means off.
  final double estimatedTaxRatePercent;

  /// Cash on hand at the start of [openingCashDate].
  final int openingCashMinor;
  final DateTime? openingCashDate;

  /// True for a partnership: the profit and loss then ends with an
  /// appropriation of profit between the partners.
  final bool partnership;

  const ReportSettings({
    this.financialYearStartMonth = 1,
    this.vatEnabled = false,
    this.vatRatePercent = 0,
    this.estimatedTaxRatePercent = 0,
    this.openingCashMinor = 0,
    this.openingCashDate,
    this.partnership = false,
  });
}

/// A partner's share of one year's profit (positive) or loss (negative),
/// as shared in the people register. Voided shares are not passed in.
class ReportPartnerShare {
  final String personId;
  final String name;
  final DateTime date;
  final int amountMinor;

  const ReportPartnerShare({
    required this.personId,
    required this.name,
    required this.date,
    required this.amountMinor,
  });
}

/// A finalised receipt: a sale, or a balance payment made with the app's
/// balance-payment feature.
class ReportReceipt {
  final String code;
  final DateTime issuedAt;

  /// True for receipts made by the balance-payment feature (-B codes).
  final bool isBalancePayment;

  /// For a balance payment: the sale it pays towards.
  final String? linkedCode;
  final String customerName;
  final String itemsSummary;
  final int totalMinor;
  final int discountMinor;
  final int depositMinor;

  /// What was still owed when the receipt was issued.
  final int balanceAtTimeMinor;
  final String paymentMethod;

  const ReportReceipt({
    required this.code,
    required this.issuedAt,
    this.isBalancePayment = false,
    this.linkedCode,
    this.customerName = '',
    this.itemsSummary = '',
    required this.totalMinor,
    this.discountMinor = 0,
    required this.depositMinor,
    this.balanceAtTimeMinor = 0,
    this.paymentMethod = '',
  });
}

class ReportExpense {
  final String id;
  final DateTime date;
  final String categoryId;
  final String categoryName;

  /// direct, operating or non_pnl.
  final String group;
  final int amountMinor;
  final String paidFrom;
  final String? vendor;
  final int? inputVatMinor;
  final int? whtMinor;
  final String description;
  final String enteredBy;
  final bool voided;
  final String? voidReason;

  /// A cost with no payment yet, or a payment that is not a new cost.
  final bool nonCash, cashOnly;

  const ReportExpense({
    this.nonCash = false,
    this.cashOnly = false,
    required this.id,
    required this.date,
    required this.categoryId,
    required this.categoryName,
    required this.group,
    required this.amountMinor,
    this.paidFrom = '',
    this.vendor,
    this.inputVatMinor,
    this.whtMinor,
    this.description = '',
    this.enteredBy = '',
    this.voided = false,
    this.voidReason,
  });
}

/// One petty cash top-up. Voided ones are kept so the engine can skip them
/// the same way it skips voided expenses.
class ReportPettyCashTopUp {
  final DateTime date;
  final int amountMinor;
  final bool voided;

  /// One of [PettyCashSource.all]. A bank withdrawal moves money between two
  /// methods; "other" is money that came in from outside the records.
  final String source;

  const ReportPettyCashTopUp({
    required this.date,
    required this.amountMinor,
    this.voided = false,
    this.source = PettyCashSource.bankWithdrawal,
  });
}

/// One petty cash cash-out (banked, taken by the owner, other). Voided ones are
/// kept so the engine can skip them.
class ReportPettyCashOut {
  final DateTime date;
  final int amountMinor;
  final bool voided;

  /// True when the cash was banked. Banked cash is a move from Cash to a bank
  /// method, so the Cashflow shows it as a transfer between the two (never as
  /// cash in or cash out).
  final bool banked;

  /// The "paid from" option the cash went into. Empty when not recorded.
  final String toMethod;

  /// True when the owner took the cash. Counted as owner drawings.
  final bool ownerTook;

  /// True for a cash-out recorded as "Other", not yet classified.
  final bool other;

  const ReportPettyCashOut({
    required this.date,
    required this.amountMinor,
    this.voided = false,
    this.banked = false,
    this.ownerTook = false,
    this.other = false,
    this.toMethod = '',
  });
}

/// An active (not voided) write-off from "Settle with adjustment".
class ReportWriteoff {
  final String receiptCode;

  /// The day it was recorded.
  final DateTime date;
  final int amountMinor;
  final String reason;

  const ReportWriteoff({
    required this.receiptCode,
    required this.date,
    required this.amountMinor,
    this.reason = '',
  });
}

class ReportStockCount {
  final DateTime date;
  final int valueMinor;
  const ReportStockCount({required this.date, required this.valueMinor});
}

class ReportAsset {
  final String id;
  final String name;
  final String categoryName;

  /// Cost, residual, life, method, retirement and voided state.
  final AssetSpec spec;

  /// Owned before the app was used: no cash outflow.
  final bool isOpeningBalance;
  final String paymentMethod;

  const ReportAsset({
    required this.id,
    required this.name,
    this.categoryName = '',
    required this.spec,
    this.isOpeningBalance = false,
    this.paymentMethod = '',
  });
}

class ReportLoan {
  final String id;
  final String lenderName;
  final String lenderType;
  final LoanSpec spec;

  /// Existed before the app was used: no cash inflow.
  final bool isOpeningBalance;
  final String receivedInto;

  const ReportLoan({
    required this.id,
    required this.lenderName,
    this.lenderType = '',
    required this.spec,
    this.isOpeningBalance = false,
    this.receivedInto = '',
  });
}

class ReportRepayment {
  final RepaymentSpec spec;
  final String paymentMethod;
  final String note;

  const ReportRepayment({
    required this.spec,
    this.paymentMethod = '',
    this.note = '',
  });
}

class ReportInput {
  final ReportSettings settings;
  final List<ReportReceipt> receipts;
  final List<ReportExpense> expenses;
  final List<ReportWriteoff> writeoffs;
  final List<ReportStockCount> stockCounts;
  final List<ReportAsset> assets;
  final List<ReportLoan> loans;
  final List<ReportRepayment> repayments;

  /// Petty cash top-ups. They never touch the P&L or the Cashflow; they only
  /// feed the petty cash balance on the Summary.
  final List<ReportPettyCashTopUp> pettyCash;

  /// Petty cash cash-outs. Same: balance only, never the P&L or the Cashflow.
  final List<ReportPettyCashOut> pettyCashOuts;

  /// The first day whose cash sales count towards the petty cash balance, or
  /// null when petty cash was never started (then no cash sales count).
  final DateTime? pettyCashAutoFrom;

  /// Money that Director/Shareholder Funds entries put into, and took out of,
  /// the Cash account (see fundFloatEntries). Feeds the petty cash balance
  /// only. Loans from an owner are not here: the Loans register moves the
  /// float for those.
  final List<FloatEntry> fundCashIn;
  final List<FloatEntry> fundCashOut;

  /// Profit and loss shared with the partners (a partnership only). Read by
  /// the appropriation of profit on the profit and loss.
  final List<ReportPartnerShare> partnerShares;

  /// The result of matching old typed balance receipts to their sales, from
  /// [LegacyBalanceResolver.resolve].
  final LegacyResolution legacy;

  const ReportInput({
    this.settings = const ReportSettings(),
    this.receipts = const [],
    this.expenses = const [],
    this.writeoffs = const [],
    this.stockCounts = const [],
    this.assets = const [],
    this.loans = const [],
    this.repayments = const [],
    this.pettyCash = const [],
    this.pettyCashOuts = const [],
    this.pettyCashAutoFrom,
    this.fundCashIn = const [],
    this.fundCashOut = const [],
    this.partnerShares = const [],
    this.legacy = const LegacyResolution(entries: [], baseOutstanding: {}),
  });
}
