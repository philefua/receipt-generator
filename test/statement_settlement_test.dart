import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:receipt_generator/features/finance/finance_boxes.dart';
import 'package:receipt_generator/features/finance/obligations.dart';
import 'package:receipt_generator/features/finance/statement_settlement.dart';
import 'package:receipt_generator/features/finance/tax_payables.dart';

void main() {
  late Directory dir;
  final links = StatementSettlements.instance;
  final day = DateTime(2026, 12, 1);

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('settle');
    Hive.init(dir.path);
    for (final name in [
      FinanceBoxes.settlementLinksBox,
      FinanceBoxes.obligationsBox,
      FinanceBoxes.taxBox,
    ]) {
      await Hive.openBox<dynamic>(name);
    }
    await ObligationsRepository.instance.add(Obligation(
        id: 'b',
        kind: Obligation.supplier,
        name: 'Ink',
        date: DateTime(2026, 11),
        amount: 1000));
  });
  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  int owed() => ObligationsRepository.instance.all().single.balanceAt(day);

  test('a row pays a bill once and can be undone', () async {
    Future<String?> post() => links.payBill('r1', 'b',
        date: day, amount: 400, account: 'bank');
    expect(await post(), isNull);
    expect(await post(), isNotNull);
    expect(owed(), 600);
    await links.undo('r1');
    expect(owed(), 1000);
    expect(links.isPosted('r1'), isFalse);
  });

  test('linking a typed payment adds nothing and works once', () async {
    final bill = ObligationsRepository.instance.all().single;
    await ObligationsRepository.instance.pay(bill, day, 400, from: 'bank');
    expect(await links.linkBillPayment('r1', 'b', date: day, amount: 400),
        isNull);
    expect(await links.linkBillPayment('r2', 'b', date: day, amount: 400),
        isNotNull);
    await links.undo('r1');
    expect(owed(), 600);
  });

  test('a tax remittance is voided on undo', () async {
    await links.remitTax('r3', 'VAT', date: day, amount: 500, account: 'bank');
    List<TaxEntry> all() => [
          for (final v in Hive.box<dynamic>(FinanceBoxes.taxBox).values)
            TaxEntry.decode(v as String)
        ];
    expect(TaxEntry.payable(all(), 'VAT', day), -500);
    await links.undo('r3');
    expect(TaxEntry.payable(all(), 'VAT', day), 0);
  });
}
