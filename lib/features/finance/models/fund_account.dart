import 'dart:convert';

/// Where owner-fund money was received or paid: Cash (the petty cash float) or
/// a named bank account.
///
/// Cash is built in. It is never stored, so it can never be missing, doubled or
/// renamed by a restore. Only bank accounts are stored, one JSON text record
/// each in the accounts box (no Hive adapter, no typeId).
class AccountKind {
  AccountKind._();

  static const String cash = 'cash';
  static const String bank = 'bank';

  static String label(String k) => k == cash ? 'Cash' : 'Bank account';
}

class FundAccount {
  /// The fixed id of the built-in Cash account.
  static const String cashId = 'cash';

  /// Ids of stored bank accounts start with this.
  static const String idPrefix = 'acct_';

  /// What the built-in Cash account is called on screen.
  static const String cashName = 'Cash (petty cash)';

  final String id;
  final String name;
  final String kind;
  final bool active;
  final DateTime createdAt;

  /// Optional, for example the bank or the last four digits. Never a full
  /// account number.
  final String note;

  const FundAccount({
    required this.id,
    required this.name,
    required this.kind,
    required this.active,
    required this.createdAt,
    this.note = '',
  });

  /// The built-in Cash account. Always active.
  static final FundAccount cash = FundAccount(
    id: cashId,
    name: cashName,
    kind: AccountKind.cash,
    active: true,
    createdAt: DateTime.utc(2000),
  );

  bool get isCash => kind == AccountKind.cash;

  FundAccount copyWith({String? name, String? note, bool? active}) =>
      FundAccount(
        id: id,
        name: name ?? this.name,
        kind: kind,
        active: active ?? this.active,
        createdAt: createdAt,
        note: note ?? this.note,
      );

  String toJsonString() => jsonEncode({
        'id': id,
        'name': name,
        'kind': kind,
        'active': active,
        'createdAt': createdAt.toIso8601String(),
        if (note.isNotEmpty) 'note': note,
      });

  /// Reads a stored bank account. Returns null for anything that is not one,
  /// so a damaged record is skipped instead of stopping a screen. The built-in
  /// Cash id is never accepted from storage.
  static FundAccount? tryParse(Object? stored) {
    if (stored is! String) return null;
    try {
      final j = jsonDecode(stored);
      if (j is! Map) return null;
      final id = j['id'];
      final name = j['name'];
      final created = DateTime.tryParse('${j['createdAt']}');
      if (id is! String || !id.startsWith(idPrefix)) return null;
      if (name is! String || name.trim().isEmpty) return null;
      if (j['kind'] != AccountKind.bank) return null;
      if (created == null) return null;
      return FundAccount(
        id: id,
        name: name,
        kind: AccountKind.bank,
        active: j['active'] != false,
        createdAt: created,
        note: j['note'] is String ? j['note'] as String : '',
      );
    } catch (_) {
      return null;
    }
  }
}
