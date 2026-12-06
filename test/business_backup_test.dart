import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:receipt_generator/features/finance/backup_service.dart';
import 'package:receipt_generator/features/finance/business_profile_repository.dart';
import 'package:receipt_generator/features/finance/finance_boxes.dart';
import 'package:receipt_generator/features/finance/models/business_profile.dart';
import 'package:receipt_generator/features/finance/models/owner_person.dart';
import 'package:receipt_generator/features/finance/owners_repository.dart';

void main() {
  late Directory dir;
  final profiles = BusinessProfileRepository.instance;
  final owners = OwnersRepository.instance;
  final clock = DateTime(2026, 12, 6, 10);

  Future<void> openNewBoxes() async {
    await Hive.openBox<dynamic>(FinanceBoxes.businessProfileBox);
    await Hive.openBox<dynamic>(FinanceBoxes.ownersBox);
  }

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('business_backup_test_');
    BackupService.directoryOverride = dir;
    Hive.init(dir.path);
  });

  tearDown(() async {
    await Hive.close();
    BackupService.directoryOverride = null;
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  test('backup then restore keeps the type, people and holdings', () async {
    await openNewBoxes();
    expect(
        await profiles.save(
            type: BusinessType.limited,
            effectiveDate: DateTime(2026, 7, 1),
            yearEndDay: 31,
            yearEndMonth: 12,
            now: clock),
        isNull);
    final a = await owners.addPerson(
        name: 'Director One',
        roles: [OwnerRole.director, OwnerRole.shareholder],
        now: clock);
    expect(
        await owners.setHolding(a.id!,
            shares: 700000, nominalMinor: 100, date: DateTime(2026, 7, 1)),
        isNull);

    final backup = await BackupService.createBackup();
    expect(backup.counts[FinanceBoxes.businessProfileBox], 1);
    expect(backup.counts[FinanceBoxes.ownersBox], 1);

    // Things change after the backup was made.
    await owners.addPerson(
        name: 'Director Two', roles: [OwnerRole.director], now: clock);

    await BackupService.prepareRestore(backup.file);
    await BackupService.commitRestore();
    await Hive.close();
    await BackupService.applyPendingRestore();
    await openNewBoxes();

    expect(profiles.profile.type, BusinessType.limited);
    expect(profiles.profile.financialYearStartMonth, 1);
    expect(owners.all().length, 1);
    expect(owners.all().first.name, 'Director One');
    expect(owners.issuedShares(asOf: DateTime(2026, 12, 6)), 700000);
  });

  test('restoring an older backup leaves Not set and an empty register',
      () async {
    // A backup made before these boxes held anything.
    final receipts = await Hive.openBox<dynamic>('receipts_box');
    await receipts.add('R1');
    final backup = await BackupService.createBackup();

    await openNewBoxes();
    await profiles.save(
        type: BusinessType.sole,
        effectiveDate: DateTime(2026, 7, 1),
        yearEndDay: 31,
        yearEndMonth: 12,
        now: clock);
    await owners.addPerson(name: 'The Owner', now: clock);

    await BackupService.prepareRestore(backup.file);
    await BackupService.commitRestore();
    await Hive.close();
    await BackupService.applyPendingRestore();
    await openNewBoxes();

    expect(profiles.isTypeSet, isFalse);
    expect(profiles.profile.type, BusinessType.unset);
    expect(owners.all(), isEmpty);
  });
}
