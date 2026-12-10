import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:receipt_generator/features/finance/backup_service.dart';
import 'package:receipt_generator/features/finance/business_profile_repository.dart';
import 'package:receipt_generator/features/finance/finance_boxes.dart';
import 'package:receipt_generator/features/finance/finance_repository.dart';
import 'package:receipt_generator/features/finance/models/business_profile.dart';

void main() {
  late Directory dir;
  final profiles = BusinessProfileRepository.instance;
  final clock = DateTime(2026, 12, 6, 10);

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('business_profile_test_');
    Hive.init(dir.path);
    FinanceBoxes.registerAdapters();
    await FinanceBoxes.openAll();
    BusinessProfileRepository.ownerFundRecordsExist = () => false;
  });

  tearDown(() async {
    BusinessProfileRepository.ownerFundRecordsExist = () => false;
    await Hive.close();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  test('the new boxes are opened and go into every backup', () {
    expect(profiles.isReady, isTrue);
    expect(FinanceBoxes.allBoxNames, contains(FinanceBoxes.businessProfileBox));
    expect(FinanceBoxes.allBoxNames, contains(FinanceBoxes.ownersBox));
    expect(BackupService.allBoxNames, contains(FinanceBoxes.businessProfileBox));
    expect(BackupService.allBoxNames, contains(FinanceBoxes.ownersBox));
  });

  test('a new install has the type Not set', () {
    expect(profiles.isTypeSet, isFalse);
    expect(profiles.profile.type, BusinessType.unset);
    expect(BusinessType.label(profiles.profile.type), 'Not set');
  });

  test('saving a limited company with a 31 December year end', () async {
    final err = await profiles.save(
      type: BusinessType.limited,
      effectiveDate: DateTime(2026, 7, 1),
      yearEndDay: 31,
      yearEndMonth: 12,
      now: clock,
    );
    expect(err, isNull);
    final p = profiles.profile;
    expect(p.type, BusinessType.limited);
    expect(p.effectiveDate, DateTime(2026, 7, 1));
    expect(p.financialYearStartMonth, 1);
    expect(FinanceRepository.instance.settings.financialYearStartMonth, 1);
  });

  test('a 30 June year end starts the financial year in July', () async {
    final err = await profiles.save(
      type: BusinessType.sole,
      effectiveDate: DateTime(2026, 1, 1),
      yearEndDay: 30,
      yearEndMonth: 6,
      now: clock,
    );
    expect(err, isNull);
    expect(FinanceRepository.instance.settings.financialYearStartMonth, 7);
  });

  test('a missing type or an impossible year end is refused', () async {
    expect(
      await profiles.save(
          type: 'unset',
          effectiveDate: DateTime(2026, 7, 1),
          yearEndDay: 31,
          yearEndMonth: 12),
      isNotNull,
    );
    expect(
      await profiles.save(
          type: BusinessType.sole,
          effectiveDate: DateTime(2026, 7, 1),
          yearEndDay: 31,
          yearEndMonth: 4),
      isNotNull,
    );
    expect(profiles.isTypeSet, isFalse);
  });

  test('changing the type keeps the old one in the history', () async {
    await profiles.save(
        type: BusinessType.sole,
        effectiveDate: DateTime(2026, 1, 1),
        yearEndDay: 31,
        yearEndMonth: 12,
        now: clock);
    final err = await profiles.save(
        type: BusinessType.limited,
        effectiveDate: DateTime(2027, 1, 1),
        yearEndDay: 31,
        yearEndMonth: 12,
        now: clock);
    expect(err, isNull);
    final p = profiles.profile;
    expect(p.type, BusinessType.limited);
    expect(p.history.length, 1);
    expect(p.history.first.type, BusinessType.sole);
    expect(p.history.first.effectiveDate, DateTime(2026, 1, 1));
  });

  test('a new type cannot take effect before the old one', () async {
    await profiles.save(
        type: BusinessType.sole,
        effectiveDate: DateTime(2026, 7, 1),
        yearEndDay: 31,
        yearEndMonth: 12,
        now: clock);
    final err = await profiles.save(
        type: BusinessType.limited,
        effectiveDate: DateTime(2026, 1, 1),
        yearEndDay: 31,
        yearEndMonth: 12,
        now: clock);
    expect(err, isNotNull);
    expect(profiles.profile.type, BusinessType.sole);
  });

  test('the type cannot be changed once owner fund records exist', () async {
    await profiles.save(
        type: BusinessType.sole,
        effectiveDate: DateTime(2026, 1, 1),
        yearEndDay: 31,
        yearEndMonth: 12,
        now: clock);
    BusinessProfileRepository.ownerFundRecordsExist = () => true;
    final err = await profiles.save(
        type: BusinessType.limited,
        effectiveDate: DateTime(2027, 1, 1),
        yearEndDay: 31,
        yearEndMonth: 12,
        now: clock);
    expect(err, isNotNull);
    expect(profiles.profile.type, BusinessType.sole);
  });

  test('deposit for shares applies to a limited company only', () async {
    await profiles.save(
        type: BusinessType.sole,
        effectiveDate: DateTime(2026, 1, 1),
        yearEndDay: 31,
        yearEndMonth: 12,
        depositForSharesAsLiability: true,
        now: clock);
    expect(profiles.profile.depositForSharesAsLiability, isFalse);
    await profiles.save(
        type: BusinessType.sole,
        effectiveDate: DateTime(2026, 1, 1),
        yearEndDay: 31,
        yearEndMonth: 12,
        now: clock);
  });
}
