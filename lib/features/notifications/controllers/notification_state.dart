import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/network/event_stream.dart';
import '../../../core/network/notifications_api.dart';
import '../../servers/controllers/live_sync.dart';
import '../../servers/controllers/session_controller.dart';
import 'message_notifier.dart';

/// This account's read markers and mutes on one server, as far as this
/// device knows them.
///
/// They live on the server, so every device of the account sees the same:
/// what is read or muted on one arrives on the others' event streams
/// (`read_markers_updated`, `mute_updated`) and is applied here.
@immutable
class ServerNotifications {
  const ServerNotifications({
    this.supported = false,
    this.channels = const {},
    this.serverMute,
  });

  /// The server keeps read markers and mutes (`notifications.v1`). An older
  /// one shows no dots and offers no mute.
  final bool supported;

  final Map<String, ChannelNotificationState> channels;
  final Mute? serverMute;

  DateTime get _now => DateTime.now().toUtc();

  /// The whole server's mute, while it lasts.
  Mute? get activeServerMute =>
      serverMute != null && serverMute!.activeAt(_now) ? serverMute : null;

  /// The channel's own mute, while it lasts.
  Mute? channelMute(String channelId) {
    final mute = channels[channelId]?.mute;
    return mute != null && mute.activeAt(_now) ? mute : null;
  }

  /// Whether nothing from [channelId] should reach the person: the channel,
  /// or the whole server, is muted.
  bool isQuiet(String channelId) =>
      activeServerMute != null || channelMute(channelId) != null;

  /// Whether the channel shows as unread: somebody else wrote after the
  /// marker, and it is not muted.
  bool channelUnread(String channelId) =>
      !isQuiet(channelId) && (channels[channelId]?.hasUnread ?? false);

  /// Whether the server shows as unread in the rail.
  bool get hasUnread =>
      activeServerMute == null &&
      channels.keys.any((channelId) => channelUnread(channelId));

  /// When the soonest mute ends, for re-evaluating then.
  DateTime? get nextMuteEnd {
    final ends =
        [
            serverMute?.until,
            for (final state in channels.values) state.mute?.until,
          ].whereType<DateTime>().where((until) => until.isAfter(_now)).toList()
          ..sort();
    return ends.firstOrNull;
  }

  ServerNotifications copyWith({
    Map<String, ChannelNotificationState>? channels,
    Mute? serverMute,
    bool clearServerMute = false,
  }) => ServerNotifications(
    supported: supported,
    channels: channels ?? this.channels,
    serverMute: clearServerMute ? null : (serverMute ?? this.serverMute),
  );
}

/// One server's notification state, kept for every server the app follows —
/// the rail's dots need it whether or not the server is open.
final notificationStateProvider =
    NotifierProvider.family<
      NotificationStateController,
      ServerNotifications,
      String
    >(NotificationStateController.new);

class NotificationStateController
    extends FamilyNotifier<ServerNotifications, String> {
  ServerSession? _session;
  Timer? _muteTimer;
  bool _loading = false;

  @override
  ServerNotifications build(String arg) {
    _session = null;
    _muteTimer?.cancel();
    ref.onDispose(() => _muteTimer?.cancel());

    final session = ref.watch(serverSessionProvider(arg)).valueOrNull;
    final info = ref.watch(serverInfoProvider(arg)).valueOrNull;
    if (session == null ||
        info == null ||
        !info.capabilities.contains(notificationsCapability)) {
      return const ServerNotifications();
    }
    _session = session;

    LiveSync(
      ref,
      serverId: arg,
      onEvent: _apply,
      resync: _resync,
      fallbackPoll: const Duration(seconds: 30),
    );
    unawaited(_resync());

    return const ServerNotifications(supported: true);
  }

  @override
  set state(ServerNotifications value) {
    super.state = value;
    _scheduleMuteEnd(value);
  }

  /// A mute ending changes what shows, with nothing arriving to say so.
  void _scheduleMuteEnd(ServerNotifications value) {
    _muteTimer?.cancel();
    final end = value.nextMuteEnd;
    if (end == null) return;
    _muteTimer = Timer(
      end.difference(DateTime.now().toUtc()) + const Duration(seconds: 1),
      () => state = state.copyWith(),
    );
  }

  Future<void> _resync() async {
    final session = _session;
    if (session == null || _loading) return;
    _loading = true;
    try {
      final read = await session.notificationsApi.state(session.token);
      state = ServerNotifications(
        supported: true,
        channels: read.channels,
        serverMute: read.serverMute,
      );
    } on ApiException catch (e) {
      debugPrint('notifications: could not read the state: ${e.message}');
    } finally {
      _loading = false;
    }
  }

  void _apply(ServerEvent event) {
    switch (event.type) {
      case ServerEventTypes.messageCreated:
        final message = event.proto.messageCreated;
        final channel = state.channels[message.channelId];
        if (channel == null) {
          // A channel this device has not heard of yet: read it all again.
          unawaited(_resync());
          return;
        }
        final position = MessagePosition.ofMessage(message);
        final mine = message.authorId == _session?.currentUser.userId;
        _setChannel(
          mine
              // Writing reads the channel; the server says so too.
              ? channel.copyWith(readUpTo: _later(channel.readUpTo, position))
              : channel.copyWith(latest: _later(channel.latest, position)),
        );
        if (!mine) {
          ref.read(messageNotifierProvider).onMessage(arg, message, state);
        }

      case ServerEventTypes.messageDeleted:
        final deleted = event.proto.messageDeleted;
        if (state.channels[deleted.channelId]?.latest?.messageId ==
            deleted.messageId) {
          unawaited(_resync());
        }

      case ServerEventTypes.readMarkersUpdated:
        final channels = {...state.channels};
        for (final marker in event.proto.readMarkersUpdated.markers) {
          final channel = channels[marker.channelId];
          if (channel == null) continue;
          channels[marker.channelId] = channel.copyWith(
            readUpTo: _later(
              channel.readUpTo,
              MessagePosition.fromProto(marker.readUpTo),
            ),
          );
          ref
              .read(messageNotifierProvider)
              .onChannelRead(arg, marker.channelId);
        }
        state = state.copyWith(channels: channels);

      case ServerEventTypes.muteUpdated:
        final update = event.proto.muteUpdated;
        final scope = NotificationScope.fromProto(update.scope);
        final mute = update.hasMute() ? Mute.fromProto(update.mute) : null;
        _setMuteLocally(scope, mute);

      // What this account can see may have changed.
      case ServerEventTypes.channelCreated ||
          ServerEventTypes.channelDeleted ||
          ServerEventTypes.memberRoles ||
          ServerEventTypes.roleUpdated ||
          ServerEventTypes.roleDeleted:
        unawaited(_resync());
    }
  }

  static MessagePosition _later(MessagePosition? a, MessagePosition b) =>
      a != null && a > b ? a : b;

  void _setChannel(ChannelNotificationState channel) => state = state.copyWith(
    channels: {...state.channels, channel.channelId: channel},
  );

  void _setMuteLocally(NotificationScope scope, Mute? mute) {
    if (scope.isServer) {
      state = mute == null
          ? state.copyWith(clearServerMute: true)
          : state.copyWith(serverMute: mute);
      return;
    }
    final channel = state.channels[scope.channelId];
    if (channel == null) return;
    _setChannel(
      mute == null
          ? channel.copyWith(clearMute: true)
          : channel.copyWith(mute: mute),
    );
  }

  // ── What the person does ─────────────────────────────────────────────────

  /// Marks [channelId] read up to [messageId], the newest message the person
  /// has seen there. Shown at once; the server's answer follows.
  Future<void> markChannelRead(String channelId, String messageId) async {
    final session = _session;
    final channel = state.channels[channelId];
    if (session == null || channel == null) return;

    if (channel.latest?.messageId == messageId) {
      _setChannel(channel.copyWith(readUpTo: channel.latest));
    }
    ref.read(messageNotifierProvider).onChannelRead(arg, channelId);

    try {
      final marker = await session.notificationsApi.markChannelRead(
        session.token,
        channelId: channelId,
        messageId: messageId,
      );
      final current = state.channels[channelId];
      if (current != null) {
        _setChannel(
          current.copyWith(readUpTo: _later(current.readUpTo, marker)),
        );
      }
    } on ApiException catch (e) {
      debugPrint('notifications: could not mark read: ${e.message}');
    }
  }

  /// Marks every channel on the server read.
  Future<void> markServerRead() async {
    final session = _session;
    if (session == null) return;
    state = state.copyWith(
      channels: {
        for (final MapEntry(:key, :value) in state.channels.entries)
          key: value.latest == null
              ? value
              : value.copyWith(readUpTo: _later(value.readUpTo, value.latest!)),
      },
    );
    ref.read(messageNotifierProvider).onServerRead(arg);
    try {
      await session.notificationsApi.markServerRead(session.token);
    } on ApiException catch (e) {
      debugPrint('notifications: could not mark the server read: ${e.message}');
    }
  }

  /// Mutes [scope] for [duration], or until turned off when it is null.
  Future<void> mute(NotificationScope scope, Duration? duration) => _setMute(
    scope,
    Mute(until: duration == null ? null : DateTime.now().toUtc().add(duration)),
  );

  Future<void> unmute(NotificationScope scope) => _setMute(scope, null);

  Future<void> _setMute(NotificationScope scope, Mute? mute) async {
    final session = _session;
    if (session == null) return;
    final before = state;
    _setMuteLocally(scope, mute);
    try {
      await session.notificationsApi.setMute(
        session.token,
        scope: scope,
        mute: mute,
      );
    } on ApiException {
      state = before;
      rethrow;
    }
  }
}

typedef ChannelRef = ({String serverId, String channelId});

/// Whether a channel shows its unread dot.
final channelUnreadProvider = Provider.family<bool, ChannelRef>(
  (ref, channel) => ref.watch(
    notificationStateProvider(channel.serverId)
        .select((state) => state.channelUnread(channel.channelId)),
  ),
);

/// Whether a server shows its unread dot in the rail.
final serverUnreadProvider = Provider.family<bool, String>(
  (ref, serverId) => ref.watch(
    notificationStateProvider(serverId).select((state) => state.hasUnread),
  ),
);
