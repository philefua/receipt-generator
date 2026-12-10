import '../models/parsed_txn.dart';
import 'category_type.dart';
import 'import_rules.dart';
import 'name_matcher.dart';

/// Which step of the precedence order produced the category.
enum CategorySource {
  /// 1. A saved rule for this payee.
  payeeRule,

  /// 2. A word in the narration the sender typed.
  narrationKeyword,

  /// 3. The label the bank put on the row ("Top up Airtime").
  bankLabel,

  /// A transfer to one of the owner's own names with nothing to go on.
  ownerFallback,

  /// 4. Nothing matched.
  fallback,
}

/// Why a row starts unticked on the review screen. The user can tick it back.
enum SkipReason {
  /// Money coming in is not an expense.
  inflow,

  /// A reversal, or a transfer that was reversed.
  reversal,

  /// The classifier marked the row to leave out.
  ignored,

  /// The account was tagged as the owner's personal account.
  personalAccount,

  /// Matches a skip pattern (by default savings and auto deposits).
  skipPattern,

  /// A transfer to the owner's own name while "count owner transfers" is off.
  ownerTransferNotCounted,
}

class CategoryDecision {
  /// The suggested expense category, or null when there is none to suggest
  /// (inflows and reversals, or no usable fallback exists).
  final String? categoryId;

  /// Null when the row is skipped before any category step applies.
  final CategorySource? source;

  /// The type that matched, when a keyword or bank label did.
  final CategoryType? type;

  /// The row needs a human look: the category is a fallback, or the matched
  /// type is not yet mapped to one of the business's categories.
  final bool flagged;

  /// A keyword or label matched a type the business has not mapped yet.
  final bool unmappedType;

  /// The payee is one of the owner's own names.
  final bool ownerTransfer;

  final SkipReason? skipReason;

  const CategoryDecision({
    this.categoryId,
    this.source,
    this.type,
    this.flagged = false,
    this.unmappedType = false,
    this.ownerTransfer = false,
    this.skipReason,
  });

  bool get skipped => skipReason != null;
}

/// Lower-case words of [text], punctuation removed, for pattern matching.
String _words(String? text) => (text ?? '')
    .toLowerCase()
    .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
    .trim();

String _squash(String? text) =>
    (text ?? '').toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');

/// Suggests a category and a default skip for each parsed row.
///
/// Category precedence: payee rule, narration keyword, bank label, then the
/// fallback (Miscellaneous by default), which is flagged. Nothing here writes
/// anything; the review screen decides.
class ImportCategorizer {
  final ImportRules rules;

  /// Category ids that exist and are not archived. Null means every id is
  /// usable (tests). A category that is gone or archived is treated like one
  /// that was never mapped.
  final Set<String>? usableCategoryIds;

  final NameMatcher _owner;

  ImportCategorizer(this.rules, {this.usableCategoryIds})
      : _owner = NameMatcher(rules.myNames);

  bool _usable(String? id) =>
      id != null && id.isNotEmpty && (usableCategoryIds?.contains(id) ?? true);

  /// True when [payee] is one of the owner's own names.
  bool isOwnerPayee(String? payee) => _owner.matches(payee);

  CategoryDecision decide(ParsedTxn txn, {AccountRole role = AccountRole.business}) {
    // Rows that are never spending: no category is suggested.
    if (txn.kind == TxnKind.inflow || (txn.isCredit && !txn.isDebit)) {
      return const CategoryDecision(skipReason: SkipReason.inflow);
    }
    if (txn.kind == TxnKind.reversal) {
      return const CategoryDecision(skipReason: SkipReason.reversal);
    }
    if (txn.kind == TxnKind.ignored) {
      return const CategoryDecision(skipReason: SkipReason.ignored);
    }

    final owner = txn.kind == TxnKind.ownerTransfer || isOwnerPayee(txn.counterparty);

    SkipReason? skip;
    if (role == AccountRole.personal) {
      skip = SkipReason.personalAccount;
    } else if (txn.kind == TxnKind.savings || _matchesSkipPattern(txn)) {
      skip = SkipReason.skipPattern;
    } else if (owner && !rules.countOwnerTransfers) {
      skip = SkipReason.ownerTransferNotCounted;
    }

    return _categorize(txn, owner: owner, skip: skip);
  }

  bool _matchesSkipPattern(ParsedTxn txn) {
    final text = ' ${_words('${txn.description} ${txn.counterparty ?? ''} ${txn.narration ?? ''}')} ';
    for (final pattern in rules.skipPatterns) {
      final p = _words(pattern);
      if (p.isNotEmpty && text.contains(' $p ')) return true;
    }
    return false;
  }

  CategoryDecision _categorize(ParsedTxn txn, {required bool owner, SkipReason? skip}) {
    // 1. Saved payee rule.
    final rule = rules.payeeRuleFor(txn.counterparty);
    if (rule != null && _usable(rule.categoryId)) {
      return CategoryDecision(
        categoryId: rule.categoryId,
        source: CategorySource.payeeRule,
        ownerTransfer: owner,
        skipReason: skip,
      );
    }

    // 2. Narration keywords, 3. bank label. The first one that names a type
    // decides; an unmapped type ends the search so the user maps it once.
    final byNarration = _typeFromNarration(txn.narration);
    final byLabel = byNarration == null ? _typeFromLabel(txn.description) : null;
    final type = byNarration ?? byLabel;
    if (type != null) {
      final mapped = rules.typeMap[type];
      if (_usable(mapped)) {
        return CategoryDecision(
          categoryId: mapped,
          source: byNarration != null
              ? CategorySource.narrationKeyword
              : CategorySource.bankLabel,
          type: type,
          ownerTransfer: owner,
          skipReason: skip,
        );
      }
      return CategoryDecision(
        categoryId: !owner && _usable(rules.fallbackCategoryId)
            ? rules.fallbackCategoryId
            : null,
        source: byNarration != null
            ? CategorySource.narrationKeyword
            : CategorySource.bankLabel,
        type: type,
        flagged: true,
        unmappedType: true,
        ownerTransfer: owner,
        skipReason: skip,
      );
    }

    // 4. Fallback, flagged. An owner transfer with nothing to go on gets no
    // category: it may be drawings or a loan, so the user must choose.
    return CategoryDecision(
      categoryId: !owner && _usable(rules.fallbackCategoryId)
          ? rules.fallbackCategoryId
          : null,
      source: owner ? CategorySource.ownerFallback : CategorySource.fallback,
      flagged: true,
      ownerTransfer: owner,
      skipReason: skip,
    );
  }

  CategoryType? _typeFromNarration(String? narration) {
    final words = _words(narration).split(' ').where((w) => w.isNotEmpty).toSet();
    if (words.isEmpty) return null;
    for (final type in CategoryType.values) {
      final extra = rules.extraKeywords[type] ?? const <String>[];
      final all = {
        ...type.keywords,
        for (final k in extra) _words(k),
      };
      if (words.any(all.contains)) return type;
    }
    return null;
  }

  CategoryType? _typeFromLabel(String description) {
    final label = _squash(description);
    if (label.isEmpty) return null;
    for (final type in CategoryType.values) {
      if (type.labelPrefixes.any(label.startsWith)) return type;
    }
    return null;
  }
}
