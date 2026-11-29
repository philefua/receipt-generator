import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import 'bank_profile.dart';
import 'import_review.dart';
import 'import_rules_store.dart';
import 'profile_loader.dart';
import 'rules/import_rules.dart';
import 'rules/name_matcher.dart';
import 'statement_classifier.dart';
import 'statement_loader.dart';
import 'statement_parser.dart';
import 'statement_validator.dart';

/// Holds one statement being reviewed on the Import tab.
///
/// Nothing here writes an expense. The only thing saved is the importer's own
/// rules (account role, payee rules, "my names"), through [ImportRulesStore].
/// Ticks and one-off category changes live in memory until posting arrives.
class ImportReviewController extends ChangeNotifier {
  ImportReviewController({
    ImportRulesStore? store,
    Set<String>? Function()? usableCategoryIds,
    Future<List<BankProfile>> Function()? loadProfiles,
  })  : _store = store ?? ImportRulesStore(),
        _usableCategoryIds = usableCategoryIds ?? (() => null),
        _loadProfiles = loadProfiles ?? (() => ProfileLoader.loadBuiltIn()) {
    rules = _store.load();
    rulesProblem = _store.loadProblem;
  }

  final ImportRulesStore _store;
  final Set<String>? Function() _usableCategoryIds;
  final Future<List<BankProfile>> Function() _loadProfiles;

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

  bool _flaggedOnly = false;
  bool _showLeftOut = false;
  bool _disposed = false;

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

  ReviewSummary get summary => summarizeReview(_review);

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
    _categoryOverrides.clear();
    _selectionOverrides.clear();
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
    _categoryOverrides.clear();
    _selectionOverrides.clear();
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
    _review = buildReview(
      parsed: p,
      classification: c,
      rules: rules,
      role: _role,
      usableCategoryIds: _usableCategoryIds(),
      categoryOverrides: _categoryOverrides,
      selectionOverrides: _selectionOverrides,
    );
    _notify();
  }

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
    if (remember && payee != null && payee.trim().isNotEmpty) {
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
    _categoryOverrides[row.id] = categoryId;
    _recompute();
    return true;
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
}
