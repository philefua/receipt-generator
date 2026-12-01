import 'dart:convert';

import 'category_type.dart';
import 'name_matcher.dart';

/// Whether an account's rows are business spending or the owner's own.
enum AccountRole { business, personal }

/// "Payments to this payee go to this category." Saved whenever the user
/// corrects a category on the review screen.
class PayeeRule {
  /// Order-free name key (see [nameKey]); this is what is matched.
  final String key;

  /// The name as the user last saw it, for display.
  final String payee;

  /// An expense category id.
  final String categoryId;

  const PayeeRule({
    required this.key,
    required this.payee,
    required this.categoryId,
  });
}

/// "Repayments to this payee are for this loan." Saved when the user asks to
/// remember the lender on the split sheet. The loan is only a suggestion the
/// next time: it is used only while that loan is still active.
class PayeeLoanRule {
  final String key;
  final String payee;
  final String loanId;

  const PayeeLoanRule({
    required this.key,
    required this.payee,
    required this.loanId,
  });
}

/// Builds the key an account's role is remembered under: the account number
/// when the statement has one, otherwise the profile plus a name the user gave
/// the account (a file name is not stable, a re-download changes it).
String accountKeyFor({
  required String profileId,
  String? accountNumber,
  String? label,
}) {
  final number = accountNumber?.trim() ?? '';
  if (number.isNotEmpty) return 'acct:$number';
  final name = nameKey(label);
  return 'profile:$profileId:$name';
}

/// Everything the importer remembers between imports. Immutable: every change
/// returns a new value, which the store then saves.
class ImportRules {
  static const int schemaVersion = 1;

  /// Spending with no usable suggestion lands here, flagged for review.
  static const String defaultFallbackCategoryId = 'seed_op_misc';

  /// Rows containing any of these words are skipped by default.
  static const List<String> defaultSkipPatterns = ['savings', 'auto deposit'];

  /// Which of the business's own categories each [CategoryType] uses.
  final Map<CategoryType, String> typeMap;

  final List<PayeeRule> payeeRules;

  /// Which loan a lender's repayments belong to, by payee.
  final List<PayeeLoanRule> payeeLoanRules;

  /// Extra narration words the user added, per type.
  final Map<CategoryType, List<String>> extraKeywords;

  final List<String> skipPatterns;

  /// By account key (see [accountKeyFor]).
  final Map<String, AccountRole> accountRoles;

  /// The owner's own names and accounts.
  final List<String> myNames;

  /// When on, a debit to one of [myNames] is a business expense.
  final bool countOwnerTransfers;

  final String fallbackCategoryId;

  const ImportRules({
    this.typeMap = const {},
    this.payeeRules = const [],
    this.payeeLoanRules = const [],
    this.extraKeywords = const {},
    this.skipPatterns = defaultSkipPatterns,
    this.accountRoles = const {},
    this.myNames = const [],
    this.countOwnerTransfers = true,
    this.fallbackCategoryId = defaultFallbackCategoryId,
  });

  ImportRules copyWith({
    Map<CategoryType, String>? typeMap,
    List<PayeeRule>? payeeRules,
    List<PayeeLoanRule>? payeeLoanRules,
    Map<CategoryType, List<String>>? extraKeywords,
    List<String>? skipPatterns,
    Map<String, AccountRole>? accountRoles,
    List<String>? myNames,
    bool? countOwnerTransfers,
    String? fallbackCategoryId,
  }) {
    return ImportRules(
      typeMap: typeMap ?? this.typeMap,
      payeeRules: payeeRules ?? this.payeeRules,
      payeeLoanRules: payeeLoanRules ?? this.payeeLoanRules,
      extraKeywords: extraKeywords ?? this.extraKeywords,
      skipPatterns: skipPatterns ?? this.skipPatterns,
      accountRoles: accountRoles ?? this.accountRoles,
      myNames: myNames ?? this.myNames,
      countOwnerTransfers: countOwnerTransfers ?? this.countOwnerTransfers,
      fallbackCategoryId: fallbackCategoryId ?? this.fallbackCategoryId,
    );
  }

  /// Sets (or clears, with null) the category a type maps to.
  ImportRules withTypeMapping(CategoryType type, String? categoryId) {
    final next = Map<CategoryType, String>.of(typeMap);
    if (categoryId == null || categoryId.isEmpty) {
      next.remove(type);
    } else {
      next[type] = categoryId;
    }
    return copyWith(typeMap: next);
  }

  /// Adds or replaces the rule for [payee]. A blank payee changes nothing.
  ImportRules withPayeeRule(String payee, String categoryId) {
    final key = nameKey(payee);
    if (key.isEmpty || categoryId.isEmpty) return this;
    final next = [
      for (final r in payeeRules)
        if (r.key != key) r,
      PayeeRule(key: key, payee: payee.trim(), categoryId: categoryId),
    ];
    return copyWith(payeeRules: next);
  }

  ImportRules withoutPayeeRule(String key) =>
      copyWith(payeeRules: [for (final r in payeeRules) if (r.key != key) r]);

  PayeeRule? payeeRuleFor(String? payee) {
    final key = nameKey(payee);
    if (key.isEmpty) return null;
    for (final r in payeeRules) {
      if (r.key == key) return r;
    }
    return null;
  }

  /// Adds or replaces the loan a payee's repayments belong to.
  ImportRules withPayeeLoan(String payee, String loanId) {
    final key = nameKey(payee);
    if (key.isEmpty || loanId.isEmpty) return this;
    final next = [
      for (final r in payeeLoanRules)
        if (r.key != key) r,
      PayeeLoanRule(key: key, payee: payee.trim(), loanId: loanId),
    ];
    return copyWith(payeeLoanRules: next);
  }

  PayeeLoanRule? payeeLoanFor(String? payee) {
    final key = nameKey(payee);
    if (key.isEmpty) return null;
    for (final r in payeeLoanRules) {
      if (r.key == key) return r;
    }
    return null;
  }

  ImportRules withAccountRole(String accountKey, AccountRole role) =>
      copyWith(accountRoles: {...accountRoles, accountKey: role});

  AccountRole? roleFor(String accountKey) => accountRoles[accountKey];

  // ---- JSON (saved locally, and exported to move to another tablet) ----

  Map<String, dynamic> toJson() => {
        'format': 'printiverse-import-rules',
        'schemaVersion': schemaVersion,
        'typeMap': {for (final e in typeMap.entries) e.key.id: e.value},
        'payeeRules': [
          for (final r in payeeRules)
            {'key': r.key, 'payee': r.payee, 'categoryId': r.categoryId},
        ],
        if (payeeLoanRules.isNotEmpty)
          'payeeLoans': [
            for (final r in payeeLoanRules)
              {'key': r.key, 'payee': r.payee, 'loanId': r.loanId},
          ],
        'extraKeywords': {
          for (final e in extraKeywords.entries)
            if (e.value.isNotEmpty) e.key.id: e.value,
        },
        'skipPatterns': skipPatterns,
        'accountRoles': {
          for (final e in accountRoles.entries) e.key: e.value.name,
        },
        'myNames': myNames,
        'countOwnerTransfers': countOwnerTransfers,
        'fallbackCategoryId': fallbackCategoryId,
      };

  String toJsonString() => const JsonEncoder.withIndent('  ').convert(toJson());

  /// Reads rules saved by [toJson]. Strict about the file as a whole (not JSON,
  /// not ours, or from a newer app: [FormatException] with a plain message),
  /// forgiving inside it (an entry of an unknown type or the wrong shape is
  /// dropped, the rest is kept).
  factory ImportRules.fromJsonString(String source) {
    final Object? decoded;
    try {
      decoded = jsonDecode(source);
    } on FormatException {
      throw const FormatException('This is not a rules file.');
    }
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('This is not a rules file.');
    }
    return ImportRules.fromJson(decoded);
  }

  factory ImportRules.fromJson(Map<String, dynamic> json) {
    if (json['format'] != 'printiverse-import-rules') {
      throw const FormatException('This is not a Printiverse rules file.');
    }
    final version = json['schemaVersion'];
    if (version is! int) {
      throw const FormatException('This rules file has no version number.');
    }
    if (version > schemaVersion) {
      throw const FormatException(
          'This rules file is from a newer version of the app.');
    }

    List<String> strings(Object? v) => [
          if (v is List)
            for (final s in v)
              if (s is String && s.trim().isNotEmpty) s.trim(),
        ];

    final typeMap = <CategoryType, String>{};
    final rawMap = json['typeMap'];
    if (rawMap is Map) {
      for (final e in rawMap.entries) {
        final type = CategoryType.fromId(e.key.toString());
        final id = e.value;
        if (type != null && id is String && id.isNotEmpty) typeMap[type] = id;
      }
    }

    final rules = <PayeeRule>[];
    final seen = <String>{};
    final rawRules = json['payeeRules'];
    if (rawRules is List) {
      for (final r in rawRules) {
        if (r is! Map) continue;
        final payee = r['payee'];
        final category = r['categoryId'];
        if (payee is! String || category is! String || category.isEmpty) {
          continue;
        }
        final key = nameKey(payee);
        if (key.isEmpty || !seen.add(key)) continue;
        rules.add(PayeeRule(key: key, payee: payee.trim(), categoryId: category));
      }
    }

    final loanRules = <PayeeLoanRule>[];
    final seenLoans = <String>{};
    final rawLoans = json['payeeLoans'];
    if (rawLoans is List) {
      for (final r in rawLoans) {
        if (r is! Map) continue;
        final payee = r['payee'];
        final loanId = r['loanId'];
        if (payee is! String || loanId is! String || loanId.isEmpty) continue;
        final key = nameKey(payee);
        if (key.isEmpty || !seenLoans.add(key)) continue;
        loanRules
            .add(PayeeLoanRule(key: key, payee: payee.trim(), loanId: loanId));
      }
    }

    final extra = <CategoryType, List<String>>{};
    final rawExtra = json['extraKeywords'];
    if (rawExtra is Map) {
      for (final e in rawExtra.entries) {
        final type = CategoryType.fromId(e.key.toString());
        final words = strings(e.value);
        if (type != null && words.isNotEmpty) extra[type] = words;
      }
    }

    final roles = <String, AccountRole>{};
    final rawRoles = json['accountRoles'];
    if (rawRoles is Map) {
      for (final e in rawRoles.entries) {
        for (final role in AccountRole.values) {
          if (role.name == e.value) roles[e.key.toString()] = role;
        }
      }
    }

    final fallback = json['fallbackCategoryId'];
    return ImportRules(
      typeMap: typeMap,
      payeeRules: rules,
      payeeLoanRules: loanRules,
      extraKeywords: extra,
      skipPatterns: json.containsKey('skipPatterns')
          ? strings(json['skipPatterns'])
          : defaultSkipPatterns,
      accountRoles: roles,
      myNames: strings(json['myNames']),
      countOwnerTransfers: json['countOwnerTransfers'] != false,
      fallbackCategoryId: fallback is String && fallback.isNotEmpty
          ? fallback
          : defaultFallbackCategoryId,
    );
  }

  /// Adds what [other] knows to this. Where both have an entry for the same
  /// thing (a type, a payee, an account), [other] wins. Lists are united.
  ImportRules mergeWith(ImportRules other) {
    List<String> union(List<String> a, List<String> b) {
      final seen = <String>{};
      return [
        for (final s in [...a, ...b])
          if (seen.add(s.toLowerCase())) s,
      ];
    }

    var merged = copyWith(
      typeMap: {...typeMap, ...other.typeMap},
      accountRoles: {...accountRoles, ...other.accountRoles},
      skipPatterns: union(skipPatterns, other.skipPatterns),
      myNames: union(myNames, other.myNames),
      extraKeywords: {
        for (final t in CategoryType.values)
          if ((extraKeywords[t] ?? const []).isNotEmpty ||
              (other.extraKeywords[t] ?? const []).isNotEmpty)
            t: union(extraKeywords[t] ?? const [], other.extraKeywords[t] ?? const []),
      },
      countOwnerTransfers: other.countOwnerTransfers,
      fallbackCategoryId: other.fallbackCategoryId,
    );
    for (final r in other.payeeRules) {
      merged = merged.withPayeeRule(r.payee, r.categoryId);
    }
    for (final r in other.payeeLoanRules) {
      merged = merged.withPayeeLoan(r.payee, r.loanId);
    }
    return merged;
  }
}
