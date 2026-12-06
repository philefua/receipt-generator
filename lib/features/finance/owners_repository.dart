import 'package:hive/hive.dart';

import 'business_profile_repository.dart';
import 'finance_boxes.dart';
import 'models/business_profile.dart';
import 'models/date_text.dart';
import 'models/owner_person.dart';

/// The outcome of [OwnersRepository.addPerson].
class PersonSaveResult {
  final String? error;
  final String? id;

  const PersonSaveResult.failed(String message)
      : error = message,
        id = null;

  const PersonSaveResult.saved(this.id) : error = null;

  bool get ok => error == null;
}

/// Reads and writes the people register (owner, partners, directors and
/// shareholders). One JSON text record per person in the owners box.
///
/// Rules enforced here, not only in the screens:
///  - the business type must be saved first; roles follow the type
///  - a sole proprietorship has one active owner
///  - shareholdings and profit shares carry an effective date and keep their
///    history; a share transfer changes holdings only and posts nothing
///  - issued shares are the sum of all holdings (inactive people included)
///  - a person with records is made inactive, never deleted
class OwnersRepository {
  OwnersRepository._();
  static final OwnersRepository instance = OwnersRepository._();

  static const String idPrefix = 'own_';
  static const int maxNameLength = 100;
  static const int maxShares = 1000000000000;

  /// Later phases point this at "does any transaction use this person?".
  static bool Function(String personId) referenceCheck = (_) => false;

  Box<dynamic>? get box {
    try {
      return Hive.isBoxOpen(FinanceBoxes.ownersBox)
          ? Hive.box<dynamic>(FinanceBoxes.ownersBox)
          : null;
    } catch (_) {
      return null;
    }
  }

  bool get isReady => box != null;

  static const String _unavailable =
      'The people register is not available on this device.';

  // ---- reading ---------------------------------------------------------------

  List<OwnerPerson> all() {
    final b = box;
    if (b == null) return const [];
    final list = <OwnerPerson>[];
    try {
      for (final v in b.values) {
        final p = OwnerPerson.tryParse(v);
        if (p != null) list.add(p);
      }
    } catch (_) {
      return const [];
    }
    list.sort((a, c) {
      final d = a.createdAt.compareTo(c.createdAt);
      return d != 0 ? d : a.id.compareTo(c.id);
    });
    return list;
  }

  OwnerPerson? byId(String id) {
    try {
      return OwnerPerson.tryParse(box?.get(id));
    } catch (_) {
      return null;
    }
  }

  List<OwnerPerson> active() => [for (final p in all()) if (p.active) p];

  /// Shares in issue on [asOf] (today when null): the sum of all holdings.
  int issuedShares({DateTime? asOf}) {
    final day = asOf ?? DateTime.now();
    var total = 0;
    for (final p in all()) {
      total += p.sharesAt(day);
    }
    return total;
  }

  /// Share capital in minor units on [asOf]: shares x nominal value.
  int shareCapitalMinor({DateTime? asOf}) {
    final day = asOf ?? DateTime.now();
    var total = 0;
    for (final p in all()) {
      total += p.sharesAt(day) * p.nominalMinorAt(day);
    }
    return total;
  }

  /// What is wrong with the partners' profit shares on [asOf], or null.
  /// Only applies to a partnership.
  String? profitShareProblem({DateTime? asOf}) {
    if (BusinessProfileRepository.instance.profile.type !=
        BusinessType.partnership) {
      return null;
    }
    final day = asOf ?? DateTime.now();
    final partners = [
      for (final p in active())
        if (p.hasRole(OwnerRole.partner)) p,
    ];
    if (partners.length < 2) return 'A partnership needs at least two partners.';
    var total = 0;
    for (final p in partners) {
      total += p.profitShareBpAt(day);
    }
    if (total != 10000) {
      return 'Profit shares must total 100%. They add up to '
          '${(total / 100).toStringAsFixed(2)}%.';
    }
    return null;
  }

  // ---- roles and names -------------------------------------------------------

  static List<String> normalRoles(String type, List<String> roles) {
    if (type == BusinessType.sole) return const [OwnerRole.owner];
    if (type == BusinessType.partnership) return const [OwnerRole.partner];
    return [
      for (final r in OwnerRole.limitedRoles)
        if (roles.contains(r)) r,
    ];
  }

  static String? rolesProblem(String type, List<String> roles) {
    if (type != BusinessType.limited) return null;
    for (final r in roles) {
      if (!OwnerRole.limitedRoles.contains(r)) return 'Unknown role: $r.';
    }
    if (normalRoles(type, roles).isEmpty) {
      return 'Choose at least one role: Director or Shareholder.';
    }
    return null;
  }

  String? _nameProblem(String name, String? exceptId) {
    if (name.isEmpty) return 'Enter a name.';
    if (name.length > maxNameLength) {
      return 'The name is too long (at most $maxNameLength characters).';
    }
    for (final p in all()) {
      if (p.id != exceptId && p.name.toLowerCase() == name.toLowerCase()) {
        return 'Someone with this name is already in the register.';
      }
    }
    return null;
  }

  // ---- people ----------------------------------------------------------------

  Future<PersonSaveResult> addPerson({
    required String name,
    List<String> roles = const [],
    DateTime? now,
  }) async {
    final b = box;
    if (b == null) return const PersonSaveResult.failed(_unavailable);
    final type = BusinessProfileRepository.instance.profile.type;
    if (!BusinessType.isValid(type)) {
      return const PersonSaveResult.failed(
          'Choose and save the business type first.');
    }
    final clean = name.trim();
    final nameErr = _nameProblem(clean, null);
    if (nameErr != null) return PersonSaveResult.failed(nameErr);
    final roleErr = rolesProblem(type, roles);
    if (roleErr != null) return PersonSaveResult.failed(roleErr);
    if (type == BusinessType.sole && active().isNotEmpty) {
      return const PersonSaveResult.failed(
          'A sole proprietorship has one owner. Make the current owner inactive first.');
    }
    final clock = now ?? DateTime.now();
    var stamp = clock.microsecondsSinceEpoch;
    while (b.containsKey('$idPrefix$stamp')) {
      stamp++;
    }
    final id = '$idPrefix$stamp';
    final person = OwnerPerson(
      id: id,
      name: clean,
      roles: normalRoles(type, roles),
      active: true,
      createdAt: clock,
    );
    try {
      await b.put(id, person.toJsonString());
    } catch (_) {
      return const PersonSaveResult.failed(
          'Could not save the person. Please try again.');
    }
    return PersonSaveResult.saved(id);
  }

  Future<String?> updatePerson(
    String id, {
    required String name,
    required List<String> roles,
  }) async {
    final b = box;
    if (b == null) return _unavailable;
    final p = byId(id);
    if (p == null) return 'That person could not be found.';
    final type = BusinessProfileRepository.instance.profile.type;
    final clean = name.trim();
    final nameErr = _nameProblem(clean, id);
    if (nameErr != null) return nameErr;
    final roleErr = rolesProblem(type, roles);
    if (roleErr != null) return roleErr;
    final newRoles = BusinessType.isValid(type) ? normalRoles(type, roles) : p.roles;
    if (type == BusinessType.limited &&
        !newRoles.contains(OwnerRole.shareholder) &&
        p.currentShares > 0) {
      return 'This person still holds shares. Transfer them first, or keep the Shareholder role.';
    }
    try {
      await b.put(id, p.copyWith(name: clean, roles: newRoles).toJsonString());
    } catch (_) {
      return 'Could not save the person. Please try again.';
    }
    return null;
  }

  Future<String?> setActive(String id, bool active) async {
    final b = box;
    if (b == null) return _unavailable;
    final p = byId(id);
    if (p == null) return 'That person could not be found.';
    if (p.active == active) return null;
    final type = BusinessProfileRepository.instance.profile.type;
    if (active && type == BusinessType.sole && this.active().isNotEmpty) {
      return 'A sole proprietorship has one owner. Make the current owner inactive first.';
    }
    try {
      await b.put(id, p.copyWith(active: active).toJsonString());
    } catch (_) {
      return 'Could not save the change. Please try again.';
    }
    return null;
  }

  /// Deletes a person who was added by mistake and has no records. Anyone with
  /// a share or profit-share history, or used by a later record, can only be
  /// made inactive.
  Future<String?> deletePerson(String id) async {
    final b = box;
    if (b == null) return _unavailable;
    final p = byId(id);
    if (p == null) return 'That person could not be found.';
    if (p.hasHistory || referenceCheck(id)) {
      return 'This person has records, so they cannot be deleted. Make them inactive instead.';
    }
    try {
      await b.delete(id);
    } catch (_) {
      return 'Could not delete the person. Please try again.';
    }
    return null;
  }

  // ---- shareholdings ---------------------------------------------------------

  static List<ShareHolding> _withHolding(
      List<ShareHolding> list, ShareHolding h) {
    final out = [
      for (final x in list)
        if (x.date != h.date) x,
      h,
    ];
    out.sort((a, c) => a.date.compareTo(c.date));
    return out;
  }

  /// Sets what the person holds from [date] (limited company only). A second
  /// entry on the same day replaces the first; an earlier day is refused.
  Future<String?> setHolding(
    String id, {
    required int shares,
    required int nominalMinor,
    required DateTime date,
  }) async {
    final b = box;
    if (b == null) return _unavailable;
    if (BusinessProfileRepository.instance.profile.type !=
        BusinessType.limited) {
      return 'Shareholdings apply to a limited company only.';
    }
    final p = byId(id);
    if (p == null) return 'That person could not be found.';
    if (shares < 0 || shares > maxShares) return 'Enter a valid number of shares.';
    if (nominalMinor <= 0) return 'The nominal value must be above zero.';
    if (shares > 0 && !p.hasRole(OwnerRole.shareholder)) {
      return 'Give this person the Shareholder role first.';
    }
    final day = onlyDate(date);
    final last = p.lastHoldingDate;
    if (last != null && day.isBefore(last)) {
      return 'There is already a holding from ${ymd(last)}. Use that date or a later one.';
    }
    final updated = p.copyWith(
      holdings: _withHolding(
          p.holdings, ShareHolding(date: day, shares: shares, nominalMinor: nominalMinor)),
    );
    try {
      await b.put(id, updated.toJsonString());
    } catch (_) {
      return 'Could not save the holding. Please try again.';
    }
    return null;
  }

  /// Moves shares from one person to another. Changes holdings only: no
  /// company cash and no posting.
  Future<String?> transferShares({
    required String fromId,
    required String toId,
    required int shares,
    required DateTime date,
  }) async {
    final b = box;
    if (b == null) return _unavailable;
    if (BusinessProfileRepository.instance.profile.type !=
        BusinessType.limited) {
      return 'Share transfers apply to a limited company only.';
    }
    if (fromId == toId) return 'Choose two different people.';
    final from = byId(fromId);
    final to = byId(toId);
    if (from == null || to == null) return 'That person could not be found.';
    if (shares <= 0 || shares > maxShares) return 'Enter a number of shares above zero.';
    final day = onlyDate(date);
    for (final p in [from, to]) {
      final last = p.lastHoldingDate;
      if (last != null && day.isBefore(last)) {
        return '${p.name} has a holding from ${ymd(last)}. Use that date or a later one.';
      }
    }
    if (from.sharesAt(day) < shares) {
      return '${from.name} does not hold that many shares on that date.';
    }
    if (!to.hasRole(OwnerRole.shareholder)) {
      return '${to.name} needs the Shareholder role first.';
    }
    final nominal = from.nominalMinorAt(day);
    final toNominal = to.nominalMinorAt(day) > 0 ? to.nominalMinorAt(day) : nominal;
    final newFrom = from.copyWith(
      holdings: _withHolding(from.holdings,
          ShareHolding(date: day, shares: from.sharesAt(day) - shares, nominalMinor: nominal)),
    );
    final newTo = to.copyWith(
      holdings: _withHolding(to.holdings,
          ShareHolding(date: day, shares: to.sharesAt(day) + shares, nominalMinor: toNominal)),
    );
    try {
      await b.putAll({
        fromId: newFrom.toJsonString(),
        toId: newTo.toJsonString(),
      });
    } catch (_) {
      return 'Could not save the transfer. Nothing was changed.';
    }
    return null;
  }

  // ---- partners' profit shares -----------------------------------------------

  /// Sets every active partner's profit share from [date], in basis points
  /// (10000 = 100%). All active partners must be listed and the total must be
  /// exactly 100%.
  Future<String?> setProfitShares(
    Map<String, int> basisPoints, {
    required DateTime date,
  }) async {
    final b = box;
    if (b == null) return _unavailable;
    if (BusinessProfileRepository.instance.profile.type !=
        BusinessType.partnership) {
      return 'Profit shares apply to a partnership only.';
    }
    final partners = [
      for (final p in active())
        if (p.hasRole(OwnerRole.partner)) p,
    ];
    if (partners.length < 2) return 'A partnership needs at least two partners.';
    final ids = {for (final p in partners) p.id};
    if (basisPoints.length != ids.length || !ids.containsAll(basisPoints.keys)) {
      return 'Enter a profit share for every active partner.';
    }
    var total = 0;
    for (final bp in basisPoints.values) {
      if (bp < 0 || bp > 10000) return 'Each profit share must be between 0% and 100%.';
      total += bp;
    }
    if (total != 10000) {
      return 'Profit shares must total 100%. They add up to '
          '${(total / 100).toStringAsFixed(2)}%.';
    }
    final day = onlyDate(date);
    for (final p in partners) {
      final last = p.lastProfitShareDate;
      if (last != null && day.isBefore(last)) {
        return '${p.name} has a profit share from ${ymd(last)}. Use that date or a later one.';
      }
    }
    final records = <String, String>{};
    for (final p in partners) {
      final entry = ProfitShareEntry(date: day, basisPoints: basisPoints[p.id]!);
      final list = [
        for (final x in p.profitShares)
          if (x.date != day) x,
        entry,
      ]..sort((a, c) => a.date.compareTo(c.date));
      records[p.id] = p.copyWith(profitShares: list).toJsonString();
    }
    try {
      await b.putAll(records);
    } catch (_) {
      return 'Could not save the profit shares. Nothing was changed.';
    }
    return null;
  }
}
