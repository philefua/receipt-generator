import 'dart:convert';

/// How the debit and credit amounts are written.
enum AmountSign {
  /// Money Out holds negative numbers ("-5,000.00"), Money In positive.
  debitNegative,

  /// Debit and credit are separate columns of positive numbers.
  separateColumns,
}

/// How a fee row is tied to the transfer it belongs to (used by I-2).
enum FeeLinkStrategy { none, reference, adjacency }

class BankColumns {
  /// Header text of each column, as printed on the statement.
  final String date;
  final String description;
  final String? debit;
  final String? credit;
  final String? balance;
  final String? id;

  const BankColumns({
    required this.date,
    required this.description,
    this.debit,
    this.credit,
    this.balance,
    this.id,
  });
}

class FeeLinkRule {
  final FeeLinkStrategy strategy;

  /// Adjacency only: how long after the transfer a fee row may appear.
  final int maxSeconds;

  /// Reference only: pattern for the reference that ties the rows together.
  final String? refRegex;

  /// Row labels that identify fee rows.
  final List<String> feeLabels;

  const FeeLinkRule({
    this.strategy = FeeLinkStrategy.none,
    this.maxSeconds = 60,
    this.refRegex,
    this.feeLabels = const [],
  });
}

/// A bank statement layout, loaded from a JSON asset. Adding a bank means
/// adding a profile file, not code.
class BankProfile {
  static const int supportedSchemaVersion = 1;

  final String id;
  final int schemaVersion;

  /// Header names that must all be present for this profile to match
  /// (compared case-insensitively, trimmed).
  final List<String> detectHeaders;

  final String dateFormat;
  final BankColumns columns;
  final AmountSign amountSign;
  final bool hasBalance;
  final List<String> ignoreColumns;

  /// Labels of the account details printed above the table, by field:
  /// customerName, accountNumber, currency, startDate, endDate, opening,
  /// closing.
  final Map<String, String> metadata;

  /// Labels of the totals printed below the table, by field:
  /// totalDebit, totalCredit, debitCount, creditCount.
  final Map<String, String> footer;

  final FeeLinkRule feeLink;

  /// Text in front of the payee name in the description ("Send to "), if any.
  final String? counterpartyPrefix;

  const BankProfile({
    required this.id,
    required this.schemaVersion,
    required this.detectHeaders,
    required this.dateFormat,
    required this.columns,
    required this.amountSign,
    required this.hasBalance,
    this.ignoreColumns = const [],
    this.metadata = const {},
    this.footer = const {},
    this.feeLink = const FeeLinkRule(),
    this.counterpartyPrefix,
  });

  factory BankProfile.fromJsonString(String source) {
    final Object? decoded;
    try {
      decoded = jsonDecode(source);
    } on FormatException catch (e) {
      throw FormatException('Profile is not valid JSON: ${e.message}');
    }
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Profile must be a JSON object.');
    }
    return BankProfile.fromJson(decoded);
  }

  factory BankProfile.fromJson(Map<String, dynamic> json) {
    final id = _string(json, 'id');
    final version = json['schemaVersion'];
    if (version is! int) {
      throw FormatException('Profile "$id": schemaVersion is missing.');
    }
    if (version > supportedSchemaVersion) {
      throw FormatException(
          'Profile "$id" needs a newer version of the app (schema $version).');
    }

    final detect = json['detect'];
    final headers = detect is Map ? detect['headers'] : null;
    if (headers is! List || headers.isEmpty) {
      throw FormatException('Profile "$id": detect.headers is missing.');
    }

    final cols = json['columns'];
    if (cols is! Map) {
      throw FormatException('Profile "$id": columns is missing.');
    }
    String? opt(String k) {
      final v = cols[k];
      return v is String && v.trim().isNotEmpty ? v : null;
    }

    final date = opt('date');
    final description = opt('description');
    if (date == null || description == null) {
      throw FormatException(
          'Profile "$id": columns.date and columns.description are required.');
    }
    final debit = opt('debit');
    final credit = opt('credit');
    if (debit == null && credit == null) {
      throw FormatException(
          'Profile "$id": at least one of columns.debit / columns.credit is required.');
    }

    final signText = json['amountSign'];
    final sign = AmountSign.values.where((s) => s.name == signText);
    if (sign.isEmpty) {
      throw FormatException('Profile "$id": amountSign "$signText" is unknown.');
    }

    final fee = json['feeLink'];
    var feeRule = const FeeLinkRule();
    if (fee is Map) {
      final strategyName = fee['strategy'];
      final strategy = FeeLinkStrategy.values.where((s) => s.name == strategyName);
      if (strategy.isEmpty) {
        throw FormatException(
            'Profile "$id": feeLink.strategy "$strategyName" is unknown.');
      }
      final regex = fee['refRegex'];
      if (regex is String) {
        try {
          RegExp(regex);
        } on FormatException {
          throw FormatException('Profile "$id": feeLink.refRegex is not valid.');
        }
      }
      feeRule = FeeLinkRule(
        strategy: strategy.first,
        maxSeconds: fee['maxSeconds'] is int ? fee['maxSeconds'] as int : 60,
        refRegex: regex is String ? regex : null,
        feeLabels: [
          if (fee['feeLabels'] is List)
            for (final l in fee['feeLabels'] as List) l.toString(),
        ],
      );
    }

    final cp = json['counterparty'];

    return BankProfile(
      id: id,
      schemaVersion: version,
      detectHeaders: [for (final h in headers) h.toString()],
      dateFormat: _string(json, 'dateFormat'),
      columns: BankColumns(
        date: date,
        description: description,
        debit: debit,
        credit: credit,
        balance: opt('balance'),
        id: opt('id'),
      ),
      amountSign: sign.first,
      hasBalance: json['hasBalance'] == true,
      ignoreColumns: [
        if (json['ignoreColumns'] is List)
          for (final c in json['ignoreColumns'] as List) c.toString(),
      ],
      metadata: _stringMap(json['metadata']),
      footer: _stringMap(json['footer']),
      feeLink: feeRule,
      counterpartyPrefix:
          cp is Map && cp['prefix'] is String ? cp['prefix'] as String : null,
    );
  }

  static String _string(Map<String, dynamic> json, String key) {
    final v = json[key];
    if (v is String && v.trim().isNotEmpty) return v;
    throw FormatException('Profile field "$key" is missing.');
  }

  static Map<String, String> _stringMap(Object? v) {
    if (v is! Map) return const {};
    return {for (final e in v.entries) e.key.toString(): e.value.toString()};
  }
}
