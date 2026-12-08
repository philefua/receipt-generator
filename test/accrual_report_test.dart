import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_generator/features/finance/accrual_report.dart';
import 'package:receipt_generator/features/finance/obligations.dart';

void main() {
  test('a bill gives one cost and its payment gives cash only', () {
    final lines = accrualEntries(
      [
        Obligation(
            id: '1',
            kind: Obligation.supplier,
            name: 'Ink',
            date: DateTime(2026, 11, 1),
            amount: 1000,
            category: 'ink',
            payments: [(date: DateTime(2026, 12, 1), amount: 400)]),
      ],
      const [],
      categories: {'ink': (name: 'Ink', group: 'direct')},
      account: (_) => 'Bank',
      today: DateTime(2026, 12, 8),
    );
    expect(lines.where((l) => l.nonCash).single.amountMinor, 1000);
    expect(lines.where((l) => l.cashOnly).single.amountMinor, 400);
  });

  test('a prepayment gives shares up to today', () {
    final lines = accrualEntries(
      [
        Obligation(
            id: '2',
            kind: Obligation.prepayment,
            name: 'Rent',
            date: DateTime(2026, 11, 5),
            amount: 1200,
            months: 12,
            category: 'rent'),
      ],
      const [],
      categories: {'rent': (name: 'Rent', group: 'operating')},
      account: (_) => 'Bank',
      today: DateTime(2026, 12, 8),
    );
    expect([for (final l in lines) if (l.nonCash) l.amountMinor], [100, 100]);
  });
}
