import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_generator/features/customer_suggestions/phone_input.dart';

void main() {
  test('local numbers are saved in +234 form', () {
    for (final prefix in ['070', '071', '080', '081', '090', '091']) {
      expect(
        PhoneInput.toSaved('${prefix}31234567'),
        '+234${prefix.substring(1)}31234567',
      );
    }
    expect(PhoneInput.toSaved(' 0803 123-4567 '), '+2348031234567');
  });

  test('international numbers still work', () {
    expect(PhoneInput.toSaved('+2348031234567'), '+2348031234567');
    expect(PhoneInput.toSaved('+234 0803 123 4567'), '+2348031234567');
    expect(PhoneInput.toSaved('+447700900123'), '+447700900123');
  });

  test('mistyped numbers are refused', () {
    for (final bad in [
      '',
      '0803123456',
      '080312345678',
      '06031234567',
      '8031234567',
      '2348031234567',
      '0803123456a',
    ]) {
      expect(PhoneInput.toSaved(bad), isNull, reason: bad);
    }
  });
}
