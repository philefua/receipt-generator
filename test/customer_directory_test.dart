import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_generator/features/customer_suggestions/customer_directory.dart';

void main() {
  final directory = CustomerDirectory.build(
    receipts: const [
      (name: 'Ada Obi', phone: '+2348023920619'),
      (name: 'Ada', phone: '+2348023920619'),
      (name: 'Walk In', phone: ''),
    ],
    contacts: const [
      (name: 'Mrs Ada Printing', phone: '0802 392 0619'),
      (name: 'Adamu Bello', phone: '0803-111-2222'),
      (name: 'Short Code', phone: '131'),
      (name: 'John Smith', phone: '+44 7700 900123'),
    ],
  );

  test('numbers are turned into the form the cashier screen accepts', () {
    String? f(String raw) => CustomerDirectory.toWhatsappFormat(raw);
    expect(f('08023920619'), '+2348023920619');
    expect(f('+234 (0) 802 392 0619'), '+2348023920619');
    expect(f('2348023920619'), '+2348023920619');
    expect(f('00447700900123'), '+447700900123');
    expect(f('8023920619'), isNull);
    expect(f('131'), isNull);
  });

  test('one entry per number, with the latest receipt name', () {
    expect(directory.entries.length, 3);
    final ada = directory.search('ada obi').single;
    expect(ada.name, 'Ada Obi');
    expect(ada.fromReceipts, isTrue);
  });

  test('a contact name still finds a past customer', () {
    expect(directory.search('printing').single.name, 'Ada Obi');
  });

  test('past customers are listed before other contacts', () {
    expect(
      directory.search('ada').map((e) => e.name),
      ['Ada Obi', 'Adamu Bello'],
    );
  });

  test('numbers are found however they are typed', () {
    expect(directory.search('0803').single.name, 'Adamu Bello');
    expect(directory.search('+234803').single.name, 'Adamu Bello');
    expect(directory.search('2222').single.name, 'Adamu Bello');
  });

  test('very short text gives no suggestions', () {
    expect(directory.search('a'), isEmpty);
    expect(directory.search('08'), isEmpty);
    expect(directory.search(''), isEmpty);
  });
}
