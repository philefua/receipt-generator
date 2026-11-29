import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_generator/features/statement_import/rules/name_matcher.dart';

void main() {
  group('nameTokens', () {
    test('upper-cases and drops punctuation', () {
      expect(nameTokens('Jane A. Doe-Smith'), ['JANE', 'A', 'DOE', 'SMITH']);
    });

    test('a run of spaced-out letters is one word', () {
      expect(nameTokens('P R I N T I V E R S E LIMITED'), ['PRINTIVERSE', 'LIMITED']);
    });

    test('one or two single letters are initials and stay apart', () {
      expect(nameTokens('J K ROWLING'), ['J', 'K', 'ROWLING']);
    });

    test('null and blank give no words', () {
      expect(nameTokens(null), isEmpty);
      expect(nameTokens('  . '), isEmpty);
    });
  });

  group('nameKey', () {
    test('the same name in another order has the same key', () {
      expect(nameKey('AIJENOMWEHI PHIL EFUA'), nameKey('PHIL EFUA AIJENOMWEHI'));
    });

    test('case and punctuation do not matter', () {
      expect(nameKey('phil, efua'), nameKey('EFUA   PHIL'));
    });

    test('different people have different keys', () {
      expect(nameKey('PHIL EFUA') == nameKey('PHIL OKORO'), isFalse);
    });
  });

  group('sameName', () {
    test('reordered names match', () {
      expect(sameName('AIJENOMWEHI PHIL EFUA', 'PHIL EFUA AIJENOMWEHI'), isTrue);
    });

    test('a truncated last word still matches', () {
      expect(sameName('PRINTIVERSE LIMITED', 'P R I N T I V E R S E LIMIT'), isTrue);
      expect(sameName('PRINTIVERSE LIMITED', 'P R I N T I V E R S E LIMI'), isFalse);
    });

    test('sharing one word is not enough', () {
      expect(sameName('PHIL EFUA', 'PHIL OKORO'), isFalse);
      expect(sameName('PHIL EFUA', 'PHIL EFUA ENTERPRISES'), isFalse);
    });

    test('each word is paired only once', () {
      expect(sameName('PHIL PHIL', 'PHIL EFUA'), isFalse);
    });

    test('blank never matches', () {
      expect(sameName('', ''), isFalse);
      expect(sameName(null, 'PHIL EFUA'), isFalse);
    });
  });

  group('NameMatcher', () {
    const matcher = NameMatcher(['AIJENOMWEHI PHIL EFUA', 'Printiverse Limited']);

    test('finds the owner in either spelling', () {
      expect(matcher.matches('PHIL EFUA AIJENOMWEHI'), isTrue);
      expect(matcher.matches('P R I N T I V E R S E LIMIT'), isTrue);
    });

    test('does not match other payees, blank or null', () {
      expect(matcher.matches('JANE DOE'), isFalse);
      expect(matcher.matches(''), isFalse);
      expect(matcher.matches(null), isFalse);
    });

    test('an empty names list matches nothing', () {
      expect(const NameMatcher([]).matches('PHIL EFUA'), isFalse);
    });
  });
}
