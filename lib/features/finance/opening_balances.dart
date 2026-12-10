import 'dart:convert';

import 'package:hive/hive.dart';

import 'finance_boxes.dart';

/// Opening balances. Amounts are whole kobo, keyed by line.
class OpeningBalances {
  static const cash = 'cash', stock = 'stock', fixedAssets = 'fixed_assets';
  static const receivables = 'receivables', payables = 'payables';
  static const loans = 'loans', capital = 'capital', retained = 'retained';
  static const bankPrefix = 'bank:';

  final DateTime date;
  final Map<String, int> kobo;
  final String voidReason;

  const OpeningBalances(this.date, this.kobo, {this.voidReason = ''});

  static bool isAsset(String k) =>
      k == cash || k == stock || k == fixedAssets || k == receivables ||
      k.startsWith(bankPrefix);

  int get assets => kobo.entries
      .where((e) => isAsset(e.key))
      .fold(0, (t, e) => t + e.value);

  int get liabilitiesAndEquity => kobo.entries
      .where((e) => !isAsset(e.key))
      .fold(0, (t, e) => t + e.value);

  /// Assets less liabilities and equity. Never filled in automatically.
  int get difference => assets - liabilitiesAndEquity;

  /// Reads "1,250.50" as kobo. Blank is zero; bad text is null.
  static int? parse(String text) {
    final t = text.replaceAll(',', '').trim();
    if (t.isEmpty) return 0;
    if (!RegExp(r'^-?\d{1,13}(\.\d{1,2})?$').hasMatch(t)) return null;
    return (double.parse(t) * 100).round();
  }

  String encode() => jsonEncode({
        'date': date.toIso8601String(),
        'kobo': kobo,
        'voidReason': voidReason,
      });

  static OpeningBalances? decode(Object? v) {
    try {
      final m = jsonDecode(v as String) as Map<String, dynamic>;
      return OpeningBalances(DateTime.parse(m['date'] as String),
          Map<String, int>.from(m['kobo'] as Map),
          voidReason: m['voidReason'] as String? ?? '');
    } catch (_) {
      return null;
    }
  }
}

/// A draft may be unbalanced. A confirmed set must balance, is never edited,
/// and is replaced only after being voided with a reason.
class OpeningBalancesRepository {
  OpeningBalancesRepository._();
  static final instance = OpeningBalancesRepository._();

  Box<dynamic>? get box => Hive.isBoxOpen(FinanceBoxes.openingBalancesBox)
      ? Hive.box<dynamic>(FinanceBoxes.openingBalancesBox)
      : null;

  OpeningBalances? get draft => OpeningBalances.decode(box?.get('draft'));
  OpeningBalances? get confirmed =>
      OpeningBalances.decode(box?.get('confirmed'));

  Future<String?> save(OpeningBalances v, {bool confirm = false}) async {
    final b = box;
    if (b == null) return 'Opening balances are not available.';
    if (confirmed != null) return 'Void the confirmed balances first.';
    if (v.kobo.entries
        .any((e) => e.value < 0 && e.key != OpeningBalances.retained)) {
      return 'Only retained earnings can be negative.';
    }
    await b.put('draft', v.encode());
    if (!confirm) return null;
    if (v.assets == 0 && v.liabilitiesAndEquity == 0) {
      return 'Enter at least one amount.';
    }
    if (v.difference != 0) return 'The balances do not agree yet.';
    await b.put('confirmed', v.encode());
    return null;
  }

  Future<String?> voidConfirmed(String reason) async {
    final b = box;
    final v = confirmed;
    if (b == null || v == null) return 'There is nothing to void.';
    if (reason.trim().isEmpty) return 'Enter a reason.';
    await b.put('void_${DateTime.now().microsecondsSinceEpoch}',
        OpeningBalances(v.date, v.kobo, voidReason: reason.trim()).encode());
    await b.delete('confirmed');
    return null;
  }
}
