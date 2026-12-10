import 'dart:convert';

import 'date_text.dart';

class OwnerRole {
  OwnerRole._();

  static const String owner = 'owner';
  static const String partner = 'partner';
  static const String director = 'director';
  static const String shareholder = 'shareholder';

  /// Roles a limited-company person can have (one person may have both).
  static const List<String> limitedRoles = [director, shareholder];

  static String label(String r) {
    switch (r) {
      case owner:
        return 'Owner';
      case partner:
        return 'Partner';
      case director:
        return 'Director';
      case shareholder:
        return 'Shareholder';
      default:
        return r;
    }
  }
}

/// Shares held from [date] onwards (until a later entry).
class ShareHolding {
  final DateTime date;
  final int shares;

  /// Nominal value per share in minor units (1 naira = 100).
  final int nominalMinor;

  const ShareHolding({
    required this.date,
    required this.shares,
    required this.nominalMinor,
  });

  Map<String, dynamic> toMap() => {
        'date': ymd(date),
        'shares': shares,
        'nominalMinor': nominalMinor,
      };

  static ShareHolding? fromMap(Object? m) {
    if (m is! Map) return null;
    final d = parseYmd(m['date']);
    final s = m['shares'];
    final n = m['nominalMinor'];
    if (d == null || s is! int || s < 0 || n is! int || n <= 0) return null;
    return ShareHolding(date: d, shares: s, nominalMinor: n);
  }
}

/// A partner's profit share from [date] onwards, in basis points
/// (10000 = 100%).
class ProfitShareEntry {
  final DateTime date;
  final int basisPoints;

  const ProfitShareEntry({required this.date, required this.basisPoints});

  Map<String, dynamic> toMap() => {'date': ymd(date), 'bp': basisPoints};

  static ProfitShareEntry? fromMap(Object? m) {
    if (m is! Map) return null;
    final d = parseYmd(m['date']);
    final bp = m['bp'];
    if (d == null || bp is! int || bp < 0 || bp > 10000) return null;
    return ProfitShareEntry(date: d, basisPoints: bp);
  }
}

/// An owner, partner, director or shareholder. One JSON text record per person
/// in the owners box. A person is made inactive, never deleted once records
/// exist.
class OwnerPerson {
  final String id;
  final String name;
  final List<String> roles;
  final bool active;
  final DateTime createdAt;

  /// Oldest first.
  final List<ShareHolding> holdings;
  final List<ProfitShareEntry> profitShares;

  const OwnerPerson({
    required this.id,
    required this.name,
    required this.roles,
    required this.active,
    required this.createdAt,
    this.holdings = const [],
    this.profitShares = const [],
  });

  OwnerPerson copyWith({
    String? name,
    List<String>? roles,
    bool? active,
    List<ShareHolding>? holdings,
    List<ProfitShareEntry>? profitShares,
  }) =>
      OwnerPerson(
        id: id,
        name: name ?? this.name,
        roles: roles ?? this.roles,
        active: active ?? this.active,
        createdAt: createdAt,
        holdings: holdings ?? this.holdings,
        profitShares: profitShares ?? this.profitShares,
      );

  bool hasRole(String r) => roles.contains(r);

  /// True once the person has a share or profit-share history.
  bool get hasHistory => holdings.isNotEmpty || profitShares.isNotEmpty;

  ShareHolding? holdingAt(DateTime d) {
    final day = onlyDate(d);
    ShareHolding? found;
    for (final h in holdings) {
      if (!h.date.isAfter(day)) found = h;
    }
    return found;
  }

  int sharesAt(DateTime d) => holdingAt(d)?.shares ?? 0;

  int nominalMinorAt(DateTime d) => holdingAt(d)?.nominalMinor ?? 0;

  /// Shares after the latest entry, whatever its date.
  int get currentShares => holdings.isEmpty ? 0 : holdings.last.shares;

  DateTime? get lastHoldingDate => holdings.isEmpty ? null : holdings.last.date;

  int profitShareBpAt(DateTime d) {
    final day = onlyDate(d);
    var bp = 0;
    for (final p in profitShares) {
      if (!p.date.isAfter(day)) bp = p.basisPoints;
    }
    return bp;
  }

  DateTime? get lastProfitShareDate =>
      profitShares.isEmpty ? null : profitShares.last.date;

  String toJsonString() => jsonEncode({
        'id': id,
        'name': name,
        'roles': roles,
        'active': active,
        'createdAt': createdAt.toIso8601String(),
        'holdings': [for (final h in holdings) h.toMap()],
        'profitShares': [for (final p in profitShares) p.toMap()],
      });

  /// Reads a stored person. Returns null for anything that is not one, so a
  /// damaged record is skipped instead of stopping a screen.
  static OwnerPerson? tryParse(Object? stored) {
    if (stored is! String) return null;
    try {
      final j = jsonDecode(stored);
      if (j is! Map) return null;
      final id = j['id'];
      final name = j['name'];
      final created = DateTime.tryParse('${j['createdAt']}');
      final rawRoles = j['roles'];
      if (id is! String || id.isEmpty) return null;
      if (name is! String || name.trim().isEmpty) return null;
      if (created == null || rawRoles is! List) return null;
      final roles = <String>[];
      for (final r in rawRoles) {
        if (r is! String) return null;
        roles.add(r);
      }
      final holdings = <ShareHolding>[];
      final rawHoldings = j['holdings'];
      if (rawHoldings is List) {
        for (final h in rawHoldings) {
          final x = ShareHolding.fromMap(h);
          if (x == null) return null;
          holdings.add(x);
        }
      }
      final shares = <ProfitShareEntry>[];
      final rawShares = j['profitShares'];
      if (rawShares is List) {
        for (final p in rawShares) {
          final x = ProfitShareEntry.fromMap(p);
          if (x == null) return null;
          shares.add(x);
        }
      }
      holdings.sort((a, b) => a.date.compareTo(b.date));
      shares.sort((a, b) => a.date.compareTo(b.date));
      return OwnerPerson(
        id: id,
        name: name,
        roles: roles,
        active: j['active'] != false,
        createdAt: created,
        holdings: holdings,
        profitShares: shares,
      );
    } catch (_) {
      return null;
    }
  }
}
