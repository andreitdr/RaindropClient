import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/core/network/notifications_api.dart';
import 'package:raindrop_client/features/notifications/controllers/notification_state.dart';
import 'package:raindrop_client/features/notifications/controllers/notifications_binding.dart';

MessagePosition at(int seconds, String id) =>
    MessagePosition(seconds: seconds, nanos: 0, messageId: id);

ChannelNotificationState channel(String id, {bool unread = true, Mute? mute}) =>
    ChannelNotificationState(
      channelId: id,
      latest: at(20, 'new'),
      readUpTo: unread ? at(10, 'old') : at(20, 'new'),
      mute: mute,
    );

DateTime get later => DateTime.now().toUtc().add(const Duration(hours: 1));
DateTime get earlier =>
    DateTime.now().toUtc().subtract(const Duration(hours: 1));

void main() {
  test('an unread channel shows, and so does its server', () {
    final state = ServerNotifications(
      supported: true,
      channels: {'a': channel('a'), 'b': channel('b', unread: false)},
    );
    expect(state.channelUnread('a'), isTrue);
    expect(state.channelUnread('b'), isFalse);
    expect(state.hasUnread, isTrue);
  });

  test('a muted channel shows no dot, and does not light up its server', () {
    final state = ServerNotifications(
      supported: true,
      channels: {'a': channel('a', mute: const Mute())},
    );
    expect(state.isQuiet('a'), isTrue);
    expect(state.channelUnread('a'), isFalse);
    expect(state.hasUnread, isFalse);
  });

  test('a muted server is quiet in every channel', () {
    final state = ServerNotifications(
      supported: true,
      channels: {'a': channel('a'), 'b': channel('b')},
      serverMute: Mute(until: later),
    );
    expect(state.isQuiet('a'), isTrue);
    expect(state.isQuiet('b'), isTrue);
    expect(state.hasUnread, isFalse);
  });

  test('a mute that has ended no longer counts', () {
    final state = ServerNotifications(
      supported: true,
      channels: {'a': channel('a', mute: Mute(until: earlier))},
      serverMute: Mute(until: earlier),
    );
    expect(state.isQuiet('a'), isFalse);
    expect(state.channelUnread('a'), isTrue);
    expect(state.activeServerMute, isNull);
  });

  test('the soonest mute still running is when to look again', () {
    final soon = DateTime.now().toUtc().add(const Duration(minutes: 5));
    final state = ServerNotifications(
      supported: true,
      channels: {
        'a': channel('a', mute: Mute(until: later)),
        'b': channel('b', mute: Mute(until: soon)),
        'c': channel('c', mute: Mute(until: earlier)),
        'd': channel('d', mute: const Mute()),
      },
    );
    expect(state.nextMuteEnd, soon);
  });

  test('the push gateway is whichever https address the server names', () {
    expect(
      pushGatewayOf('https://push.example.org')
          ?.resolve('v1/register')
          .toString(),
      'https://push.example.org/v1/register',
    );
    expect(
      pushGatewayOf('https://example.org/push/')
          ?.resolve('v1/register')
          .toString(),
      'https://example.org/push/v1/register',
    );
    expect(pushGatewayOf('http://push.example.org'), isNull);
    expect(pushGatewayOf('not a url'), isNull);
    expect(pushGatewayOf(null), isNull);
  });
}
