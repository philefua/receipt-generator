import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:receipt_generator/features/finance/business_profile_repository.dart';
import 'package:receipt_generator/features/finance/finance_boxes.dart';
import 'package:receipt_generator/features/finance/models/loan.dart';
import 'package:receipt_generator/features/finance/models/business_profile.dart';
import 'package:receipt_generator/features/finance/models/owner_person.dart';
import 'package:receipt_generator/features/finance/owners_repository.dart';

void main() {
  late Directory dir;
  final profiles = BusinessProfileRepository.instance;
  final owners = OwnersRepository.instance;
  final clock = DateTime(2026, 12, 6, 10);
  final start = DateTime(2026, 7, 1);

  Future<void> setType(String type) async {
    final err = await profiles.save(
      type: type,
      effectiveDate: start,
      yearEndDay: 31,
      yearEndMonth: 12,
      now: clock,
    );
    expect(err, isNull);
  }

  Future<String> addLimited(String name, int shares) async {
    final r = await owners.addPerson(
      name: name,
      roles: [OwnerRole.director, OwnerRole.shareholder],
      now: clock,
    );
    expect(r.ok, isTrue, reason: r.error);
    final err = await owners.setHolding(r.id!,
        shares: shares, nominalMinor: 100, date: start);
    expect(err, isNull);
    return r.id!;
  }

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('owners_register_test_');
    Hive.init(dir.path);
    FinanceBoxes.registerAdapters();
    await FinanceBoxes.openAll();
    OwnersRepository.referenceCheck = (_) => false;
  });

  tearDown(() async {
    OwnersRepository.referenceCheck = (_) => false;
    await Hive.close();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  test('nobody can be added until the business type is saved', () async {
    final r = await owners.addPerson(name: 'Someone');
    expect(r.ok, isFalse);
  });

  test('limited company: two directors and shareholders, 700,000 and 300,000',
      () async {
    await setType(BusinessType.limited);
    final a = await addLimited('Director One', 700000);
    final b = await addLimited('Director Two', 300000);
    final day = DateTime(2026, 12, 6);
    expect(owners.byId(a)!.sharesAt(day), 700000);
    expect(owners.byId(b)!.sharesAt(day), 300000);
    expect(owners.issuedShares(asOf: day), 1000000);
    // 1,000,000 shares at a nominal value of 1 naira = 100,000,000 kobo.
    expect(owners.shareCapitalMinor(asOf: day), 100000000);
  });

  test('a limited company person needs at least one role', () async {
    await setType(BusinessType.limited);
    final r = await owners.addPerson(name: 'No Role', roles: const []);
    expect(r.ok, isFalse);
  });

  test('a share transfer changes holdings only and posts nothing', () async {
    await setType(BusinessType.limited);
    final a = await addLimited('Director One', 700000);
    final b = await addLimited('Director Two', 300000);
    final petty = Hive.box<dynamic>(FinanceBoxes.pettyCashBox).length;
    final loans = Hive.box<Loan>(FinanceBoxes.loansBox).length;

    final err = await owners.transferShares(
        fromId: a, toId: b, shares: 100000, date: DateTime(2026, 9, 1));
    expect(err, isNull);

    final day = DateTime(2026, 12, 6);
    expect(owners.byId(a)!.sharesAt(day), 600000);
    expect(owners.byId(b)!.sharesAt(day), 400000);
    expect(owners.issuedShares(asOf: day), 1000000);
    // Before the transfer the old split still applies.
    expect(owners.byId(a)!.sharesAt(DateTime(2026, 8, 1)), 700000);
    expect(Hive.box<dynamic>(FinanceBoxes.pettyCashBox).length, petty);
    expect(Hive.box<Loan>(FinanceBoxes.loansBox).length, loans);
  });

  test('a transfer of more shares than held is refused', () async {
    await setType(BusinessType.limited);
    final a = await addLimited('Director One', 700000);
    final b = await addLimited('Director Two', 300000);
    final err = await owners.transferShares(
        fromId: b, toId: a, shares: 300001, date: DateTime(2026, 9, 1));
    expect(err, isNotNull);
    expect(owners.issuedShares(asOf: DateTime(2026, 12, 6)), 1000000);
  });

  test('an inactive person still holds their shares', () async {
    await setType(BusinessType.limited);
    final a = await addLimited('Director One', 700000);
    await addLimited('Director Two', 300000);
    expect(await owners.setActive(a, false), isNull);
    expect(owners.byId(a)!.active, isFalse);
    expect(owners.issuedShares(asOf: DateTime(2026, 12, 6)), 1000000);
  });

  test('more people can be added later and roles can change', () async {
    await setType(BusinessType.limited);
    await addLimited('Director One', 700000);
    await addLimited('Director Two', 300000);
    final c = await owners.addPerson(
        name: 'Director Three', roles: [OwnerRole.director], now: clock);
    expect(c.ok, isTrue);
    expect(owners.all().length, 3);
    expect(
        await owners.updatePerson(c.id!,
            name: 'Director Three',
            roles: [OwnerRole.director, OwnerRole.shareholder]),
        isNull);
    expect(owners.byId(c.id!)!.hasRole(OwnerRole.shareholder), isTrue);
  });

  test('a duplicate name is refused', () async {
    await setType(BusinessType.limited);
    await addLimited('Director One', 700000);
    final r = await owners.addPerson(
        name: 'director one', roles: [OwnerRole.director]);
    expect(r.ok, isFalse);
  });

  test('a person with records cannot be deleted; one without can', () async {
    await setType(BusinessType.limited);
    final a = await addLimited('Director One', 700000);
    expect(await owners.deletePerson(a), isNotNull);
    expect(owners.byId(a), isNotNull);

    final c = await owners.addPerson(
        name: 'Added By Mistake', roles: [OwnerRole.director]);
    expect(await owners.deletePerson(c.id!), isNull);
    expect(owners.byId(c.id!), isNull);
  });

  test('a person referenced by a later record cannot be deleted', () async {
    await setType(BusinessType.limited);
    final c = await owners.addPerson(
        name: 'Referenced', roles: [OwnerRole.director]);
    OwnersRepository.referenceCheck = (id) => id == c.id;
    expect(await owners.deletePerson(c.id!), isNotNull);
    expect(owners.byId(c.id!), isNotNull);
  });

  test('sole proprietorship: one active owner only', () async {
    await setType(BusinessType.sole);
    final a = await owners.addPerson(name: 'The Owner');
    expect(a.ok, isTrue);
    expect(owners.byId(a.id!)!.roles, [OwnerRole.owner]);
    final b = await owners.addPerson(name: 'Second Owner');
    expect(b.ok, isFalse);
  });

  test('shareholdings are refused outside a limited company', () async {
    await setType(BusinessType.sole);
    final a = await owners.addPerson(name: 'The Owner');
    final err = await owners.setHolding(a.id!,
        shares: 10, nominalMinor: 100, date: start);
    expect(err, isNotNull);
  });

  test('partnership: profit shares must total 100', () async {
    await setType(BusinessType.partnership);
    final a = await owners.addPerson(name: 'Partner One');
    final b = await owners.addPerson(name: 'Partner Two');
    expect(owners.byId(a.id!)!.roles, [OwnerRole.partner]);

    expect(
        await owners.setProfitShares({a.id!: 6000, b.id!: 3000}, date: start),
        isNotNull);
    expect(owners.profitShareProblem(asOf: DateTime(2026, 12, 6)), isNotNull);

    expect(
        await owners.setProfitShares({a.id!: 6000, b.id!: 4000}, date: start),
        isNull);
    expect(owners.profitShareProblem(asOf: DateTime(2026, 12, 6)), isNull);
    expect(owners.byId(a.id!)!.profitShareBpAt(DateTime(2026, 12, 6)), 6000);
  });

  test('partnership: every active partner must be listed', () async {
    await setType(BusinessType.partnership);
    final a = await owners.addPerson(name: 'Partner One');
    await owners.addPerson(name: 'Partner Two');
    expect(await owners.setProfitShares({a.id!: 10000}, date: start), isNotNull);
  });

  test('partnership: one partner alone is flagged', () async {
    await setType(BusinessType.partnership);
    await owners.addPerson(name: 'Partner One');
    expect(owners.profitShareProblem(asOf: DateTime(2026, 12, 6)), isNotNull);
  });

  test('the profit share problem is not raised for other types', () async {
    await setType(BusinessType.limited);
    expect(owners.profitShareProblem(), isNull);
  });
}
