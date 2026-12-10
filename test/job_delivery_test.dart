import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:receipt_generator/features/finance/finance_boxes.dart';
import 'package:receipt_generator/features/finance/job_delivery.dart';

void main() {
  test('pending jobs give deposits, delivered jobs give receivables', () {
    final totals = customerTotals(const [
      CustomerJob('a', 1000, 400),
      CustomerJob('b', 1000, 300),
      CustomerJob('c', 1000, 0, 200),
    ], (code) => code != 'b');
    expect(totals.deposits, 600 + 800);
    expect(totals.receivables, 300);
  });

  test('mark not delivered, then delivered', () async {
    final dir = await Directory.systemTemp.createTemp('delivery');
    Hive.init(dir.path);
    await Hive.openBox<dynamic>(FinanceBoxes.jobDeliveryBox);
    final repo = JobDeliveryRepository.instance;
    expect(repo.isPending('a'), isFalse);
    await repo.markPending('a');
    expect(repo.isPending('a'), isTrue);
    await repo.markDelivered('a', DateTime(2026, 3, 1));
    expect(repo.isPending('a'), isFalse);
    expect(repo.deliveredAt('a'), DateTime(2026, 3, 1));
    await Hive.close();
    await dir.delete(recursive: true);
  });
}
