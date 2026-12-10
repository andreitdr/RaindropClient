import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/network/notifications_api.dart';
import '../../../core/notifications/notification_host.dart';
import '../../../core/router/app_router.dart';
import '../../../core/storage/secure_store.dart';
import '../../channels/controllers/selected_channel_controller.dart';
import '../../chat/controllers/message_janitor.dart';
import '../../security/controllers/channel_groups.dart';
import '../../servers/controllers/servers_controller.dart';
import '../../servers/controllers/session_controller.dart';
import 'message_notifier.dart';
import 'notification_state.dart';

/// The push gateway a server names, as an address to add paths to; null for
/// anything but https. Each server names its own (its owner's choice, in its
/// handshake), so nothing about gateways is built into the app: a phone hands
/// its push token to the gateway of each server it has chosen to join, over
/// TLS, and that gateway learns nothing else.
Uri? pushGatewayOf(String? named) {
  if (named == null) return null;
  final url = Uri.tryParse(named.trim());
  if (url == null || url.scheme != 'https' || url.host.isEmpty) return null;
  return url.path.endsWith('/') ? url : url.replace(path: '${url.path}/');
}

/// Everything notifications need for the life of the app, watched once by
/// the app's root:
///
/// - every server the app knows is followed, whether or not it is on screen
///   — its session, its (hidden) event stream and its notification state —
///   so its dot and its notifications arrive;
/// - the platform is asked once for permission to notify;
/// - opening a notification opens its channel at its message;
/// - phones register with each server's push gateway;
/// - each server's encryption groups run ([channelGroupsProvider]) from the
///   start, not only once a channel is opened: this device's key packages go
///   up and Welcomes are taken, so a member who has opened nothing yet can
///   still be added to a new group, and read the first direct message sent
///   to them.
final notificationsBindingProvider = Provider<void>((ref) {
  final host = ref.read(notificationHostProvider);
  final binding = _NotificationsBinding(ref, host);

  final servers = ref.watch(serversControllerProvider);
  for (final server in servers) {
    // Watching is what keeps each one followed.
    final supported = ref.watch(
      notificationStateProvider(server.id).select((state) => state.supported),
    );
    if (supported) binding.serverSupported(server.id);
    ref.watch(channelGroupsProvider(server.id));
    ref.watch(messageJanitorProvider(server.id));
  }
  binding.forgetRemoved({for (final server in servers) server.id});

  ref.onDispose(binding.dispose);
});

class _NotificationsBinding {
  _NotificationsBinding(this._ref, this._host) {
    _subscriptions
      ..add(_host.taps.listen(_open))
      ..add(_host.pushTokenChanges.listen((_) => _registerAll()));
    unawaited(
      _host.takeLaunchTap().then((tap) {
        if (tap != null) _open(tap);
      }),
    );
  }

  static const _secureStore = SecureStore();

  final Ref _ref;
  final NotificationHost _host;
  final _subscriptions = <StreamSubscription<Object?>>[];

  /// Servers this run has set up pushes for (or is setting them up).
  final _registered = <String>{};
  Set<String> _known = {};
  bool _askedPermission = false;

  void serverSupported(String serverId) {
    if (!_askedPermission) {
      _askedPermission = true;
      unawaited(_host.requestPermission());
    }
    if (_host.receivesPushes && _registered.add(serverId)) {
      unawaited(_registerPush(serverId));
    }
  }

  /// A server removed from this device takes its push key with it.
  void forgetRemoved(Set<String> serverIds) {
    for (final removed in _known.difference(serverIds)) {
      _registered.remove(removed);
      unawaited(_host.removePushKey(removed));
      unawaited(_host.cancelServer(removed));
    }
    _known = serverIds;
  }

  void _open(NotificationTap tap) {
    final known = _ref
        .read(serversControllerProvider)
        .any((server) => server.id == tap.serverTag);
    if (!known) return;

    _ref.read(activeServerIdProvider.notifier).select(tap.serverTag);
    _ref.read(selectedChannelIdProvider.notifier).select(tap.channelId);
    _ref.read(pendingJumpProvider.notifier).state = PendingJump(
      serverId: tap.serverTag,
      channelId: tap.channelId,
      messageId: tap.messageId,
    );
    appRouter.go('/');
  }

  void _registerAll() {
    final servers = Set.of(_registered);
    for (final serverId in servers) {
      unawaited(_registerPush(serverId));
    }
  }

  /// Registers this phone for one server's pushes: the platform's token goes
  /// to the push gateway (which the server never sees it from), and the
  /// gateway's sealed token and a key of this device's own go to the server.
  /// The key is kept, so pushes already on their way still decrypt.
  Future<void> _registerPush(String serverId) async {
    try {
      final info = await _ref.read(serverInfoProvider(serverId).future);
      final named = info?.pushGatewayUrl;
      if (named == null) {
        debugPrint('notifications: $serverId does not push');
        return;
      }
      final gateway = pushGatewayOf(named);
      if (gateway == null) {
        debugPrint(
          'notifications: $serverId names $named as its push gateway, '
          'which is not an https address',
        );
        return;
      }
      final token = await _host.pushToken();
      if (token == null) {
        debugPrint('notifications: this device has no push token');
        return;
      }
      final session = await _ref.read(serverSessionProvider(serverId).future);
      if (session == null) return;

      final stored = await _secureStore.pushTarget(serverId);
      final key = stored?.key ?? _newKey();
      final gatewayToken = await _registerWithGateway(gateway, token);

      final server = _ref
          .read(serversControllerProvider)
          .where((s) => s.id == serverId)
          .firstOrNull;
      await _host.setPushKey(serverId, key, server?.displayName ?? 'Raindrop');
      await session.notificationsApi.registerPushTarget(
        session.token,
        platform: token.platform == 'apns'
            ? PushPlatform.apns
            : PushPlatform.fcm,
        gatewayToken: gatewayToken,
        payloadKey: key,
        tag: serverId,
      );
      await _secureStore.savePushTarget(serverId, key, gatewayToken);
      debugPrint('notifications: $serverId pushes to this device');
    } on Object catch (e) {
      // Pushes are a nicety on top of notifying while the app runs: a server
      // that cannot be registered with now is tried again next launch.
      _registered.remove(serverId);
      final reason = e is ApiException ? e.message : '$e';
      debugPrint('notifications: no pushes from $serverId: $reason');
    }
  }

  static Uint8List _newKey() {
    final random = Random.secure();
    return Uint8List.fromList(List.generate(32, (_) => random.nextInt(256)));
  }

  /// `POST <gateway>/v1/register`, answered with the sealed gateway token.
  static Future<String> _registerWithGateway(
    Uri gateway,
    PushToken token,
  ) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final request = await client.postUrl(gateway.resolve('v1/register'));
      request.headers.contentType = ContentType.json;
      request.write(
        jsonEncode({
          'platform': token.platform,
          'platform_token': token.token,
          'app_id': token.appId,
        }),
      );
      final response = await request.close().timeout(
        const Duration(seconds: 15),
      );
      final body = await response.transform(utf8.decoder).join();
      if (response.statusCode != HttpStatus.ok) {
        throw HttpException('the push gateway answered ${response.statusCode}');
      }
      final decoded = jsonDecode(body);
      final gatewayToken = decoded is Map ? decoded['gateway_token'] : null;
      if (gatewayToken is! String || gatewayToken.isEmpty) {
        throw const FormatException('the push gateway sent no token');
      }
      return gatewayToken;
    } finally {
      client.close();
    }
  }

  void dispose() {
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
  }
}
