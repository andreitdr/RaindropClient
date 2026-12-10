import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/crypto/message_payload.dart';
import '../../../core/network/grpc/protocol.dart' as pb;
import '../../../core/network/text_messages_api.dart';
import '../../../core/notifications/notification_host.dart';
import '../../../core/platform/app_lifecycle.dart';
import '../../channels/controllers/channels_controller.dart';
import '../../identity/controllers/app_lock.dart';
import '../../security/controllers/channel_groups.dart';
import '../../servers/controllers/servers_controller.dart';
import '../../servers/controllers/session_controller.dart';
import '../../servers/controllers/user_lookup.dart';
import 'notification_state.dart';

/// The platform's notifications, swappable in tests.
final notificationHostProvider = Provider<NotificationHost>(
  (_) => createNotificationHost(),
);

/// The channel the person is reading right now: open in the chat pane, and
/// scrolled to its newest message. Set by the chat pane; null when no channel
/// is being read that way. A message there needs no notification.
final readingChannelProvider = StateProvider<ChannelRef?>((_) => null);

/// Where to open next, from a notification the person opened: the chat pane
/// for that channel scrolls to the message and lights it up, then clears it.
final pendingJumpProvider = StateProvider<PendingJump?>((_) => null);

@immutable
class PendingJump {
  const PendingJump({
    required this.serverId,
    required this.channelId,
    this.messageId,
  });

  final String serverId;
  final String channelId;

  /// Null to open the channel at its newest message.
  final String? messageId;
}

/// Whether a message that arrived mentions the person. Only this device can
/// tell: it is inside the encryption.
final mentionsYouProvider =
    Provider<Future<bool> Function(String serverId, pb.ChannelMessage message)>(
      (ref) => (serverId, message) async {
        final wire = ChannelMessage.fromProto(message);
        final ciphertext = wire.ciphertext;
        final epoch = wire.epoch;
        if (ciphertext == null || epoch == null) return false;
        final me = ref
            .read(serverSessionProvider(serverId))
            .valueOrNull
            ?.currentUser
            .userId;
        final groups = await ref.read(channelGroupsProvider(serverId).future);
        final bytes = await groups?.decrypt(
          channelId: wire.channelId,
          messageId: wire.messageId,
          sentAt: wire.sentAtUtc,
          ciphertext: ciphertext,
          epoch: epoch,
          authorId: wire.authorId,
          senderDeviceId: wire.senderDeviceId,
          expiresAt: wire.expiresAtUtc,
        );
        final payload = bytes == null ? null : MessagePayload.tryDecode(bytes);
        return payload?.mentions.any((m) => m.userId == me) ?? false;
      },
    );

/// Shows the operating system's notification for each message the person
/// should hear about while the app is running — on a desktop that is every
/// one, since the app keeps running with its window closed; on a phone, until
/// the system suspends the app, after which the server pushes instead.
final messageNotifierProvider = Provider<MessageNotifier>(MessageNotifier.new);

class MessageNotifier {
  MessageNotifier(this._ref);

  final Ref _ref;

  NotificationHost get _host => _ref.read(notificationHostProvider);

  /// Somebody else's message arrived on [serverId].
  void onMessage(
    String serverId,
    pb.ChannelMessage message,
    ServerNotifications state,
  ) {
    if (state.isQuiet(message.channelId)) return;
    if (_isBeingRead(serverId, message.channelId)) return;
    unawaited(_show(serverId, message));
  }

  /// The channel was read here or on another device: what is shown for it is
  /// stale.
  void onChannelRead(String serverId, String channelId) =>
      unawaited(_host.cancelChannel(serverId, channelId));

  void onServerRead(String serverId) => unawaited(_host.cancelServer(serverId));

  bool _isBeingRead(String serverId, String channelId) {
    final reading = _ref.read(readingChannelProvider);
    return isForeground(_ref.read(appLifecycleProvider)) &&
        reading?.serverId == serverId &&
        reading?.channelId == channelId;
  }

  /// How long a notification waits to find out whether it is a mention.
  static const _mentionPatience = Duration(seconds: 2);

  Future<bool> _mentionsYou(String serverId, pb.ChannelMessage message) async {
    try {
      return await _ref
          .read(mentionsYouProvider)(serverId, message)
          .timeout(_mentionPatience, onTimeout: () => false);
    } on Object catch (e) {
      debugPrint('notifications: is it a mention: $e');
      return false;
    }
  }

  Future<void> _show(String serverId, pb.ChannelMessage message) async {
    final server = _ref
        .read(serversControllerProvider)
        .where((s) => s.id == serverId)
        .firstOrNull;
    if (server == null) return;

    // The names are best-effort: a notification with an id in it is still
    // better than none.
    String authorName = message.authorId.split('-').first;
    String channelName = 'channel';
    var direct = false;
    try {
      final author = await _ref.read(
        userLookupProvider((serverId: serverId, userId: message.authorId))
            .future,
      );
      authorName = author?.username ?? authorName;
      final channels = await _ref.read(channelsProvider(serverId).future);
      final channel = channels
          .where((c) => c.id == message.channelId)
          .firstOrNull;
      channelName = channel?.name ?? channelName;
      direct = channel?.isDirect ?? false;
    } on Object catch (e) {
      debugPrint('notifications: names for a notification: $e');
    }

    // Locked, the app shows nothing of what it holds, outside it least of all,
    // and so does not look either.
    final concealed = !_ref.read(appLockProvider);
    final mentionsYou = !concealed && await _mentionsYou(serverId, message);

    await _host.show(
      MessageNotification(
        serverTag: serverId,
        serverName: server.displayName,
        channelId: message.channelId,
        channelName: channelName,
        direct: direct,
        messageId: message.messageId,
        authorName: authorName,
        mentionsYou: mentionsYou,
        // Asked again: it may have been locked meanwhile.
        concealed: concealed || !_ref.read(appLockProvider),
      ),
    );
  }
}
