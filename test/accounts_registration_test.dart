import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_generator/features/finance/backup_service.dart';
import 'package:receipt_generator/features/finance/finance_boxes.dart';

void main() {
  test('the accounts box is in every finance box list, so backup includes it', () {
    expect(FinanceBoxes.allBoxNames, contains(FinanceBoxes.accountsBox));
    expect(BackupService.allBoxNames, contains(FinanceBoxes.accountsBox));
    expect(BackupService.labelFor(FinanceBoxes.accountsBox), 'Bank accounts');
  });

  test('every finance box name is unique', () {
    const names = FinanceBoxes.allBoxNames;
    expect(names.toSet().length, names.length);
  });
}
