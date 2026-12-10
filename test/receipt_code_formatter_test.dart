import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_generator/utils/discount_code_util.dart';
import 'package:receipt_generator/utils/receipt_code_formatter.dart';

// Z = 2026, K = November. a = 1st, j = 10th, A = 27th.
void main() {
  final nov10 = DateTime(2026, 11, 10, 9, 30);
  final nov1 = DateTime(2026, 11, 1, 12);
  final nov27 = DateTime(2026, 11, 27, 12);

  List<String> threeDigit(DateTime day, int count) => [
        for (var i = 1; i <= count; i++)
          ReceiptCodeFormatter.build(date: day, serial: i),
      ];

  group('format', () {
    test('prefix is unchanged, serial is 3 digits', () {
      expect(ReceiptCodeFormatter.build(date: nov10, serial: 7), 'ZKj007');
      expect(ReceiptCodeFormatter.build(date: nov10, serial: 12), 'ZKj012');
      expect(ReceiptCodeFormatter.build(date: nov10, serial: 999), 'ZKj999');
      expect(ReceiptCodeFormatter.prefixFor(nov27), 'ZKA');
    });

    test('serial outside 1 to 999 throws (never 4 digits)', () {
      expect(() => ReceiptCodeFormatter.formatSerial(0), throwsArgumentError);
      expect(() => ReceiptCodeFormatter.formatSerial(1000), throwsArgumentError);
    });

    test('balance (-B) codes still use the 2-digit serial', () {
      expect(
        '${DiscountCodeUtil.generateReceiptCode(date: nov10, dailyOrderNumber: 3)}-B',
        'ZKj03-B',
      );
    });
  });

  group('next serial from saved receipts', () {
    test('first receipt of a new day ends in 001; the 12th in 012 (test 1)', () {
      expect(ReceiptCodeFormatter.nextSerialFor(nov10, const []), 1);
      final eleven = threeDigit(nov10, 11);
      final next = ReceiptCodeFormatter.nextSerialFor(nov10, eleven);
      expect(ReceiptCodeFormatter.build(date: nov10, serial: next), 'ZKj012');
    });

    test('mid-day changeover: old 2-digit codes are ignored, so 001 is next '
        'and duplicates nothing (test 2)', () {
      final saved = ['ZKj01', 'ZKj02', 'ZKj07', 'ZKj07-B', 'ZKi45'];
      final next = ReceiptCodeFormatter.nextSerialFor(nov10, saved);
      expect(next, 1);
      final code = ReceiptCodeFormatter.build(date: nov10, serial: next);
      expect(saved.contains(code), isFalse);
    });

    test('other days, balance codes and other letter case do not count', () {
      final saved = [
        ...threeDigit(nov1, 40), // ZKa001..ZKa040
        'ZKj05-B',
        'ZKJ010', // capital J is not the 10th
      ];
      expect(ReceiptCodeFormatter.nextSerialFor(nov10, saved), 1);
      expect(ReceiptCodeFormatter.nextSerialFor(nov1, saved), 41);
      // 1 Nov (ZKa) and 27 Nov (ZKA) are different days.
      expect(ReceiptCodeFormatter.nextSerialFor(nov27, saved), 1);
    });

    test('a gap continues from the highest serial, not the count', () {
      expect(
          ReceiptCodeFormatter.nextSerialFor(nov10, ['ZKj001', 'ZKj009']), 10);
    });
  });

  group('daily limit', () {
    test('warning from receipt 990; 999 still allowed (test 3)', () {
      final upTo989 = threeDigit(nov10, 989);
      final left = ReceiptCodeFormatter.remainingFor(nov10, upTo989);
      expect(left, 10);
      expect(left <= ReceiptCodeFormatter.warnWhenLeft, isTrue);
      final upTo988 = threeDigit(nov10, 988);
      expect(
          ReceiptCodeFormatter.remainingFor(nov10, upTo988) <=
              ReceiptCodeFormatter.warnWhenLeft,
          isFalse);

      final upTo998 = threeDigit(nov10, 998);
      expect(ReceiptCodeFormatter.nextSerialFor(nov10, upTo998), 999);
      expect(ReceiptCodeFormatter.remainingFor(nov10, upTo998), 1);
    });

    test('after 999 nothing is left and the next serial is over the limit '
        '(test 4)', () {
      final full = threeDigit(nov10, 999);
      expect(ReceiptCodeFormatter.remainingFor(nov10, full), 0);
      expect(ReceiptCodeFormatter.nextSerialFor(nov10, full),
          greaterThan(ReceiptCodeFormatter.maxPerDay));
    });
  });

  test('ReceiptSaveException shows its message only', () {
    expect(const ReceiptSaveException('No').toString(), 'No');
  });
}
