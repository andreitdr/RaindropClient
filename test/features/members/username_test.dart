import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/features/members/models/username.dart';

void main() {
  group('validateUsername', () {
    test('accepts what the server accepts', () {
      for (final name in ['bob', 'Alice', 'a.b-c_d', '007', 'a' * 32]) {
        expect(validateUsername(name), isNull, reason: name);
      }
    });

    test('judges the trimmed name, like the server', () {
      expect(validateUsername('  alice  '), isNull);
      expect(validateUsername('  ab  '), isNotNull);
      for (final name in [null, '', '   ']) {
        expect(validateUsername(name), 'A username is required.');
      }
    });

    test('enforces the length bounds', () {
      expect(validateUsername('ab'), contains('between 3 and 32'));
      expect(validateUsername('a' * 33), contains('between 3 and 32'));
    });

    test('rejects characters outside ASCII letters, digits and _ . -', () {
      // The last one's first letter is Cyrillic.
      for (final name in ['has space', 'café', 'a/b', '@alice', 'аlice']) {
        expect(
          validateUsername(name),
          contains('may only contain'),
          reason: name,
        );
      }
    });

    test('rejects a separator at either end, and two in a row', () {
      for (final name in ['_alice', 'alice.', '-alice-']) {
        expect(validateUsername(name), contains('start and end'), reason: name);
      }
      for (final name in ['a__b', 'a.-b']) {
        expect(validateUsername(name), contains('in a row'), reason: name);
      }
    });
  });
}
