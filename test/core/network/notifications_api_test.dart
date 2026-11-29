import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/core/network/notifications_api.dart';

MessagePosition at(int seconds, int nanos, String id) =>
    MessagePosition(seconds: seconds, nanos: nanos, messageId: id);

void main() {
  group('MessagePosition', () {
    test('orders by time, then by message id as text, as the server does', () {
      expect(at(10, 0, 'b') > at(9, 999999999, 'z'), isTrue);
      expect(at(10, 5, 'a') > at(10, 4, 'z'), isTrue);
      expect(at(10, 5, 'b') > at(10, 5, 'a'), isTrue);
      expect(at(10, 5, 'a') == at(10, 5, 'a'), isTrue);
    });

    test(
      'a floor, with no message, sorts before a message at the same time',
      () {
        expect(at(10, 0, 'a') > at(10, 0, ''), isTrue);
      },
    );
  });

  group('ChannelNotificationState', () {
    ChannelNotificationState state({
      MessagePosition? latest,
      required MessagePosition read,
    }) => ChannelNotificationState(
      channelId: 'c',
      latest: latest,
      readUpTo: read,
    );

    test('is unread when somebody wrote after the marker', () {
      expect(
        state(latest: at(20, 0, 'm2'), read: at(10, 0, 'm1')).hasUnread,
        isTrue,
      );
      expect(
        state(latest: at(10, 0, 'm1'), read: at(20, 0, 'm2')).hasUnread,
        isFalse,
      );
      expect(state(read: at(10, 0, '')).hasUnread, isFalse);
    });

    test('the same message is read whatever its two times say', () {
      // A message's time can be read back at another precision than its event
      // carried; the id is what says it is the same one.
      expect(
        state(latest: at(10, 500, 'm1'), read: at(10, 0, 'm1')).hasUnread,
        isFalse,
      );
    });
  });

  test('a mute holds until it ends, or for good without an end', () {
    final now = DateTime.utc(2026, 11, 29, 12);
    expect(const Mute().activeAt(now), isTrue);
    expect(
      Mute(until: now.add(const Duration(minutes: 1))).activeAt(now),
      isTrue,
    );
    expect(
      Mute(until: now.subtract(const Duration(minutes: 1))).activeAt(now),
      isFalse,
    );
  });
}
