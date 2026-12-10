import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_generator/features/finance/cama_rules.dart';

String money(int minor) => 'N${(minor / 100).toStringAsFixed(2)}';

void main() {
  group('CAMA warning on director advances', () {
    test('no warning when no director owes anything', () {
      expect(camaDirectorAdvanceWarning(const [], money), isNull);
      expect(
          camaDirectorAdvanceWarning(
              const [(name: 'Ada', minor: 0), (name: 'Bola', minor: -500)],
              money),
          isNull);
    });

    test('the warning names each director who owes, and the total', () {
      final w = camaDirectorAdvanceWarning(const [
        (name: 'Ada', minor: 150000),
        (name: 'Bola', minor: 0),
        (name: 'Chidi', minor: 50000),
      ], money)!;
      expect(w, contains('N2000.00 is due from directors'));
      expect(w, contains('Ada N1500.00'));
      expect(w, contains('Chidi N500.00'));
      expect(w, isNot(contains('Bola')));
      expect(w, contains('CAMA 2020'));
      expect(w, contains('accountant'));
    });

    test('the entry warning points to the accountant and does not forbid', () {
      expect(camaAdvanceEntryWarning, contains('CAMA 2020'));
      expect(camaAdvanceEntryWarning, contains('accountant'));
    });
  });
}
