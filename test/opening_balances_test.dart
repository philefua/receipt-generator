import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:receipt_generator/features/finance/backup_service.dart';
import 'package:receipt_generator/features/finance/finance_boxes.dart';
import 'package:receipt_generator/features/finance/opening_balances.dart';

void main() {
  late Directory dir;
  final repo = OpeningBalancesRepository.instance;
  final date = DateTime(2026);
  final good = OpeningBalances(date, {'cash': 500, 'capital': 500});
  final bad = OpeningBalances(date, {'cash': 500, 'capital': 400});

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('opening');
    Hive.init(dir.path);
    await Hive.openBox<dynamic>(FinanceBoxes.openingBalancesBox);
  });
  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  test('box is backed up', () {
    expect(BackupService.allBoxNames,
        contains(FinanceBoxes.openingBalancesBox));
  });

  test('amounts are read as kobo', () {
    expect(OpeningBalances.parse('1,250.5'), 125050);
    expect(OpeningBalances.parse(''), 0);
    expect(OpeningBalances.parse('abc'), isNull);
  });

  test('unbalanced stays a draft with no balancing figure', () async {
    expect(await repo.save(bad, confirm: true), isNotNull);
    expect(repo.confirmed, isNull);
    expect(repo.draft!.difference, 100);
    expect(repo.draft!.kobo, bad.kobo);
  });

  test('confirmed is locked until voided with a reason', () async {
    expect(await repo.save(good, confirm: true), isNull);
    expect(await repo.save(bad), isNotNull);
    expect(await repo.voidConfirmed(' '), isNotNull);
    expect(await repo.voidConfirmed('wrong cash'), isNull);
    expect(repo.confirmed, isNull);
    expect(repo.box!.keys.where((k) => '$k'.startsWith('void_')).length, 1);
  });

  test('only retained earnings may be negative', () async {
    expect(await repo.save(OpeningBalances(date, {'cash': -1})), isNotNull);
    expect(await repo.save(OpeningBalances(date, {'retained': -1})), isNull);
  });
}
