import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:protobuf/well_known_types/google/protobuf/timestamp.pb.dart';
import 'package:raindrop_client/core/models/server_profile.dart';
import 'package:raindrop_client/core/network/grpc/protocol.dart' as pb;
import 'package:raindrop_client/core/network/notifications_api.dart';
import 'package:raindrop_client/core/notifications/notification_host.dart';
import 'package:raindrop_client/core/platform/app_lifecycle.dart';
import 'package:raindrop_client/features/channels/controllers/channels_controller.dart';
import 'package:raindrop_client/features/channels/models/channel.dart';
import 'package:raindrop_client/features/identity/controllers/app_lock.dart';
import 'package:raindrop_client/features/notifications/controllers/message_notifier.dart';
import 'package:raindrop_client/features/notifications/controllers/notification_state.dart';
import 'package:raindrop_client/features/servers/controllers/servers_controller.dart';
import 'package:raindrop_client/features/servers/controllers/user_lookup.dart';

/// Records what would have been shown and taken down.
class _RecordingHost extends InactiveNotificationHost {
  final shown = <MessageNotification>[];
  final cancelled = <String>[];

  @override
  Future<void> show(MessageNotification notification) async =>
      shown.add(notification);

  @override
  Future<void> cancelChannel(String serverTag, String channelId) async =>
      cancelled.add('$serverTag/$channelId');
}

class _Servers extends ServersController {
  @override
  List<ServerProfile> build() => const [
    ServerProfile(id: 's1', host: 'h', port: 1, displayName: 'Home'),
  ];
}

class _Channels extends ChannelsController {
  @override
  Future<List<Channel>> build(String serverId) async => const [
    Channel(id: 'c1', name: 'general', type: ChannelType.text),
  ];
}

class _Lock extends AppLock {
  _Lock(this.unlocked);

  final bool unlocked;

  @override
  bool build() => unlocked;
}

pb.ChannelMessage message() => pb.ChannelMessage(
  messageId: 'm1',
  channelId: 'c1',
  authorId: 'aaaaaaaa-0000-0000-0000-000000000000',
  sentAt: Timestamp.fromDateTime(DateTime.utc(2026, 11, 29)),
);

const _state = ServerNotifications(
  supported: true,
  channels: {
    'c1': ChannelNotificationState(
      channelId: 'c1',
      readUpTo: MessagePosition(seconds: 0, nanos: 0, messageId: ''),
    ),
  },
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _RecordingHost host;

  ProviderContainer container({
    bool unlocked = true,
    Future<bool> Function()? mentionsYou,
  }) {
    host = _RecordingHost();
    final container = ProviderContainer(
      overrides: [
        notificationHostProvider.overrideWithValue(host),
        serversControllerProvider.overrideWith(_Servers.new),
        channelsProvider.overrideWith(_Channels.new),
        userLookupProvider.overrideWith((ref, who) async => null),
        appLockProvider.overrideWith(() => _Lock(unlocked)),
        mentionsYouProvider.overrideWithValue(
          (_, _) => mentionsYou?.call() ?? Future.value(false),
        ),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  Future<void> settle() => pumpEventQueue();

  test('a message nobody is reading is shown: who wrote where', () async {
    final c = container();
    c.read(messageNotifierProvider).onMessage('s1', message(), _state);
    await settle();

    final shown = host.shown.single;
    expect(shown.serverTag, 's1');
    expect(shown.channelId, 'c1');
    expect(shown.messageId, 'm1');
    expect(shown.title, 'aaaaaaaa');
    expect(shown.body, '#general · Home');
  });

  test('a message that mentions the person says so', () async {
    final c = container(mentionsYou: () async => true);
    c.read(messageNotifierProvider).onMessage('s1', message(), _state);
    await pumpEventQueue();

    expect(host.shown.single.body, 'Mentioned you in #general · Home');
  });

  test('one that cannot be read is shown all the same', () async {
    final c = container(
      mentionsYou: () => Future<bool>.error(StateError('no key')),
    );
    c.read(messageNotifierProvider).onMessage('s1', message(), _state);
    await pumpEventQueue();

    expect(host.shown.single.body, '#general · Home');
  });

  test('locked, nobody looks whether it is a mention', () async {
    var looked = false;
    final c = container(
      unlocked: false,
      mentionsYou: () async => looked = true,
    );
    c.read(messageNotifierProvider).onMessage('s1', message(), _state);
    await pumpEventQueue();

    expect(looked, isFalse);
    expect(host.shown.single.body, 'New message');
  });

  test('a message in the channel being read is not', () async {
    final c = container();
    c.read(appLifecycleProvider.notifier).setState(AppLifecycleState.resumed);
    c.read(readingChannelProvider.notifier).state = (
      serverId: 's1',
      channelId: 'c1',
    );
    c.read(messageNotifierProvider).onMessage('s1', message(), _state);
    await settle();

    expect(host.shown, isEmpty);
  });

  test(
    'the same channel open with the app in the background still notifies',
    () async {
      final c = container();
      c.read(appLifecycleProvider.notifier).setState(AppLifecycleState.paused);
      c.read(readingChannelProvider.notifier).state = (
        serverId: 's1',
        channelId: 'c1',
      );
      c.read(messageNotifierProvider).onMessage('s1', message(), _state);
      await settle();

      expect(host.shown, hasLength(1));
    },
  );

  test('a muted channel or server says nothing', () async {
    final c = container();
    final notifier = c.read(messageNotifierProvider);
    notifier.onMessage(
      's1',
      message(),
      _state.copyWith(serverMute: const Mute()),
    );
    notifier.onMessage(
      's1',
      message(),
      ServerNotifications(
        supported: true,
        channels: {'c1': _state.channels['c1']!.copyWith(mute: const Mute())},
      ),
    );
    await settle();

    expect(host.shown, isEmpty);
  });

  test('locked, it says only that something arrived', () async {
    final c = container(unlocked: false);
    c.read(messageNotifierProvider).onMessage('s1', message(), _state);
    await settle();

    expect(host.shown.single.title, 'Raindrop');
    expect(host.shown.single.body, 'New message');
  });

  test('reading a channel takes its notifications down', () {
    final c = container();
    c.read(messageNotifierProvider).onChannelRead('s1', 'c1');
    expect(host.cancelled, ['s1/c1']);
  });

  test('a tap from the platform is read leniently', () {
    final tap = NotificationTap.fromMap({
      'serverTag': 's1',
      'channelId': 'c1',
      'messageId': '',
    });
    expect(tap?.messageId, isNull);
    expect(NotificationTap.fromMap({'channelId': 'c1'}), isNull);
  });
}
