import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../finance/accounts_repository.dart';
import '../finance/expense_repository.dart';
import '../finance/funds_repository.dart';
import '../finance/loan_repository.dart';
import '../finance/owners_repository.dart';
import '../finance/petty_cash_math.dart';
import '../finance/petty_cash_repository.dart';
import '../finance/statement_settlement.dart';
import 'bank_profile.dart';
import 'import_batch.dart';
import 'import_ledger.dart';
import 'import_review.dart';
import 'import_rules_store.dart';
import 'models/parsed_txn.dart';
import 'owner_class.dart';
import 'profile_loader.dart';
import 'rules/import_rules.dart';
import 'rules/name_matcher.dart';
import 'split_parts.dart';
import 'statement_classifier.dart';
import 'statement_loader.dart';
import 'statement_parser.dart';
import 'statement_validator.dart';

/// What [ImportReviewController.post] did.
class PostResult {
  /// A message for the user, or null when the rows were posted.
  final String? error;
  final int count;
  final double total;

  /// False when the posted rows could not be remembered on this device, so
  /// importing the same statement again would not spot them as duplicates.
  final bool historySaved;

  /// How many expenses and how many loan repayments were saved. One
  /// statement row can make several (a split), so these can differ from
  /// [count].
  final int expenseCount;
  final int repaymentCount;

  /// How many petty cash top-ups were saved (rows marked as a cash
  /// withdrawal).
  final int topUpCount;

  /// How many bank credits were posted as cash deposits (banked cash-outs),
  /// and their total. They are money in on the statement but not income.
  final int cashDepositCount;
  final double cashDepositTotal;

  /// Credits saved as money from an owner (part of [fundEntryCount]).
  final int ownerReceiptCount;
  final double ownerReceiptTotal;

  /// How many transfers to an owner were saved as Director/Shareholder Funds
  /// entries, and their total. They are not expenses.
  final int fundEntryCount;
  final double fundEntryTotal;

  const PostResult.failed(String message)
      : error = message,
        count = 0,
        total = 0,
        historySaved = true,
        expenseCount = 0,
        repaymentCount = 0,
        topUpCount = 0,
        cashDepositCount = 0,
        cashDepositTotal = 0,
        ownerReceiptCount = 0,
        ownerReceiptTotal = 0,
        fundEntryCount = 0,
        fundEntryTotal = 0;

  const PostResult.posted({
    required this.count,
    required this.total,
    required this.historySaved,
    this.expenseCount = 0,
    this.repaymentCount = 0,
    this.topUpCount = 0,
    this.cashDepositCount = 0,
    this.cashDepositTotal = 0,
    this.ownerReceiptCount = 0,
    this.ownerReceiptTotal = 0,
    this.fundEntryCount = 0,
    this.fundEntryTotal = 0,
  }) : error = null;

  bool get ok => error == null;
}

/// What [ImportReviewController.undoBatch] did.
class UndoResult {
  /// A message for the user, or null when the import was undone.
  final String? error;

  /// How many expenses were voided now (ones already voided are not counted).
  final int count;

  /// How many loan repayments were voided now.
  final int repaymentCount;

  /// How many petty cash top-ups were voided now.
  final int topUpCount;

  /// How many banked cash-outs (cash deposits) were voided now.
  final int cashOutCount;

  /// How many Director/Shareholder Funds entries were voided now.
  final int fundEntryCount;

  const UndoResult.failed(String message)
      : error = message,
        count = 0,
        repaymentCount = 0,
        topUpCount = 0,
        cashOutCount = 0,
        fundEntryCount = 0;

  const UndoResult.undone(this.count,
      {this.repaymentCount = 0,
      this.topUpCount = 0,
      this.cashOutCount = 0,
      this.fundEntryCount = 0})
      : error = null;

  bool get ok => error == null;
}

Future<ExpenseBatchResult> _saveToExpenses(
        List<ExpenseDraft> drafts, String paidFrom) =>
    ExpenseRepository.instance.addExpensesBatch(drafts, paidFrom: paidFrom);

/// Voids each expense that is still live. Returns how many it voided now.
Future<int> _voidInExpenses(List<String> ids, String reason) async {
  final repo = ExpenseRepository.instance;
  final box = repo.box;
  if (box == null) {
    throw StateError('Expenses are not available on this device.');
  }
  var voided = 0;
  for (final id in ids) {
    final e = box.get(id);
    if (e == null || e.isVoided) continue;
    final error = await repo.voidExpense(e, reason);
    if (error != null) throw StateError(error);
    voided++;
  }
  return voided;
}

Future<String?> _defaultCheckRepayments(
        List<RepaymentDraft> drafts, String paidFrom) async =>
    LoanRepository.instance
        .checkRepaymentsBatch(drafts, paymentMethod: paidFrom);

Future<RepaymentBatchResult> _defaultSaveRepayments(
        List<RepaymentDraft> drafts, String paidFrom) =>
    LoanRepository.instance.addRepaymentsBatch(drafts, paymentMethod: paidFrom);

Future<bool> _defaultDiscardExpenses(List<String> ids) =>
    ExpenseRepository.instance.discardBatch(ids);

/// Voids each loan repayment that is still live. Returns how many it voided
/// now.
Future<int> _voidRepaymentRecords(List<String> ids, String reason) async {
  final repo = LoanRepository.instance;
  final box = repo.transactionBox;
  if (box == null) {
    throw StateError('Loans are not available on this device.');
  }
  var voided = 0;
  for (final id in ids) {
    final t = box.get(id);
    if (t == null || t.voidedAt != null) continue;
    final error = await repo.voidRepayment(t, reason);
    if (error != null) throw StateError(error);
    voided++;
  }
  return voided;
}

Future<TopUpBatchResult> _defaultSaveTopUps(List<TopUpDraft> drafts) =>
    PettyCashRepository.instance.addTopUpsBatch(drafts);

Future<bool> _defaultDiscardTopUps(List<String> ids) =>
    PettyCashRepository.instance.discardBatch(ids);

/// Voids each petty cash top-up that is still live. Returns how many it
/// voided now.
Future<int> _voidTopUpRecords(List<String> ids, String reason) async {
  final repo = PettyCashRepository.instance;
  if (!repo.isReady) {
    throw StateError('Petty cash is not available on this device.');
  }
  var voided = 0;
  for (final id in ids) {
    if (!repo.isLive(id)) continue;
    final error = await repo.voidTopUp(id, reason);
    if (error != null) throw StateError(error);
    voided++;
  }
  return voided;
}

Future<CashOutBatchResult> _defaultSaveCashOuts(List<CashOutDraft> drafts) =>
    PettyCashRepository.instance.addCashOutsBatch(drafts);

/// Voids each banked cash-out that is still live. Returns how many it voided
/// now.
Future<int> _voidCashOutRecords(List<String> ids, String reason) async {
  final repo = PettyCashRepository.instance;
  if (!repo.isReady) {
    throw StateError('Petty cash is not available on this device.');
  }
  var voided = 0;
  for (final id in ids) {
    if (!repo.isLive(id)) continue;
    final error = await repo.voidCashOut(id, reason);
    if (error != null) throw StateError(error);
    voided++;
  }
  return voided;
}

/// Checks the owner payments of one import together, before anything is
/// saved.
({int index, String message})? _defaultCheckFundEntries(
        List<FundDraft> drafts) =>
    FundsRepository.instance.checkBatch(drafts);

Future<FundSaveResult> _defaultSaveFundEntry(FundDraft draft) =>
    FundsRepository.instance.add(draft);

Future<bool> _defaultDiscardFundEntries(List<String> ids) =>
    FundsRepository.instance.discardEntries(ids);

Future<bool> _defaultDiscardRepayments(List<String> ids) async {
  final repo = LoanRepository.instance;
  for (final id in ids) {
    await repo.discardRepayment(id);
  }
  return true;
}

/// Voids each Director/Shareholder Funds entry that is still live (which also
/// voids the loan repayment it made in the Loans register). Returns how many
/// it voided now.
Future<int> _voidFundRecords(List<String> ids, String reason) async {
  final repo = FundsRepository.instance;
  if (!repo.isReady) {
    throw StateError('Owner funds are not available on this device.');
  }
  var voided = 0;
  for (final id in ids) {
    final e = repo.byId(id);
    if (e == null || e.isVoided) continue;
    final error = await repo.voidEntry(id, reason);
    if (error != null) throw StateError(error);
    voided++;
  }
  return voided;
}

/// The account an owner payment came out of: the bank account whose name is
/// the "Paid from" choice, or the only bank account there is. Null when that
/// cannot be told. Cash is never returned: a bank statement row did not come
/// out of the till.
String? _defaultResolveFundAccount(String paidFrom) {
  final repo = AccountsRepository.instance;
  final want = paidFrom.trim().toLowerCase();
  final banks = [
    for (final a in repo.active())
      if (!a.isCash) a,
  ];
  for (final a in banks) {
    if (a.name.trim().toLowerCase() == want) return a.id;
  }
  return banks.length == 1 ? banks.single.id : null;
}

/// The note saved with a banked cash-out made from a statement credit.
String cashDepositNoteFor(LeftOutRow l) {
  final text = 'Bank import: cash deposit, ${l.title.trim()}';
  return text.length <= 200 ? text : text.substring(0, 200);
}

/// The note saved with money from an owner taken from a statement credit.
String ownerReceiptNoteFor(LeftOutRow l) {
  final text = 'Bank import: money in, ${l.title.trim()}';
  return text.length <= 200 ? text : text.substring(0, 200);
}

/// The active loans a repayment can be linked to. Loans from an owner are
/// left out: they are repaid in Director/Shareholder Funds, which keeps the
/// owner's balance in step with the Loans list.
List<LoanChoice> _loadActiveLoans() {
  final repo = LoanRepository.instance;
  if (!repo.isReady) return const [];
  return [
    for (final s in repo.snapshots())
      if (s.isActive && !s.loan.isOwnerLoan)
        LoanChoice(
          id: s.loan.id,
          lenderName: s.loan.lenderName,
          lenderType: s.loan.lenderType,
          dateReceived: s.loan.dateReceived,
          principalKobo: (s.loan.principal * 100).round(),
          outstandingKobo: s.outstandingMinor,
        ),
  ];
}

String _expenseCategoryName(String id) =>
    ExpenseRepository.instance.categoryName(id);

/// Holds one statement being reviewed on the Import tab.
///
/// Reviewing writes nothing but the importer's own rules (account role, payee
/// rules, "my names"), through [ImportRulesStore]. Ticks and one-off category
/// changes live in memory. Only [post] saves expenses: it saves the ticked
/// lines as manager expenses in one all-or-none step, then records them in
/// the [ImportLedger] so the same rows are not posted again.
class ImportReviewController extends ChangeNotifier {
  ImportReviewController({
    ImportRulesStore? store,
    Set<String>? Function()? usableCategoryIds,
    Future<List<BankProfile>> Function()? loadProfiles,
    ImportLedger? ledger,
    Future<ExpenseBatchResult> Function(
            List<ExpenseDraft> drafts, String paidFrom)?
        saveExpenses,
    Future<int> Function(List<String> ids, String reason)? voidExpenses,
    Future<String?> Function(List<RepaymentDraft> drafts, String paidFrom)?
        checkRepayments,
    Future<RepaymentBatchResult> Function(
            List<RepaymentDraft> drafts, String paidFrom)?
        saveRepayments,
    Future<int> Function(List<String> ids, String reason)? voidRepayments,
    Future<bool> Function(List<String> expenseIds)? discardExpenses,
    Future<TopUpBatchResult> Function(List<TopUpDraft> drafts)? saveTopUps,
    Future<int> Function(List<String> ids, String reason)? voidTopUps,
    Future<bool> Function(List<String> ids)? discardTopUps,
    Future<CashOutBatchResult> Function(List<CashOutDraft> drafts)?
        saveCashOuts,
    Future<int> Function(List<String> ids, String reason)? voidCashOuts,
    Future<bool> Function(List<String> ids)? discardCashOuts,
    Future<bool> Function(List<String> ids)? discardRepayments,
    ({int index, String message})? Function(List<FundDraft> drafts)?
        checkFundEntries,
    Future<FundSaveResult> Function(FundDraft draft)? saveFundEntry,
    Future<int> Function(List<String> ids, String reason)? voidFundEntries,
    Future<bool> Function(List<String> ids)? discardFundEntries,
    String? Function(String paidFrom)? resolveFundAccount,
    List<LoanChoice> Function()? loadLoans,
    String Function(String categoryId)? categoryName,
  })  : _store = store ?? ImportRulesStore(),
        _usableCategoryIds = usableCategoryIds ?? (() => null),
        _loadProfiles = loadProfiles ?? (() => ProfileLoader.loadBuiltIn()),
        _ledger = ledger ?? ImportLedger(),
        _saveExpenses = saveExpenses ?? _saveToExpenses,
        _voidExpenses = voidExpenses ?? _voidInExpenses,
        _checkRepayments = checkRepayments ?? _defaultCheckRepayments,
        _saveRepayments = saveRepayments ?? _defaultSaveRepayments,
        _voidRepayments = voidRepayments ?? _voidRepaymentRecords,
        _discardExpenses = discardExpenses ?? _defaultDiscardExpenses,
        _saveTopUps = saveTopUps ?? _defaultSaveTopUps,
        _voidTopUps = voidTopUps ?? _voidTopUpRecords,
        _discardTopUps = discardTopUps ?? _defaultDiscardTopUps,
        _saveCashOuts = saveCashOuts ?? _defaultSaveCashOuts,
        _voidCashOuts = voidCashOuts ?? _voidCashOutRecords,
        _discardCashOuts = discardCashOuts ?? _defaultDiscardTopUps,
        _discardRepayments = discardRepayments ?? _defaultDiscardRepayments,
        _checkFundEntries = checkFundEntries ?? _defaultCheckFundEntries,
        _saveFundEntry = saveFundEntry ?? _defaultSaveFundEntry,
        _voidFundEntries = voidFundEntries ?? _voidFundRecords,
        _discardFundEntries = discardFundEntries ?? _defaultDiscardFundEntries,
        _resolveFundAccount = resolveFundAccount ?? _defaultResolveFundAccount,
        _loadLoans = loadLoans ?? _loadActiveLoans,
        _categoryName = categoryName ?? _expenseCategoryName {
    rules = _store.load();
    rulesProblem = _store.loadProblem;
  }

  final ImportRulesStore _store;
  final Set<String>? Function() _usableCategoryIds;
  final Future<List<BankProfile>> Function() _loadProfiles;
  final ImportLedger _ledger;
  final Future<ExpenseBatchResult> Function(
      List<ExpenseDraft> drafts, String paidFrom) _saveExpenses;
  final Future<int> Function(List<String> ids, String reason) _voidExpenses;
  final Future<String?> Function(List<RepaymentDraft> drafts, String paidFrom)
      _checkRepayments;
  final Future<RepaymentBatchResult> Function(
      List<RepaymentDraft> drafts, String paidFrom) _saveRepayments;
  final Future<int> Function(List<String> ids, String reason) _voidRepayments;
  final Future<bool> Function(List<String> expenseIds) _discardExpenses;
  final Future<TopUpBatchResult> Function(List<TopUpDraft> drafts) _saveTopUps;
  final Future<int> Function(List<String> ids, String reason) _voidTopUps;
  final Future<bool> Function(List<String> ids) _discardTopUps;
  final Future<CashOutBatchResult> Function(List<CashOutDraft> drafts)
      _saveCashOuts;
  final Future<int> Function(List<String> ids, String reason) _voidCashOuts;
  final Future<bool> Function(List<String> ids) _discardCashOuts;
  final Future<bool> Function(List<String> ids) _discardRepayments;
  final ({int index, String message})? Function(List<FundDraft> drafts)
      _checkFundEntries;
  final Future<FundSaveResult> Function(FundDraft draft) _saveFundEntry;
  final Future<int> Function(List<String> ids, String reason) _voidFundEntries;
  final Future<bool> Function(List<String> ids) _discardFundEntries;
  final String? Function(String paidFrom) _resolveFundAccount;
  final List<LoanChoice> Function() _loadLoans;
  final String Function(String categoryId) _categoryName;

  ImportRules rules = const ImportRules();

  /// Set when saved rules exist but could not be read.
  String? rulesProblem;

  ParseResult? _parsed;
  ClassificationResult? _classification;
  ValidationReport? _validation;
  String? _fileName;
  String? _accountKey;
  AccountRole _role = AccountRole.business;
  ReviewBuild _review = const ReviewBuild([], []);

  final Map<String, String> _categoryOverrides = {};
  final Map<String, bool> _selectionOverrides = {};

  /// Rows the user split, by row id. Kept for this review only.
  final Map<String, RowSplit> _splits = {};

  /// Rows marked as a cash withdrawal into petty cash, by row id. Kept for
  /// this review only.
  final Set<String> _pettyCashRows = {};

  /// Bank credits marked as a cash deposit, by [ParsedTxn.index]. Kept for
  /// this review only.
  final Set<int> _cashDepositIndexes = {};

  /// How the user classified transfers to an owner, by row id. Kept for this
  /// review only.
  final Map<String, OwnerClass> _ownerClasses = {};

  /// Bank credits marked as money from an owner, by [ParsedTxn.index]. Kept
  /// for this review only.
  final Map<int, OwnerClass> _ownerReceipts = {};

  /// Active loans, read again on every rebuild of the review.
  List<LoanChoice> _loans = const [];

  /// [ParsedTxn.index] of the statement rows an earlier import posted.
  Set<int> _alreadyPosted = const {};

  bool _flaggedOnly = false;
  bool _showLeftOut = false;
  bool _disposed = false;
  bool _posting = false;

  bool get hasStatement => _parsed != null;
  ParseResult? get parsed => _parsed;
  ClassificationResult? get classification => _classification;
  ValidationReport? get validation => _validation;
  String? get fileName => _fileName;
  String? get accountKey => _accountKey;
  AccountRole get role => _role;
  ReviewBuild get review => _review;
  bool get flaggedOnly => _flaggedOnly;
  bool get showLeftOut => _showLeftOut;
  bool get posting => _posting;

  ReviewSummary get summary => summarizeReview(_review);

  /// The active loans a repayment can be linked to (settled and voided loans
  /// are left out).
  List<LoanChoice> get loanChoices => _loans;

  /// Why posting is not possible right now, or null when it is.
  String? get postBlocker {
    if (_parsed == null) return 'Open a statement first.';
    final s = summary;
    if (s.selectedRows == 0 &&
        s.cashDepositRows == 0 &&
        s.ownerReceiptRows == 0) {
      return 'Tick the rows you want to post.';
    }
    if (s.ownerPendingRows > 0) {
      final n = s.ownerPendingRows;
      return 'Classify or untick the $n ticked ${n == 1 ? 'transfer' : 'transfers'} '
          'to an owner. A transfer to an owner is not posted as an expense.';
    }
    if (s.blockingRows > 0) {
      final n = s.blockingRows;
      return 'Untick or fix the $n ticked ${n == 1 ? 'row' : 'rows'} that '
          '${n == 1 ? 'is' : 'are'} already posted, ${n == 1 ? 'has' : 'have'} '
          'no category or ${n == 1 ? 'has a split' : 'have splits'} to fix.';
    }
    return null;
  }

  bool get canPost => !_posting && postBlocker == null;

  /// The "paid from" choice last used for this account, if any.
  String? get rememberedPaidFrom {
    final key = _accountKey;
    return key == null ? null : _ledger.lastPaidFrom(key);
  }

  /// Earlier posted imports, newest first, for the Undo list.
  List<ImportBatch> get batches => _ledger.batches();

  /// The lines the list shows: all of them, or only the flagged ones.
  List<ReviewRow> get visibleRows => _flaggedOnly
      ? [
          for (final r in _review.rows)
            if (r.flagged) r,
        ]
      : _review.rows;

  List<ReviewGroup> groups(String Function(String? categoryId) nameOf) =>
      groupRows(visibleRows, nameOf);

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  // ---------------------------------------------------------------------
  // Opening a statement
  // ---------------------------------------------------------------------

  /// Reads and parses a file. Changes nothing on this controller. Throws
  /// [StatementReadException] with a message for the user.
  Future<ParseResult> readFile(String name, Uint8List bytes) async {
    final profiles = await _loadProfiles();
    return loadStatement(fileName: name, bytes: bytes, profiles: profiles);
  }

  /// Account keys already saved for a bank layout that prints no account
  /// number (the user names those accounts themselves).
  List<String> savedKeysForProfile(String profileId) {
    final prefix = 'profile:$profileId:';
    return [
      for (final k in rules.accountRoles.keys)
        if (k.startsWith(prefix)) k,
    ]..sort();
  }

  /// Starts reviewing [parsed]. Returns false when the account role could not
  /// be saved on this device (the review still opens).
  Future<bool> open({
    required String fileName,
    required ParseResult parsed,
    required String accountKey,
    required AccountRole role,
    required bool saveRole,
  }) async {
    _parsed = parsed;
    _fileName = fileName;
    _accountKey = accountKey;
    _role = role;
    _validation = validateStatement(parsed);
    _alreadyPosted = _ledger.postedIndexes(
      accountKey,
      [
        // Credits too, so a cash deposit posted before is found again.
        for (final t in parsed.transactions)
          if (t.isDebit || t.isCredit) t,
      ],
    );
    _categoryOverrides.clear();
    _selectionOverrides.clear();
    _splits.clear();
    _pettyCashRows.clear();
    _cashDepositIndexes.clear();
    _ownerClasses.clear();
    _ownerReceipts.clear();
    _flaggedOnly = false;
    _showLeftOut = false;

    var saved = true;
    if (saveRole) {
      saved = await _saveRules(rules.withAccountRole(accountKey, role));
    }
    _recompute();
    return saved;
  }

  void close() {
    _parsed = null;
    _classification = null;
    _validation = null;
    _fileName = null;
    _accountKey = null;
    _review = const ReviewBuild([], []);
    _alreadyPosted = const {};
    _categoryOverrides.clear();
    _selectionOverrides.clear();
    _splits.clear();
    _pettyCashRows.clear();
    _cashDepositIndexes.clear();
    _ownerClasses.clear();
    _ownerReceipts.clear();
    _flaggedOnly = false;
    _showLeftOut = false;
    _notify();
  }

  // ---------------------------------------------------------------------
  // Rules
  // ---------------------------------------------------------------------

  /// Keeps the change for this session even when it cannot be saved, and
  /// says so with false.
  Future<bool> _saveRules(ImportRules next) async {
    bool ok;
    try {
      ok = await _store.save(next);
    } catch (_) {
      ok = false;
    }
    rules = next;
    if (ok) rulesProblem = null;
    return ok;
  }

  /// Picks up rule changes made on the settings screen.
  void reloadRules() {
    rules = _store.load();
    rulesProblem = _store.loadProblem;
    if (_parsed == null) {
      _notify();
    } else {
      _recompute();
    }
  }

  void _recompute() {
    final p = _parsed;
    if (p == null) return;
    final c = classifyStatement(
      p,
      options: ClassifyOptions(
        skipPatterns: rules.skipPatterns,
        ownerNames: rules.myNames,
      ),
    );
    _classification = c;
    try {
      _loans = _loadLoans();
    } catch (_) {
      _loans = const [];
    }
    _review = buildReview(
      parsed: p,
      classification: c,
      rules: rules,
      role: _role,
      usableCategoryIds: _usableCategoryIds(),
      categoryOverrides: _categoryOverrides,
      selectionOverrides: _selectionOverrides,
      alreadyPosted: _alreadyPosted,
      splitOverrides: _splits,
      loans: _loans,
      pettyCashRows: _pettyCashRows,
      cashDepositIndexes: _cashDepositIndexes,
      ownerClasses: _ownerClasses,
      ownerReceipts: _ownerReceipts,
    );
    _review = ReviewBuild([
      for (final r in _review.rows)
        StatementSettlements.instance.isPosted(settlementKey(r))
            ? r.asSettled()
            : r,
    ], _review.leftOut);
    _notify();
  }

  /// Identifies a row across reopenings. Identical lines are numbered.
  String settlementKey(ReviewRow row) {
    String base(ReviewRow r) => '$_accountKey|${r.date.toIso8601String()}|'
        '${(r.amount * 100).round()}|${r.bankText ?? r.title}';
    final key = base(row);
    var n = 0;
    for (final r in _review.rows) {
      if (r.id == row.id) break;
      if (base(r) == key) n++;
    }
    // Hive keys are limited in length, so the text is hashed.
    return sha256.convert(utf8.encode('$key|$n')).toString();
  }

  /// Redraws after a row is settled or the settlement is undone.
  void refreshSettlements() => _recompute();

  // ---------------------------------------------------------------------
  // Review actions
  // ---------------------------------------------------------------------

  Future<bool> setRole(AccountRole role) async {
    final key = _accountKey;
    _role = role;
    if (key == null) {
      _recompute();
      return true;
    }
    final ok = await _saveRules(rules.withAccountRole(key, role));
    _recompute();
    return ok;
  }

  void setFlaggedOnly(bool value) {
    _flaggedOnly = value;
    _notify();
  }

  void setShowLeftOut(bool value) {
    _showLeftOut = value;
    _notify();
  }

  void toggleRow(String id, bool selected) {
    _selectionOverrides[id] = selected;
    _recompute();
  }

  void setGroupSelected(ReviewGroup group, bool selected) {
    for (final r in group.rows) {
      _selectionOverrides[r.id] = selected;
    }
    _recompute();
  }

  /// Unticks every flagged row.
  void skipAllFlagged() {
    for (final r in _review.rows) {
      if (r.flagged) _selectionOverrides[r.id] = false;
    }
    _recompute();
  }

  /// Forgets the user's ticks, back to what the importer suggested.
  void resetTicks() {
    _selectionOverrides.clear();
    _recompute();
  }

  /// Moves every row of [group] to [categoryId] for this import only.
  void moveGroup(ReviewGroup group, String categoryId) {
    for (final r in group.rows) {
      _categoryOverrides[r.id] = categoryId;
    }
    _recompute();
  }

  /// Changes one row's category. With [remember], the payee's category is
  /// saved as a rule, so this payee's other rows (and later imports) follow
  /// it. Returns false when that rule could not be saved on this device.
  Future<bool> changeCategory(
    ReviewRow row,
    String categoryId, {
    required bool remember,
  }) async {
    final payee = row.payee;
    // A payee rule is ignored for transfers to an owner, so none is saved.
    if (remember &&
        !row.ownerCandidate &&
        payee != null &&
        payee.trim().isNotEmpty) {
      final key = nameKey(payee);
      final ok = await _saveRules(rules.withPayeeRule(payee, categoryId));
      for (final r in _review.rows) {
        if (r.payee != null && nameKey(r.payee) == key) {
          _categoryOverrides.remove(r.id);
        }
      }
      _recompute();
      return ok;
    }
    _ownerClasses.remove(row.id);
    _categoryOverrides[row.id] = categoryId;
    _recompute();
    return true;
  }

  /// Splits one debit into parts (expense categories, loan principal, loan
  /// interest). The row is ticked, since the user is working on it. The split
  /// is kept for this review only.
  void setSplit(ReviewRow row, RowSplit split) {
    final clean = split.normalized();
    if (clean.parts.isEmpty) {
      _splits.remove(row.id);
    } else {
      _splits[row.id] = clean;
      _pettyCashRows.remove(row.id);
      _ownerClasses.remove(row.id);
      if (!row.alreadyPosted) _selectionOverrides[row.id] = true;
    }
    _recompute();
  }

  /// Marks one debit as a cash withdrawal into petty cash, or takes the mark
  /// off. A marked row posts a petty cash top-up and no expense, so it needs
  /// no category and cannot also be split. The row is ticked, since the user
  /// is working on it. Only a spending row that was not posted before can be
  /// marked.
  void setPettyCash(ReviewRow row, bool on) {
    if (on) {
      if (row.type != ReviewRowType.spending || row.alreadyPosted) return;
      _pettyCashRows.add(row.id);
      _splits.remove(row.id);
      _ownerClasses.remove(row.id);
      _selectionOverrides[row.id] = true;
    } else {
      _pettyCashRows.remove(row.id);
    }
    _recompute();
  }

  /// Marks one bank credit as cash banked from the till or float (a cash
  /// deposit), or takes the mark off. A marked credit posts a banked cash-out
  /// (cash down, bank up) and no income, because the sale was already counted
  /// when the customer paid in cash. Only plain money in that was not posted
  /// before can be marked.
  void setCashDeposit(LeftOutRow row, bool on) {
    if (on) {
      if (!row.canBeDeposit) return;
      _cashDepositIndexes.add(row.txn.index);
      _ownerReceipts.remove(row.txn.index);
    } else {
      _cashDepositIndexes.remove(row.txn.index);
    }
    _recompute();
  }

  /// Marks a bank credit as money from an owner, or takes the mark off when
  /// [cls] is null. A credit is either this or a cash deposit, never both.
  void setOwnerReceipt(LeftOutRow row, OwnerClass? cls) {
    if (cls == null) {
      _ownerReceipts.remove(row.txn.index);
    } else {
      if (!row.canBeDeposit || !OwnerClass.incomingKinds.contains(cls.kind)) {
        return;
      }
      _ownerReceipts[row.txn.index] = cls;
      _cashDepositIndexes.remove(row.txn.index);
    }
    _recompute();
  }

  /// Classifies a transfer to an owner: what it was, and who it went to. The
  /// row is ticked, since the user is working on it. At posting it becomes a
  /// Director/Shareholder Funds entry and no expense. Only a transfer to an
  /// owner that was not posted before can be classified; a split, a petty
  /// cash mark or a category picked for the row is dropped.
  void setOwnerClass(ReviewRow row, OwnerClass cls) {
    if (!row.ownerCandidate || row.alreadyPosted) return;
    _ownerClasses[row.id] = cls;
    _splits.remove(row.id);
    _pettyCashRows.remove(row.id);
    _categoryOverrides.remove(row.id);
    _selectionOverrides[row.id] = true;
    _recompute();
  }

  /// Takes the classification off, so the transfer waits to be classified
  /// again.
  void clearOwnerClass(String rowId) {
    _ownerClasses.remove(rowId);
    _recompute();
  }

  /// Takes a split off a row, so it is posted whole under its category again.
  void clearSplit(String rowId) {
    _splits.remove(rowId);
    _recompute();
  }

  /// The loan to preselect for a repayment from [row]: the one remembered
  /// for its payee while that loan is still active, else the only active
  /// loan, else none.
  String? suggestedLoanId(ReviewRow row) {
    final remembered = rules.payeeLoanFor(row.payee)?.loanId;
    if (remembered != null && _loans.any((l) => l.id == remembered)) {
      return remembered;
    }
    return _loans.length == 1 ? _loans.first.id : null;
  }

  /// The person from the people register whose name matches the payee of a
  /// transfer to an owner, for the classify screen to preselect. Null when no
  /// one matches or more than one does.
  String? suggestedOwnerPersonId(ReviewRow row) => personMatching(row.payee);

  /// The one active person whose name matches [payee], or null.
  String? personMatching(String? payee) {
    if (payee == null || payee.trim().isEmpty) return null;
    final owners = OwnersRepository.instance;
    if (!owners.isReady) return null;
    String? found;
    for (final p in owners.active()) {
      if (NameMatcher([p.name]).matches(payee)) {
        if (found != null) return null;
        found = p.id;
      }
    }
    return found;
  }

  /// Remembers that repayments to [payee] are for [loanId]. Returns false
  /// when that could not be saved on this device.
  Future<bool> rememberPayeeLoan(String payee, String loanId) async {
    final ok = await _saveRules(rules.withPayeeLoan(payee, loanId));
    _recompute();
    return ok;
  }

  /// Adds [payee] to the owner's own names and re-reads the statement with
  /// it. Returns false when the name could not be saved on this device.
  Future<bool> markPayeeMine(String payee) async {
    final name = payee.trim();
    if (name.isEmpty) return true;
    if (NameMatcher(rules.myNames).matches(name)) {
      _recompute();
      return true;
    }
    final ok = await _saveRules(rules.copyWith(myNames: [...rules.myNames, name]));
    _recompute();
    return ok;
  }

  // ---------------------------------------------------------------------
  // Posting
  // ---------------------------------------------------------------------

  /// Posts every ticked line as a manager expense, all or none, paid from
  /// [paidFrom]. On success the statement is closed and the posted rows are
  /// remembered, so opening the same statement again finds them unticked as
  /// "Already posted". Ticked lines that are already posted, or that have no
  /// category at all, block posting. Lines flagged only because the category
  /// is a guess (Miscellaneous when nothing matched) may be posted.
  Future<PostResult> post({required String paidFrom}) async {
    if (_posting) return const PostResult.failed('Posting is already under way.');
    final blocker = postBlocker;
    if (blocker != null) return PostResult.failed(blocker);
    final parsed = _parsed;
    final key = _accountKey;
    if (parsed == null || key == null) {
      return const PostResult.failed('Open a statement first.');
    }

    _posting = true;
    _notify();
    try {
      final rows = [
        for (final r in _review.rows)
          if (r.selected) r,
      ];
      final expenseDrafts = <ExpenseDraft>[];
      final repaymentDrafts = <RepaymentDraft>[];
      final topUpDrafts = <TopUpDraft>[];
      final fundDrafts = <FundDraft>[];

      // For each row: where its expenses, its repayment, its petty cash
      // top-up and its owner payment are in the drafts.
      final expenseAt = <List<int>>[];
      final repaymentAt = <int?>[];
      final topUpAt = <int?>[];
      final fundAt = <int?>[];
      final postedAt = DateTime.now();

      // Transfers to an owner the user classified. Each one becomes a
      // Director/Shareholder Funds entry out of the bank account, and never an
      // expense, so nothing is counted twice.
      final ownerRows = [
        for (final r in rows)
          if (r.ownerClass != null) r,
      ];
      // Credits marked as money from an owner: funds entries into the bank.
      final receiptRows = [
        for (final l in _review.leftOut)
          if (l.ownerIn != null && !l.alreadyPosted) l,
      ];
      String? fundAccountId;
      if (receiptRows.isNotEmpty) {
        if (drawsOnPettyCash(paidFrom)) {
          return const PostResult.failed(
              'Money from an owner on a statement went into the bank account. '
              'Choose it under "Paid from" instead of Cash.');
        }
        fundAccountId = _resolveFundAccount(paidFrom);
        if (fundAccountId == null) {
          return const PostResult.failed(
              'Owner money needs one of your bank accounts. Add the account '
              'under Bank accounts, with the same name as the "Paid from" '
              'choice, then post again.');
        }
      }
      if (ownerRows.isNotEmpty) {
        if (drawsOnPettyCash(paidFrom)) {
          return const PostResult.failed(
              'Transfers to an owner left the bank account. Choose the bank '
              'account under "Paid from" instead of Cash.');
        }
        fundAccountId = _resolveFundAccount(paidFrom);
        if (fundAccountId == null) {
          return const PostResult.failed(
              'Owner payments need one of your bank accounts. Add the account '
              'under Bank accounts, with the same name as the "Paid from" '
              'choice, then post again.');
        }
      }

      for (final r in rows) {
        final oc = r.ownerClass;
        if (oc != null) {
          expenseAt.add(const <int>[]);
          repaymentAt.add(null);
          topUpAt.add(null);
          fundAt.add(fundDrafts.length);
          fundDrafts.add(FundDraft(
            kind: oc.kind,
            date: r.date,
            // A dividend with tax withheld settles the cash paid plus the
            // tax: the statement shows only the cash.
            amount: oc.withheldMinor > 0
                ? r.amount + oc.withheldMinor / 100.0
                : r.amount,
            personId: oc.personId,
            accountId: fundAccountId!,
            note: expenseDescriptionFor(r),
            loanId: oc.loanId,
            withheld: oc.withheldMinor / 100.0,
          ));
          continue;
        }
        if (r.pettyCash) {
          // A cash withdrawal moves money from the bank into the float. It is
          // not an expense, so no expense draft is made.
          final draft = TopUpDraft(
            date: PettyCashRepository.dateOnly(r.date),
            amount: r.amount,
            source: PettyCashSource.bankWithdrawal,
            note: expenseDescriptionFor(r),
            fromImport: true,
          );
          final problem = PettyCashRepository.problemWith(draft, postedAt);
          if (problem != null) {
            return PostResult.failed('${r.title}: $problem');
          }
          expenseAt.add(const <int>[]);
          repaymentAt.add(null);
          topUpAt.add(topUpDrafts.length);
          fundAt.add(null);
          topUpDrafts.add(draft);
          continue;
        }
        final mine = <int>[];
        int? repayment;
        final split = r.split;
        if (split == null) {
          final category = r.categoryId;
          if (category == null || category.isEmpty) {
            return PostResult.failed('${r.title} has no category.');
          }
          mine.add(expenseDrafts.length);
          expenseDrafts.add(ExpenseDraft(
            date: r.date,
            categoryId: category,
            amount: r.amount,
            vendor: r.payee,
            description: expenseDescriptionFor(r),
          ));
        } else {
          if (r.blockPost) return PostResult.failed('${r.title}: ${r.flagReason}');
          final parts = split.expenseParts;
          for (var i = 0; i < parts.length; i++) {
            final category = parts[i].categoryId;
            if (category == null || category.isEmpty) {
              return PostResult.failed('${r.title} has a part with no category.');
            }
            final label = parts.length > 1
                ? 'part ${i + 1} of ${parts.length}, ${_categoryName(category)}'
                : _categoryName(category);
            mine.add(expenseDrafts.length);
            expenseDrafts.add(ExpenseDraft(
              date: r.date,
              categoryId: category,
              amount: parts[i].amountKobo / 100.0,
              vendor: r.payee,
              description: expenseDescriptionFor(r, partLabel: label),
            ));
          }
          if (split.hasLoan) {
            final loanId = split.loanId;
            if (loanId == null) {
              return PostResult.failed('${r.title}: choose which loan this is for.');
            }
            repayment = repaymentDrafts.length;
            repaymentDrafts.add(RepaymentDraft(
              loanId: loanId,
              date: r.date,
              principalAmount: split.principalKobo / 100.0,
              interestAmount: split.interestKobo / 100.0,
              note: expenseDescriptionFor(r),
            ));
          }
        }
        expenseAt.add(mine);
        repaymentAt.add(repayment);
        topUpAt.add(null);
        fundAt.add(null);
      }

      // Owner money in comes after the owner payments in the same list.
      final receiptStart = fundDrafts.length;
      for (final l in receiptRows) {
        fundDrafts.add(FundDraft(
          kind: l.ownerIn!.kind,
          date: l.date,
          amount: l.txn.credit,
          personId: l.ownerIn!.personId,
          accountId: fundAccountId!,
          sourceName: l.ownerIn!.sourceName,
          note: ownerReceiptNoteFor(l),
        ));
      }

      // Credits marked as cash deposits. Each becomes a banked cash-out into
      // the account chosen as "paid from": cash down, bank up, no income.
      final depositRows = [
        for (final l in _review.leftOut)
          if (l.cashDeposit && !l.alreadyPosted) l,
      ];
      final cashOutDrafts = <CashOutDraft>[];
      if (depositRows.isNotEmpty) {
        if (drawsOnPettyCash(paidFrom)) {
          return const PostResult.failed(
              'Cash deposits need the bank account the cash was paid into. '
              'Choose it under "Paid from" instead of Cash.');
        }
        for (final l in depositRows) {
          final draft = CashOutDraft(
            date: PettyCashRepository.dateOnly(l.date),
            amount: l.txn.credit,
            reason: CashOutReason.banked,
            note: cashDepositNoteFor(l),
            toMethod: paidFrom,
            fromImport: true,
          );
          final problem = PettyCashRepository.problemWithCashOut(
            date: draft.date,
            amount: draft.amount,
            reason: draft.reason,
            note: draft.note,
            today: postedAt,
          );
          if (problem != null) {
            return PostResult.failed('${l.title}: $problem');
          }
          cashOutDrafts.add(draft);
        }
      }

      // Every repayment is checked before anything is written, so a problem
      // with a loan stops the whole posting.
      if (repaymentDrafts.isNotEmpty) {
        final String? problem;
        try {
          problem = await _checkRepayments(repaymentDrafts, paidFrom);
        } catch (_) {
          return const PostResult.failed(
              'Nothing was posted. The loans could not be read on this device.');
        }
        if (problem != null) return PostResult.failed(problem);
      }

      // The owner payments are checked together too, before anything is
      // written.
      if (fundDrafts.isNotEmpty) {
        ({int index, String message})? bad;
        try {
          bad = _checkFundEntries(fundDrafts);
        } catch (_) {
          return const PostResult.failed(
              'Nothing was posted. Director/Shareholder Funds could not be '
              'read on this device.');
        }
        if (bad != null) {
          final title = bad.index < receiptStart
              ? ownerRows[bad.index].title
              : receiptRows[bad.index - receiptStart].title;
          return PostResult.failed('$title: ${bad.message}');
        }
      }

      var expenseIds = <String>[];
      if (expenseDrafts.isNotEmpty) {
        final ExpenseBatchResult saved;
        try {
          saved = await _saveExpenses(expenseDrafts, paidFrom);
        } catch (_) {
          return const PostResult.failed(
              'Nothing was posted. The expenses could not be saved on this device.');
        }
        if (!saved.ok) {
          return PostResult.failed(saved.error ?? 'The expenses could not be saved.');
        }
        if (saved.ids.length != expenseDrafts.length) {
          return const PostResult.failed(
              'The expenses could not be saved. Check the Expenses tab before trying again.');
        }
        expenseIds = saved.ids;
      }

      var topUpIds = <String>[];
      if (topUpDrafts.isNotEmpty) {
        TopUpBatchResult? saved;
        try {
          saved = await _saveTopUps(topUpDrafts);
        } catch (_) {
          saved = null;
        }
        if (saved == null ||
            !saved.ok ||
            saved.ids.length != topUpDrafts.length) {
          // Take back the expenses saved a moment ago, so nothing is half done.
          var undone = true;
          if (expenseIds.isNotEmpty) {
            try {
              undone = await _discardExpenses(expenseIds);
            } catch (_) {
              undone = false;
            }
          }
          final why = saved?.error ??
              'The petty cash top-ups could not be saved on this device.';
          return PostResult.failed(undone
              ? why
              : '$why Some expenses were saved before this failed. Check the '
                  'Expenses tab before trying again.');
        }
        topUpIds = saved.ids;
      }

      var cashOutIds = <String>[];
      if (cashOutDrafts.isNotEmpty) {
        CashOutBatchResult? saved;
        try {
          saved = await _saveCashOuts(cashOutDrafts);
        } catch (_) {
          saved = null;
        }
        if (saved == null ||
            !saved.ok ||
            saved.ids.length != cashOutDrafts.length) {
          // Take back what was saved a moment ago, so nothing is half done.
          var undone = true;
          if (expenseIds.isNotEmpty) {
            try {
              undone = await _discardExpenses(expenseIds);
            } catch (_) {
              undone = false;
            }
          }
          var topUpsUndone = true;
          if (topUpIds.isNotEmpty) {
            try {
              topUpsUndone = await _discardTopUps(topUpIds);
            } catch (_) {
              topUpsUndone = false;
            }
          }
          final why =
              saved?.error ?? 'The cash deposits could not be saved on this device.';
          if (!undone) {
            return PostResult.failed(
                '$why Some expenses were saved before this failed. Check the '
                'Expenses tab before trying again.');
          }
          if (!topUpsUndone) {
            return PostResult.failed(
                '$why Some petty cash top-ups were saved before this failed. '
                'Check the petty cash history before trying again.');
          }
          return PostResult.failed(why);
        }
        cashOutIds = saved.ids;
      }

      var repaymentIds = <String>[];
      if (repaymentDrafts.isNotEmpty) {
        RepaymentBatchResult? saved;
        try {
          saved = await _saveRepayments(repaymentDrafts, paidFrom);
        } catch (_) {
          saved = null;
        }
        if (saved == null ||
            !saved.ok ||
            saved.ids.length != repaymentDrafts.length) {
          // Take back the expenses and top-ups saved a moment ago, so nothing
          // is half done.
          var undone = true;
          if (expenseIds.isNotEmpty) {
            try {
              undone = await _discardExpenses(expenseIds);
            } catch (_) {
              undone = false;
            }
          }
          var topUpsUndone = true;
          if (topUpIds.isNotEmpty) {
            try {
              topUpsUndone = await _discardTopUps(topUpIds);
            } catch (_) {
              topUpsUndone = false;
            }
          }
          var cashOutsUndone = true;
          if (cashOutIds.isNotEmpty) {
            try {
              cashOutsUndone = await _discardCashOuts(cashOutIds);
            } catch (_) {
              cashOutsUndone = false;
            }
          }
          final why = saved?.error ??
              'The loan repayments could not be saved on this device.';
          if (!cashOutsUndone) {
            return PostResult.failed(
                '$why Some cash deposits were saved before this failed. '
                'Check the petty cash history before trying again.');
          }
          if (!undone) {
            return PostResult.failed(
                '$why Some expenses were saved before this failed. Check the '
                'Expenses tab before trying again.');
          }
          if (!topUpsUndone) {
            return PostResult.failed(
                '$why Some petty cash top-ups were saved before this failed. '
                'Check the petty cash history before trying again.');
          }
          return PostResult.failed(why);
        }
        repaymentIds = saved.ids;
      }

      // The owner payments go in last. If one cannot be saved, everything
      // saved a moment ago in this posting is taken back, so nothing is half
      // done.
      var fundIds = <String>[];
      if (fundDrafts.isNotEmpty) {
        final savedFund = <String>[];
        String? failure;
        for (final d in fundDrafts) {
          try {
            final res = await _saveFundEntry(d);
            final id = res.id;
            if (!res.ok || id == null) {
              failure = res.error ??
                  'The owner payments could not be saved on this device.';
              break;
            }
            savedFund.add(id);
          } catch (_) {
            failure = 'The owner payments could not be saved on this device.';
            break;
          }
        }
        if (failure != null) {
          Future<bool> attempt(Future<bool> Function() f) async {
            try {
              return await f();
            } catch (_) {
              return false;
            }
          }

          var clean = true;
          if (savedFund.isNotEmpty) {
            clean = await attempt(() => _discardFundEntries(savedFund)) && clean;
          }
          if (repaymentIds.isNotEmpty) {
            clean = await attempt(() => _discardRepayments(repaymentIds)) && clean;
          }
          if (cashOutIds.isNotEmpty) {
            clean = await attempt(() => _discardCashOuts(cashOutIds)) && clean;
          }
          if (topUpIds.isNotEmpty) {
            clean = await attempt(() => _discardTopUps(topUpIds)) && clean;
          }
          if (expenseIds.isNotEmpty) {
            clean = await attempt(() => _discardExpenses(expenseIds)) && clean;
          }
          return PostResult.failed(clean
              ? failure
              : '$failure Some records were saved before this failed. Check '
                  'the Expenses tab, the petty cash history, the Loans '
                  'section and Director/Shareholder Funds before trying '
                  'again.');
        }
        fundIds = savedFund;
      }

      final byIndex = <int, ParsedTxn>{
        for (final t in parsed.transactions) t.index: t,
      };
      final entries = <MapEntry<ParsedTxn, String>>[];
      var kobo = 0;
      for (var i = 0; i < rows.length; i++) {
        kobo += (rows[i].amount * 100).round();
        final ids = <String>[
          for (final j in expenseAt[i]) expenseIds[j],
          if (repaymentAt[i] != null) repaymentIds[repaymentAt[i]!],
          if (topUpAt[i] != null) topUpIds[topUpAt[i]!],
          if (fundAt[i] != null) fundIds[fundAt[i]!],
        ];
        final stored = ImportLedger.joinIds(ids);
        for (final index in rows[i].txnIndexes) {
          final txn = byIndex[index];
          if (txn != null) entries.add(MapEntry(txn, stored));
        }
      }
      // A cash deposit is remembered under its credit row, so the same
      // statement is not posted twice.
      for (var i = 0; i < depositRows.length; i++) {
        final txn = byIndex[depositRows[i].txn.index];
        if (txn != null) entries.add(MapEntry(txn, cashOutIds[i]));
      }
      var receiptKobo = 0;
      for (var i = 0; i < receiptRows.length; i++) {
        final txn = byIndex[receiptRows[i].txn.index];
        if (txn != null) {
          entries.add(MapEntry(txn, fundIds[receiptStart + i]));
        }
        receiptKobo += (receiptRows[i].txn.credit * 100).round();
      }
      var depositKobo = 0;
      for (final l in depositRows) {
        depositKobo += (l.txn.credit * 100).round();
      }
      var historySaved = await _ledger.record(key, entries);
      final batchSaved = await _ledger.recordBatch(ImportBatch(
        id: 'b_${postedAt.microsecondsSinceEpoch}',
        postedAt: postedAt,
        fileName: _fileName ?? 'Statement',
        accountKey: key,
        expenseIds: expenseIds,
        loanRepaymentIds: repaymentIds,
        pettyCashIds: topUpIds,
        cashOutIds: cashOutIds,
        fundEntryIds: fundIds,
        total: kobo / 100.0,
      ));
      historySaved = historySaved && batchSaved;
      await _ledger.rememberPaidFrom(key, paidFrom);

      var ownerKobo = 0;
      for (final r in ownerRows) {
        ownerKobo += (r.amount * 100).round();
      }
      final result = PostResult.posted(
        count: rows.length + depositRows.length + receiptRows.length,
        total: kobo / 100.0,
        historySaved: historySaved,
        expenseCount: expenseIds.length,
        repaymentCount: repaymentIds.length,
        topUpCount: topUpIds.length,
        cashDepositCount: cashOutIds.length,
        cashDepositTotal: depositKobo / 100.0,
        fundEntryCount: fundIds.length,
        fundEntryTotal: ownerKobo / 100.0,
        ownerReceiptCount: receiptRows.length,
        ownerReceiptTotal: receiptKobo / 100.0,
      );
      close();
      return result;
    } finally {
      _posting = false;
      _notify();
    }
  }

  /// Undoes one posted import: every expense it saved is voided (the ones
  /// already voided are skipped), which also frees its statement rows to be
  /// imported again. Nothing is deleted.
  Future<UndoResult> undoBatch(String batchId) async {
    ImportBatch? batch;
    for (final b in _ledger.batches()) {
      if (b.id == batchId) batch = b;
    }
    if (batch == null) {
      return const UndoResult.failed('That import could not be found.');
    }
    if (batch.undone) {
      return const UndoResult.failed('That import was already undone.');
    }

    final reason = 'Statement import undone: ${batch.fileName}';
    final int voided;
    final int repaymentsVoided;
    final int topUpsVoided;
    final int cashOutsVoided;
    final int fundsVoided;
    try {
      voided = batch.expenseIds.isEmpty
          ? 0
          : await _voidExpenses(batch.expenseIds, reason);
      repaymentsVoided = batch.loanRepaymentIds.isEmpty
          ? 0
          : await _voidRepayments(batch.loanRepaymentIds, reason);
      topUpsVoided = batch.pettyCashIds.isEmpty
          ? 0
          : await _voidTopUps(batch.pettyCashIds, reason);
      cashOutsVoided = batch.cashOutIds.isEmpty
          ? 0
          : await _voidCashOuts(batch.cashOutIds, reason);
      fundsVoided = batch.fundEntryIds.isEmpty
          ? 0
          : await _voidFundEntries(batch.fundEntryIds, reason);
    } catch (_) {
      _notify();
      return const UndoResult.failed(
          'Some expenses, loan repayments, petty cash top-ups, cash '
          'deposits or owner payments could not be voided. Tap Undo again to '
          'finish.');
    }
    await _ledger.markBatchUndone(batch.id, DateTime.now());
    _notify();
    return UndoResult.undone(voided,
        repaymentCount: repaymentsVoided,
        topUpCount: topUpsVoided,
        cashOutCount: cashOutsVoided,
        fundEntryCount: fundsVoided);
  }
}
