import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:receipt_generator/features/finance/accounts_repository.dart';
import 'package:receipt_generator/features/finance/finance_boxes.dart';
import 'package:receipt_generator/features/finance/models/fund_account.dart';

void main() {
  late Directory dir;
  final repo = AccountsRepository.instance;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('accounts_test_');
    Hive.init(dir.path);
    await Hive.openBox<dynamic>(FinanceBoxes.accountsBox);
    AccountsRepository.referenceCheck = (_) => false;
  });

  tearDown(() async {
    await Hive.close();
    AccountsRepository.referenceCheck = (_) => false;
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  group('Cash', () {
    test('is always first, even with nothing stored', () {
      expect(repo.all(), hasLength(1));
      expect(repo.all().first.id, FundAccount.cashId);
      expect(repo.all().first.isCash, isTrue);
      expect(repo.active().first.id, FundAccount.cashId);
    });

    test('cannot be renamed, made inactive or deleted', () async {
      expect(await repo.updateBank(FundAccount.cashId, name: 'Till'), isNotNull);
      expect(await repo.setActive(FundAccount.cashId, false), isNotNull);
      expect(await repo.deleteBank(FundAccount.cashId), isNotNull);
      expect(repo.byId(FundAccount.cashId)!.active, isTrue);
      expect(repo.byId(FundAccount.cashId)!.name, FundAccount.cashName);
    });

    test('a stored record using the Cash id is ignored', () async {
      final b = Hive.box<dynamic>(FinanceBoxes.accountsBox);
      await b.put(
        'cash',
        '{"id":"cash","name":"Fake","kind":"bank","active":true,'
            '"createdAt":"2026-01-01T00:00:00.000"}',
      );
      expect(repo.banks(), isEmpty);
      expect(repo.all(), hasLength(1));
      expect(repo.nameOf('cash'), FundAccount.cashName);
    });
  });

  group('bank accounts', () {
    test('add saves a trimmed account after Cash', () async {
      final r = await repo.addBank(name: '  GTBank current ', note: ' 1234 ');
      expect(r.ok, isTrue);
      final all = repo.all();
      expect(all, hasLength(2));
      expect(all[0].id, FundAccount.cashId);
      expect(all[1].name, 'GTBank current');
      expect(all[1].note, '1234');
      expect(all[1].kind, AccountKind.bank);
      expect(all[1].active, isTrue);
      expect(all[1].id.startsWith(FundAccount.idPrefix), isTrue);
    });

    test('empty, reserved, duplicate and too-long names are refused', () async {
      expect((await repo.addBank(name: '   ')).ok, isFalse);
      expect((await repo.addBank(name: 'Cash')).ok, isFalse);
      expect((await repo.addBank(name: ' cash (Petty Cash) ')).ok, isFalse);
      expect((await repo.addBank(name: 'x' * 61)).ok, isFalse);
      expect((await repo.addBank(name: 'Access')).ok, isTrue);
      expect((await repo.addBank(name: 'ACCESS')).ok, isFalse);
      expect((await repo.addBank(name: 'Zenith', note: 'n' * 101)).ok, isFalse);
      expect(repo.banks(), hasLength(1));
    });

    test('two accounts added at the same instant get different ids', () async {
      final t = DateTime(2026, 12, 6, 9);
      final a = await repo.addBank(name: 'A', now: t);
      final b = await repo.addBank(name: 'B', now: t);
      expect(a.ok && b.ok, isTrue);
      expect(a.id == b.id, isFalse);
      expect(repo.banks(), hasLength(2));
    });

    test('rename keeps the id, and a duplicate name is refused', () async {
      final a = await repo.addBank(name: 'Access');
      final z = await repo.addBank(name: 'Zenith');
      expect(await repo.updateBank(a.id!, name: 'Access Bank', note: 'main'), isNull);
      expect(repo.byId(a.id!)!.name, 'Access Bank');
      expect(repo.byId(a.id!)!.note, 'main');
      expect(await repo.updateBank(a.id!, name: 'zenith'), isNotNull);
      expect(await repo.updateBank(z.id!, name: 'Zenith'), isNull);
      expect(await repo.updateBank('acct_missing', name: 'X'), isNotNull);
    });

    test('inactive accounts leave the choices but stay in the list', () async {
      final a = await repo.addBank(name: 'Access');
      expect(await repo.setActive(a.id!, false), isNull);
      expect(repo.active().map((x) => x.id), [FundAccount.cashId]);
      expect(repo.all().map((x) => x.id), [FundAccount.cashId, a.id]);
      expect(repo.nameOf(a.id!), 'Access');
      expect(await repo.setActive(a.id!, true), isNull);
      expect(repo.active(), hasLength(2));
    });

    test('an inactive name is still taken', () async {
      final a = await repo.addBank(name: 'Access');
      await repo.setActive(a.id!, false);
      expect((await repo.addBank(name: 'access')).ok, isFalse);
    });

    test('delete works only while no record uses the account', () async {
      final a = await repo.addBank(name: 'Access');
      AccountsRepository.referenceCheck = (id) => id == a.id;
      expect(repo.isReferenced(a.id!), isTrue);
      expect(await repo.deleteBank(a.id!), isNotNull);
      expect(repo.banks(), hasLength(1));
      AccountsRepository.referenceCheck = (_) => false;
      expect(await repo.deleteBank(a.id!), isNull);
      expect(repo.banks(), isEmpty);
    });

    test('a failing reference check keeps the account', () async {
      final a = await repo.addBank(name: 'Access');
      AccountsRepository.referenceCheck = (_) => throw StateError('boom');
      expect(await repo.deleteBank(a.id!), isNotNull);
      expect(repo.banks(), hasLength(1));
    });

    test('an unknown account shows as unknown, not an error', () {
      expect(repo.nameOf('acct_gone'), 'Unknown account');
      expect(repo.byId('acct_gone'), isNull);
    });

    test('a damaged record is skipped', () async {
      final b = Hive.box<dynamic>(FinanceBoxes.accountsBox);
      await b.put('acct_bad', 'not json');
      await b.put('acct_bad2', '{"id":"acct_bad2","kind":"bank"}');
      await b.put('acct_bad3', 42);
      await repo.addBank(name: 'Access');
      expect(repo.banks(), hasLength(1));
    });
  });

  group('storage', () {
    test('accounts survive closing and reopening the box', () async {
      final a = await repo.addBank(name: 'Access', note: '4321');
      await repo.setActive(a.id!, false);
      await Hive.box<dynamic>(FinanceBoxes.accountsBox).close();
      await Hive.openBox<dynamic>(FinanceBoxes.accountsBox);
      final back = repo.byId(a.id!)!;
      expect(back.name, 'Access');
      expect(back.note, '4321');
      expect(back.active, isFalse);
    });

    test('with the box missing, the list is just Cash and nothing throws', () async {
      await Hive.box<dynamic>(FinanceBoxes.accountsBox).close();
      expect(repo.isReady, isFalse);
      expect(repo.all(), hasLength(1));
      expect((await repo.addBank(name: 'Access')).ok, isFalse);
      expect(await repo.setActive('acct_1', false), isNotNull);
      expect(await repo.deleteBank('acct_1'), isNotNull);
    });
  });
}
