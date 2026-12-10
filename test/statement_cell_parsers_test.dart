import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_generator/features/statement_import/cell_parsers.dart';

void main() {
  group('parseAmount', () {
    test('empty, null and blank text are zero', () {
      expect(parseAmount(null), 0);
      expect(parseAmount(''), 0);
      expect(parseAmount('   '), 0);
    });

    test('ints and doubles pass through, rounded to 2 places', () {
      expect(parseAmount(9000), 9000);
      expect(parseAmount(12988.0), 12988);
      expect(parseAmount(362530.35), closeTo(362530.35, 0.0001));
      expect(parseAmount(1.239), closeTo(1.24, 0.0001));
    });

    test('text amounts with commas and a minus sign', () {
      expect(parseAmount('-5,000.00'), -5000);
      expect(parseAmount('1,258,021.70'), closeTo(1258021.70, 0.0001));
      expect(parseAmount('-446.43'), closeTo(-446.43, 0.0001));
      expect(parseAmount('198'), 198);
    });

    test('currency marks, plus sign and brackets', () {
      expect(parseAmount('₦ 200.00'), 200);
      expect(parseAmount('NGN 1,000'), 1000);
      expect(parseAmount('+75'), 75);
      expect(parseAmount('(300.00)'), -300);
      expect(parseAmount('1\u00A0500'), 1500);
    });

    test('text that is not a number gives null, never a guess', () {
      expect(parseAmount('abc'), isNull);
      expect(parseAmount('12.3.4'), isNull);
      expect(parseAmount('--5'), isNull);
      expect(parseAmount(true), isNull);
    });
  });

  group('parseDateWithFormat', () {
    const palm = 'MM/dd/yyyy hh:mm:ss a';

    test('PalmPay timestamp, afternoon', () {
      expect(parseDateWithFormat('11/27/2026 01:30:53 PM', palm),
          DateTime(2026, 11, 27, 13, 30, 53));
    });

    test('PalmPay timestamp, morning', () {
      expect(parseDateWithFormat('11/29/2026 07:00:33 AM', palm),
          DateTime(2026, 11, 29, 7, 0, 33));
    });

    test('12 AM is midnight and 12 PM is noon', () {
      expect(parseDateWithFormat('07/01/2026 12:27:35 AM', palm),
          DateTime(2026, 7, 1, 0, 27, 35));
      expect(parseDateWithFormat('07/01/2026 12:05:00 PM', palm),
          DateTime(2026, 7, 1, 12, 5, 0));
    });

    test('Providus date only', () {
      expect(parseDateWithFormat('30-07-2026', 'dd-MM-yyyy'),
          DateTime(2026, 7, 30));
    });

    test('extra spaces and surrounding whitespace are tolerated', () {
      expect(parseDateWithFormat('  11/29/2026   07:00:33  AM ', palm),
          DateTime(2026, 11, 29, 7, 0, 33));
    });

    test('anything that does not fit is null', () {
      expect(parseDateWithFormat('', 'dd-MM-yyyy'), isNull);
      expect(parseDateWithFormat('TOTAL DEBIT', 'dd-MM-yyyy'), isNull);
      expect(parseDateWithFormat('31-02-2026', 'dd-MM-yyyy'), isNull);
      expect(parseDateWithFormat('30-13-2026', 'dd-MM-yyyy'), isNull);
      expect(parseDateWithFormat('30-07-2026 extra', 'dd-MM-yyyy'), isNull);
      expect(parseDateWithFormat('30/07/2026', 'dd-MM-yyyy'), isNull);
      expect(parseDateWithFormat('11/29/2026 13:00:00 PM', palm), isNull);
      expect(parseDateWithFormat('11/29/2026 07:00:33', palm), isNull);
    });

    test('a DateTime cell passes straight through', () {
      final d = DateTime(2026, 8, 1);
      expect(parseDateCell(d, 'dd-MM-yyyy'), d);
      expect(parseDateCell(46000, 'dd-MM-yyyy'), isNull);
      expect(parseDateCell(null, 'dd-MM-yyyy'), isNull);
    });
  });

  group('cellText and normalizeLabel', () {
    test('whole-number doubles print without a decimal point', () {
      expect(cellText(1310175114.0), '1310175114');
      expect(cellText(12.5), '12.5');
      expect(cellText(null), '');
      expect(cellText('  x  '), 'x');
    });

    test('labels compare case-insensitively with collapsed spaces', () {
      expect(normalizeLabel('  TXN   DATE '), 'txn date');
      expect(normalizeLabel('Money In'), normalizeLabel('MONEY IN'));
    });
  });
}
