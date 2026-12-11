import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_generator/features/coupons/coupon_share.dart';

void main() {
  final until = DateTime(2026, 11, 22);
  List<String> codes(int n) => [
    for (var i = 1; i <= n; i++) 'CPN-AAAA-${i.toString().padLeft(4, 'B')}',
  ];

  test('percent is shown without a pointless decimal', () {
    expect(CouponShare.formatPercent(10), '10');
    expect(CouponShare.formatPercent(2.5), '2.5');
    expect(CouponShare.formatPercent(0.5), '0.5');
    expect(CouponShare.formatPercent(50), '50');
  });

  test('a short list is one message with the header and every code', () {
    final list = codes(5);
    final msgs = CouponShare.messages(
      codes: list,
      percent: 10,
      validUntil: until,
      businessName: 'Printiverse',
    );
    expect(msgs, hasLength(1));
    final text = msgs.single;
    expect(text, contains('Printiverse coupon codes'));
    expect(text, contains('5 codes, 10% off each'));
    expect(text, contains('Valid until 22/11/2026'));
    expect(text, isNot(contains('Part ')));
    for (final c in list) {
      expect(text, contains(c));
    }
  });

  test('45 codes split into messages of 20, 20 and 5 with nothing lost', () {
    final list = codes(45);
    final msgs = CouponShare.messages(
      codes: list,
      percent: 2.5,
      validUntil: until,
    );
    expect(msgs, hasLength(3));
    expect(msgs[0], contains('Part 1 of 3'));
    expect(msgs[2], contains('Part 3 of 3'));
    expect(msgs[0], contains('45 codes, 2.5% off each'));
    final carried = <String>[
      for (final m in msgs) ...m.split('\n').where((l) => l.startsWith('CPN-')),
    ];
    expect(carried.length, 45);
    expect(carried, list);
    expect(msgs[0].split('\n').where((l) => l.startsWith('CPN-')).length, 20);
    expect(msgs[2].split('\n').where((l) => l.startsWith('CPN-')).length, 5);
  });

  test('200 codes make 10 messages, each short enough for a wa.me link', () {
    final msgs = CouponShare.messages(
      codes: codes(200),
      percent: 50,
      validUntil: until,
      businessName: 'Shop',
    );
    expect(msgs, hasLength(10));
    for (final m in msgs) {
      expect(Uri.encodeComponent(m).length, lessThan(2000));
    }
  });

  test('no business name gives a plain header; no codes give no messages', () {
    expect(
      CouponShare.messages(
        codes: codes(1),
        percent: 5,
        validUntil: until,
      ).single,
      startsWith('Coupon codes'),
    );
    expect(
      CouponShare.messages(codes: <String>[], percent: 5, validUntil: until),
      isEmpty,
    );
  });
}
