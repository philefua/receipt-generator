import 'package:flutter/foundation.dart';
import 'package:hive/hive.dart';

import '../coupons/coupon_boxes.dart';
import 'accounts_repository.dart';
import 'finance_repository.dart';
import 'funds_repository.dart';
import 'models/asset.dart';
import 'models/asset_category.dart';
import 'models/expense.dart';
import 'models/expense_category.dart';
import 'models/finance_settings.dart';
import 'models/loan.dart';
import 'models/loan_transaction.dart';
import 'models/receipt_link.dart';
import 'models/stock_count.dart';
import 'owners_repository.dart';
import 'petty_cash_repository.dart';

/// The one place that knows every finance box and Hive typeId.
///
/// Backup and restore (phase 11) must use [allBoxNames] so a box can never
/// be forgotten. Opening is fault tolerant: a box that fails to open is
/// logged and skipped, and the app still launches.
///
/// Hive typeIds in use across the whole app:
///   0 BusinessSettings, 1 ProductPreset, 2 ReceiptItem, 3 Receipt,
///   4 LicenseState, 5 Expense (old, daily-expenses branch only).
///   6 FinanceSettings, 7 ExpenseCategory, 8 AssetCategory, 9 ReceiptLink,
///   10 StockCount, 11 Asset, 12 Loan, 13 LoanTransaction.
///   14 Expense (reworked in phase 4; the old typeId 5 Expense is retired).
///   15 CouponCode, 16 CouponBatch, 17 CouponSettings (see CouponBoxes).
class FinanceBoxes {
  FinanceBoxes._();

  static const String settingsBox = 'finance_settings_box';
  static const String expenseCategoriesBox = 'expense_categories_box';
  static const String assetCategoriesBox = 'asset_categories_box';
  static const String receiptLinksBox = 'receipt_links_box';
  static const String stockCountsBox = 'stock_counts_box';
  static const String assetsBox = 'assets_box';
  static const String loansBox = 'loans_box';
  static const String loanTransactionsBox = 'loan_transactions_box';
  /// New expenses. The old `expenses_box` (typeId 5) is a different box and is never read here.
  static const String expensesBox = 'finance_expenses_box';

  /// Statement import rules (payee rules, category mapping, account roles, owner
  /// names). One JSON text document, so it needs no Hive adapter or typeId.
  static const String importRulesBox = 'import_rules_box';

  /// Which statement rows were already posted as expenses (fingerprint to
  /// expense id), so a statement is never posted twice. Plain values, no
  /// adapter or typeId.
  static const String importLedgerBox = 'import_ledger_box';

  /// Petty cash top-ups, one JSON text per record (no adapter, no typeId).
  /// The float itself is never stored; it is worked out from these and the
  /// expenses paid from Cash.
  static const String pettyCashBox = 'petty_cash_box';

  /// Business type setting (one JSON text record). No adapter, no typeId.
  static const String businessProfileBox = 'business_profile_box';

  /// People register: owner, partners, directors and shareholders, one JSON
  /// text per person. No adapter, no typeId.
  static const String ownersBox = 'owners_box';

  /// Named bank accounts (Cash is built in and never stored), one JSON text per
  /// account. No adapter, no typeId.
  static const String accountsBox = 'accounts_box';

  /// Director/Shareholder Funds entries (loans, shares, grants, repayments,
  /// dividends, advances, non-cash assets), one JSON text per entry. No adapter,
  /// no typeId.
  static const String fundsBox = 'owner_funds_box';

  /// Opening balances (draft, confirmed and voided), JSON text. No typeId.
  static const String openingBalancesBox = 'opening_balances_box';

  /// Jobs not yet delivered, by receipt code, JSON text. No typeId.
  static const String jobDeliveryBox = 'job_delivery_box';

  /// Supplier credit, accruals and prepayments, JSON text. No typeId.
  static const String obligationsBox = 'obligations_box';

  /// Tax and pension charges and remittances, JSON text. No typeId.
  static const String taxBox = 'tax_payables_box';

  /// Bank reconciliations and cash counts, JSON text. No typeId.
  static const String reconciliationBox = 'reconciliation_box';

  /// Statement rows that settle a bill or tax, JSON text. No typeId.
  static const String settlementLinksBox = 'statement_settlements_box';

  /// Every finance box, for backup and restore. Add new boxes here.
  static const List<String> allBoxNames = [
    settingsBox,
    expenseCategoriesBox,
    assetCategoriesBox,
    receiptLinksBox,
    stockCountsBox,
    assetsBox,
    loansBox,
    loanTransactionsBox,
    expensesBox,
    importRulesBox,
    importLedgerBox,
    pettyCashBox,
    businessProfileBox,
    ownersBox,
    accountsBox,
    fundsBox,
    openingBalancesBox,
    jobDeliveryBox,
    obligationsBox,
    taxBox,
    reconciliationBox,
    settlementLinksBox,
    ...CouponBoxes.allBoxNames,
  ];

  /// Names of boxes that failed to open on this launch, with the reason.
  static final Map<String, String> failures = <String, String>{};

  static void registerAdapters() {
    _register<FinanceSettings>(6, FinanceSettingsAdapter());
    _register<ExpenseCategory>(7, ExpenseCategoryAdapter());
    _register<AssetCategory>(8, AssetCategoryAdapter());
    _register<ReceiptLink>(9, ReceiptLinkAdapter());
    _register<StockCount>(10, StockCountAdapter());
    _register<Asset>(11, AssetAdapter());
    _register<Loan>(12, LoanAdapter());
    _register<LoanTransaction>(13, LoanTransactionAdapter());
    _register<Expense>(14, ExpenseAdapter());
    CouponBoxes.registerAdapters();
    failures.addAll(CouponBoxes.failures);
  }

  static void _register<T>(int typeId, TypeAdapter<T> adapter) {
    try {
      if (!Hive.isAdapterRegistered(typeId)) {
        Hive.registerAdapter<T>(adapter);
      }
    } catch (e) {
      failures['adapter_$typeId'] = e.toString();
      debugPrint('Finance adapter $typeId failed to register: $e');
    }
  }

  /// Opens every finance box, then seeds defaults. Never throws.
  static Future<void> openAll() async {
    failures.clear();
    await _open<FinanceSettings>(settingsBox);
    await _open<ExpenseCategory>(expenseCategoriesBox);
    await _open<AssetCategory>(assetCategoriesBox);
    await _open<ReceiptLink>(receiptLinksBox);
    await _open<StockCount>(stockCountsBox);
    await _open<Asset>(assetsBox);
    await _open<Loan>(loansBox);
    await _open<LoanTransaction>(loanTransactionsBox);
    await _open<Expense>(expensesBox);
    await _open<dynamic>(importRulesBox);
    await _open<dynamic>(importLedgerBox);
    await _open<dynamic>(pettyCashBox);
    await _open<dynamic>(businessProfileBox);
    await _open<dynamic>(ownersBox);
    await _open<dynamic>(accountsBox);
    await _open<dynamic>(fundsBox);
    await _open<dynamic>(openingBalancesBox);
    await _open<dynamic>(jobDeliveryBox);
    await _open<dynamic>(obligationsBox);
    await _open<dynamic>(taxBox);
    await _open<dynamic>(reconciliationBox);
    await _open<dynamic>(settlementLinksBox);
    await CouponBoxes.openAll(); // never throws
    failures.addAll(CouponBoxes.failures);
    // A person or an account used by a funds entry can only be made inactive.
    OwnersRepository.referenceCheck = FundsRepository.instance.usesPerson;
    AccountsRepository.referenceCheck = FundsRepository.instance.usesAccount;
    await PettyCashRepository.instance.ensureAutoSalesStart();
    try {
      await FinanceRepository.instance.initialize();
    } catch (e) {
      failures['seed'] = e.toString();
      debugPrint('Finance defaults could not be created: $e');
    }
  }

  static Future<void> _open<T>(String name) async {
    try {
      if (!Hive.isBoxOpen(name)) {
        await Hive.openBox<T>(name);
      }
    } catch (e) {
      failures[name] = e.toString();
      debugPrint('Finance box $name failed to open: $e');
    }
  }
}
