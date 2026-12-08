import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_generator/features/finance/tax_payables.dart';

void main() {
  test('remittances reduce what is payable and voids are ignored', () {
    final charge = TaxEntry(
        id: '1',
        tax: 'VAT',
        remittance: false,
        date: DateTime(2026, 1, 1),
        amount: 1000);
    final paid = TaxEntry(
        id: '2',
        tax: 'VAT',
        remittance: true,
        date: DateTime(2026, 2, 1),
        amount: 400);
    final all = [charge, TaxEntry.decode(paid.encode())];
    expect(TaxEntry.payable(all, 'VAT', DateTime(2026, 1, 31)), 1000);
    expect(TaxEntry.payable(all, 'VAT', DateTime(2026, 2, 1)), 600);
    expect(TaxEntry.payable(all, 'PAYE', DateTime(2026, 2, 1)), 0);
    expect(
        TaxEntry.payable([charge.voided('x')], 'VAT', DateTime(2026, 2, 1)), 0);
  });
}
