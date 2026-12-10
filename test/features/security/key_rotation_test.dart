import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/core/storage/app_prefs.dart';
import 'package:raindrop_client/features/security/controllers/key_rotation.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final start = DateTime.utc(2026, 12, 1, 9);

  KeyRotationState at(Duration _, {int sent = 0}) =>
      KeyRotationState(rotatedAt: start, sent: sent);

  group('KeyRotation.afterSend', () {
    test('the first message counts from now and rotates nothing', () {
      final next = KeyRotation.afterSend(null, start);
      expect(next.rotate, isFalse);
      expect(next.state.rotatedAt, start);
      expect(next.state.sent, 1);
    });

    test('a week after the last rotation, the next message rotates', () {
      final before = at(Duration.zero, sent: 3);
      expect(
        KeyRotation.afterSend(
          before,
          start.add(const Duration(days: 6)),
        ).rotate,
        isFalse,
      );
      final next = KeyRotation.afterSend(before, start.add(KeyRotation.every));
      expect(next.rotate, isTrue);
      expect(next.state.sent, 4);
    });

    test('so many messages rotate sooner, but not twice in a day', () {
      final busy = at(Duration.zero, sent: KeyRotation.everyMessages - 1);
      expect(
        KeyRotation.afterSend(
          busy,
          start.add(const Duration(hours: 23)),
        ).rotate,
        isFalse,
      );
      expect(
        KeyRotation.afterSend(busy, start.add(KeyRotation.atMostEvery)).rotate,
        isTrue,
      );
    });

    test('a clock put back starts the count again', () {
      final next = KeyRotation.afterSend(
        at(Duration.zero, sent: 400),
        start.subtract(const Duration(days: 3)),
      );
      expect(next.rotate, isFalse);
      expect(next.state.sent, 1);
    });
  });

  test('the count is kept per server and channel across runs', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = AppPrefs(await SharedPreferences.getInstance());
    final one = PrefsKeyRotationLog(prefs, 'server-a');
    final other = PrefsKeyRotationLog(prefs, 'server-b');

    await one.write('channel', KeyRotationState(rotatedAt: start, sent: 7));

    final again = PrefsKeyRotationLog(
      AppPrefs(await SharedPreferences.getInstance()),
      'server-a',
    );
    final read = await again.read('channel');
    expect(read?.rotatedAt, start);
    expect(read?.sent, 7);
    expect(await other.read('channel'), isNull);
  });
}
