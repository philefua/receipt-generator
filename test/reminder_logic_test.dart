import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_generator/features/finance/reminder_logic.dart';

const naira = '\u20A6';

OwingSale sale(
  String code,
  int owingMinor, {
  String name = 'UC',
  String phone = '+2349065090974',
  DateTime? at,
}) =>
    OwingSale(
      code: code,
      issuedAt: at ?? DateTime(2026, 12, 12, 7, 59),
      customerName: name,
      customerWhatsapp: phone,
      outstandingMinor: owingMinor,
    );

void main() {
  test('normalizePhone gives international digits', () {
    expect(ReminderLogic.normalizePhone('+234 906 509 0974'), '2349065090974');
    expect(ReminderLogic.normalizePhone('09065090974'), '2349065090974');
    expect(ReminderLogic.normalizePhone('2349065090974'), '2349065090974');
    expect(ReminderLogic.normalizePhone('002349065090974'), '2349065090974');
    expect(ReminderLogic.normalizePhone('23409065090974'), '2349065090974');
    expect(ReminderLogic.normalizePhone(''), '');
  });

  test('formatMoney adds thousands separators and two decimals', () {
    expect(ReminderLogic.formatMoney(2612000, naira), '${naira}26,120.00');
    expect(ReminderLogic.formatMoney(5, naira), '${naira}0.05');
  });

  test('targets skips paid sales and sales with no usable number', () {
    final t = ReminderLogic.targets([
      sale('A1', 0),
      sale('A2', 1000, phone: ''),
      sale('A3', 1000, phone: '123'),
      sale('A4', 5000),
    ]);
    expect(t, hasLength(1));
    expect(t.single.items.single.code, 'A4');
  });

  test('targets groups one customer written in different number formats', () {
    final t = ReminderLogic.targets([
      sale('A1', 1000, phone: '09065090974', at: DateTime(2026, 12, 10)),
      sale('A2', 2500, phone: '+234 906 509 0974', at: DateTime(2026, 12, 12)),
    ]);
    expect(t, hasLength(1));
    expect(t.single.phone, '2349065090974');
    expect(t.single.totalMinor, 3500);
    expect(t.single.items.map((i) => i.code), ['A1', 'A2']);
  });

  test('targets puts the biggest debt first', () {
    final t = ReminderLogic.targets([
      sale('A1', 1000, name: 'Small', phone: '2348011111111'),
      sale('A2', 9000, name: 'Big', phone: '2348022222222'),
    ]);
    expect(t.map((x) => x.name), ['Big', 'Small']);
  });

  test('message for one receipt', () {
    final target = ReminderLogic.targets([sale('ZKz02', 2612000)]).single;
    expect(
      ReminderLogic.buildMessage(
        target: target,
        businessName: 'Printiverse Ltd',
        currency: naira,
      ),
      'Hello UC,\n\n'
      'This is a friendly reminder from Printiverse Ltd. You have an '
      'outstanding balance of ${naira}26,120.00 for receipt ZKz02 '
      '(12 Dec 2026).\n\n'
      'Kindly make payment at your earliest convenience. Thank you.',
    );
  });

  test('message for several receipts lists each one and the total', () {
    final target = ReminderLogic.targets([
      sale('A1', 1000, at: DateTime(2026, 12, 1)),
      sale('A2', 2500, at: DateTime(2026, 12, 5)),
    ]).single;
    final text = ReminderLogic.buildMessage(
      target: target,
      businessName: 'Shop',
      currency: naira,
    );
    expect(text, contains('totalling ${naira}35.00'));
    expect(text, contains('- A1 (1 Dec 2026): ${naira}10.00'));
    expect(text, contains('- A2 (5 Dec 2026): ${naira}25.00'));
  });

  test('message works with no customer name', () {
    final target = ReminderLogic.targets([sale('A1', 1000, name: '')]).single;
    expect(
      ReminderLogic.buildMessage(
          target: target, businessName: 'Shop', currency: naira),
      startsWith('Hello,\n\n'),
    );
  });

  test('last reminded label', () {
    final now = DateTime(2026, 12, 19, 9, 0);
    expect(ReminderLogic.lastRemindedLabel(null, now), 'Not reminded yet');
    expect(ReminderLogic.lastRemindedLabel(DateTime(2026, 12, 19, 7, 0), now),
        'Reminded today');
    expect(ReminderLogic.lastRemindedLabel(DateTime(2026, 12, 12, 7, 0), now),
        'Last reminded 12 Dec 2026');
  });
}