import 'dart:typed_data';

import 'package:protobuf/well_known_types/google/protobuf/timestamp.pb.dart';

import 'grpc/protocol.dart' as pb;
import 'grpc/wire.dart';
import 'raindrop_channel.dart';

/// The server's capability for read markers, mutes, hidden event streams and
/// phone pushes (`NotificationService`).
const notificationsCapability = 'notifications.v1';

/// The server's capability for reading history around a message and forward
/// from a cursor.
const historyAroundCapability = 'history.around.v1';

/// A place in a channel's timeline, compared the way the server orders it: by
/// time, then by message id as text. Kept as the wire's seconds and nanos
/// rather than a [DateTime], which would round them, so two positions read
/// from the server compare exactly as the server compares them.
class MessagePosition implements Comparable<MessagePosition> {
  const MessagePosition({
    required this.seconds,
    required this.nanos,
    required this.messageId,
  });

  /// Where [message] sits.
  factory MessagePosition.ofMessage(pb.ChannelMessage message) =>
      MessagePosition.fromTimestamp(message.sentAt, message.messageId);

  factory MessagePosition.fromTimestamp(Timestamp time, String messageId) =>
      MessagePosition(
        seconds: time.seconds.toInt(),
        nanos: time.nanos,
        messageId: messageId,
      );

  factory MessagePosition.fromProto(pb.MessagePosition m) =>
      MessagePosition.fromTimestamp(m.sentAt, m.messageId);

  final int seconds;
  final int nanos;

  /// Empty for a place no message set (the account's floor).
  final String messageId;

  DateTime get time => DateTime.fromMicrosecondsSinceEpoch(
    seconds * 1000000 + nanos ~/ 1000,
    isUtc: true,
  );

  @override
  int compareTo(MessagePosition other) {
    if (seconds != other.seconds) return seconds.compareTo(other.seconds);
    if (nanos != other.nanos) return nanos.compareTo(other.nanos);
    return messageId.compareTo(other.messageId);
  }

  bool operator >(MessagePosition other) => compareTo(other) > 0;

  @override
  bool operator ==(Object other) =>
      other is MessagePosition && compareTo(other) == 0;

  @override
  int get hashCode => Object.hash(seconds, nanos, messageId);
}

/// A mute in force: until [until], or until it is turned off when null.
class Mute {
  const Mute({this.until});

  factory Mute.fromProto(pb.Mute m) =>
      Mute(until: m.hasUntil() ? Wire.time(m.until) : null);

  final DateTime? until;

  /// Whether it still holds at [now]. The server has already left out mutes
  /// that ended, but one can end while the app is open.
  bool activeAt(DateTime now) => until == null || until!.isAfter(now);

  pb.Mute toProto() =>
      pb.Mute(until: until == null ? null : Timestamp.fromDateTime(until!));
}

/// What a mute covers: one channel, or the whole server when [channelId] is
/// null.
class NotificationScope {
  const NotificationScope.channel(String this.channelId);
  const NotificationScope.server() : channelId = null;

  factory NotificationScope.fromProto(pb.NotificationScope m) =>
      m.hasChannelId()
      ? NotificationScope.channel(m.channelId)
      : const NotificationScope.server();

  final String? channelId;

  bool get isServer => channelId == null;

  pb.NotificationScope toProto() => isServer
      ? pb.NotificationScope(server: pb.ServerScope())
      : pb.NotificationScope(channelId: channelId);
}

/// One channel, as this account's notifications see it.
class ChannelNotificationState {
  const ChannelNotificationState({
    required this.channelId,
    required this.readUpTo,
    this.latest,
    this.mute,
  });

  factory ChannelNotificationState.fromProto(pb.ChannelNotificationState m) =>
      ChannelNotificationState(
        channelId: m.channelId,
        latest: m.hasLatest() ? MessagePosition.fromProto(m.latest) : null,
        readUpTo: MessagePosition.fromProto(m.readUpTo),
        mute: m.hasMute() ? Mute.fromProto(m.mute) : null,
      );

  final String channelId;

  /// The newest message somebody else wrote, or null for none.
  final MessagePosition? latest;
  final MessagePosition readUpTo;
  final Mute? mute;

  /// Whether somebody else wrote something after [readUpTo].
  bool get hasUnread {
    final newest = latest;
    if (newest == null) return false;
    // The same message read back from two places is read, whatever its time.
    if (newest.messageId == readUpTo.messageId) return false;
    return newest > readUpTo;
  }

  ChannelNotificationState copyWith({
    MessagePosition? latest,
    MessagePosition? readUpTo,
    Mute? mute,
    bool clearMute = false,
  }) => ChannelNotificationState(
    channelId: channelId,
    latest: latest ?? this.latest,
    readUpTo: readUpTo ?? this.readUpTo,
    mute: clearMute ? null : (mute ?? this.mute),
  );
}

/// This account's notification state on one server.
class NotificationState {
  const NotificationState({required this.channels, this.serverMute});

  factory NotificationState.fromProto(pb.GetNotificationStateResponse m) =>
      NotificationState(
        serverMute: m.hasServerMute() ? Mute.fromProto(m.serverMute) : null,
        channels: {
          for (final channel in m.channels)
            channel.channelId: ChannelNotificationState.fromProto(channel),
        },
      );

  final Map<String, ChannelNotificationState> channels;
  final Mute? serverMute;
}

/// Which push service a phone is reached through.
enum PushPlatform { apns, fcm }

/// `raindrop.v1.NotificationService`: this account's read markers and mutes
/// on one server, and where the server pushes to this device.
class NotificationsApi {
  NotificationsApi(this._channel)
    : _service = pb.NotificationServiceClient(_channel.channel);

  final RaindropChannel _channel;
  final pb.NotificationServiceClient _service;

  Future<NotificationState> state(String token) async =>
      NotificationState.fromProto(
        await _channel.call(
          (o) => _service.getNotificationState(
            pb.GetNotificationStateRequest(),
            options: o,
          ),
          token: token,
        ),
      );

  /// Moves this account's marker in [channelId] up to [messageId] (never
  /// back), and returns where it is now.
  Future<MessagePosition> markChannelRead(
    String token, {
    required String channelId,
    required String messageId,
  }) async => MessagePosition.fromProto(
    (await _channel.call(
      (o) => _service.markChannelRead(
        pb.MarkChannelReadRequest(channelId: channelId, messageId: messageId),
        options: o,
      ),
      token: token,
    )).marker.readUpTo,
  );

  /// Moves every marker up to its channel's newest message, and returns the
  /// ones that moved, by channel.
  Future<Map<String, MessagePosition>> markServerRead(String token) async {
    final response = await _channel.call(
      (o) => _service.markServerRead(pb.MarkServerReadRequest(), options: o),
      token: token,
    );
    return {
      for (final marker in response.markers)
        marker.channelId: MessagePosition.fromProto(marker.readUpTo),
    };
  }

  /// Mutes [scope] for this account, or unmutes it when [mute] is null.
  Future<void> setMute(
    String token, {
    required NotificationScope scope,
    Mute? mute,
  }) => _channel.call(
    (o) => _service.setMute(
      pb.SetMuteRequest(scope: scope.toProto(), mute: mute?.toProto()),
      options: o,
    ),
    token: token,
  );

  /// Has the server push to this device while it has no event stream open.
  Future<void> registerPushTarget(
    String token, {
    required PushPlatform platform,
    required String gatewayToken,
    required Uint8List payloadKey,
    required String tag,
  }) => _channel.call(
    (o) => _service.registerPushTarget(
      pb.RegisterPushTargetRequest(
        platform: switch (platform) {
          PushPlatform.apns => pb.PushPlatform.PUSH_PLATFORM_APNS,
          PushPlatform.fcm => pb.PushPlatform.PUSH_PLATFORM_FCM,
        },
        gatewayToken: gatewayToken,
        payloadKey: payloadKey,
        tag: tag,
      ),
      options: o,
    ),
    token: token,
  );

  Future<void> unregisterPushTarget(String token) => _channel.call(
    (o) => _service.unregisterPushTarget(
      pb.UnregisterPushTargetRequest(),
      options: o,
    ),
    token: token,
  );
}
