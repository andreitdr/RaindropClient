import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/core/storage/identity_store.dart';

/// A keystore that stops taking changes after the first [left], as when the
/// app is closed part way through.
class _StopsAfter implements FlutterSecureStorage {
  _StopsAfter(this.left);

  int left;
  final _real = const FlutterSecureStorage();

  @override
  dynamic noSuchMethod(Invocation call) {
    final key = call.namedArguments[#key] as String;
    if (call.memberName == #read) return _real.read(key: key);
    if (left-- <= 0) return Future<void>.error(StateError('closed'));
    return call.memberName == #write
        ? _real.write(key: key, value: call.namedArguments[#value] as String?)
        : _real.delete(key: key);
  }
}

Uint8List _filled(int value, [int length = 32]) =>
    Uint8List(length)..fillRange(0, length, value);

ClientIdentity _identity(int root, int words) => ClientIdentity(
  root: _filled(root),
  recoverySeed: _filled(words),
  recoveryUpdatedAtMs: words,
  recoveryRecipient: _filled(words + 100),
  authenticatorSecret: _filled(root + 50, 20),
);

void main() {
  for (final (name, next) in [
    ('a replaced identity', _identity(2, 4)),
    ('new recovery words', _identity(1, 4)),
  ]) {
    test('$name cut short at any point leaves nothing mismatched', () async {
      final old = _identity(1, 3);
      var finished = false;
      for (var step = 0; !finished; step++) {
        FlutterSecureStorage.setMockInitialValues({});
        await const IdentityStore().write(old);
        try {
          await IdentityStore(_StopsAfter(step)).write(next);
          finished = true;
        } on StateError {
          // Closed at this step.
        }
        final read = (await const IdentityStore().read())!;
        final words = read.recoverySeed.first;
        if (read.root.first == 2) expect(words, 4, reason: 'step $step');
        expect(
          read.recoveryRecipient?.first,
          anyOf(isNull, words + 100),
          reason: 'step $step',
        );
        expect(read.recoveryUpdatedAtMs, anyOf(0, words));
        if (finished) expect(read.root, next.root);
      }
    });
  }
}
