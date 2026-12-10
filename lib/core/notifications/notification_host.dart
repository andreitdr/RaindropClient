/// The operating system's notifications: showing one for a message, taking
/// down a channel's when it is read, and hearing which one the person opened.
///
/// Written by hand per runner, like the tray and the call surfaces, over the
/// one channel `raindrop/notifications`: `macos/Runner/Notifications.swift`,
/// `windows/runner/notifications.cpp`, `linux/runner/notifications.cc`,
/// `android/.../MessageNotifications.kt` and `ios/Runner/Notifications.swift`.
/// On phones the same channel also hands over the push token, and the key
/// each server's pushes are encrypted with, which the platform's own push
/// handler (no Dart running) decrypts them with.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';

import '../platform/platform_info.dart';

/// One message to tell the person about. Says who wrote where, never what:
/// messages are end-to-end encrypted, and a notification is shown outside
/// the app's lock.
class MessageNotification {
  const MessageNotification({
    required this.serverTag,
    required this.serverName,
    required this.channelId,
    required this.channelName,
    required this.messageId,
    required this.authorName,
    this.direct = false,
    this.mentionsYou = false,
    this.concealed = false,
  });

  /// Which server: the app's own id for it ([ServerProfile.id]).
  final String serverTag;
  final String serverName;
  final String channelId;
  final String channelName;
  final String messageId;
  final String authorName;

  /// Written to the person in a direct channel: [channelName] means nothing.
  final bool direct;

  /// The message mentions the person, which is all a notification says of it.
  final bool mentionsYou;

  /// The app is locked: say only that something arrived.
  final bool concealed;

  String get title => concealed ? 'Raindrop' : authorName;

  String get body => concealed
      ? 'New message'
      : direct
      ? 'Direct message · $serverName'
      : mentionsYou
      ? 'Mentioned you in #$channelName · $serverName'
      : '#$channelName · $serverName';

  Map<String, Object?> toMap() => {
    'serverTag': serverTag,
    'channelId': channelId,
    'messageId': messageId,
    'title': title,
    'body': body,
  };
}

/// The person opened a notification.
class NotificationTap {
  const NotificationTap({
    required this.serverTag,
    required this.channelId,
    this.messageId,
  });

  /// What the platform sent, or null for something this build cannot read.
  static NotificationTap? fromMap(Object? map) {
    if (map is! Map) return null;
    final serverTag = map['serverTag'];
    final channelId = map['channelId'];
    final messageId = map['messageId'];
    if (serverTag is! String || channelId is! String) return null;
    return NotificationTap(
      serverTag: serverTag,
      channelId: channelId,
      messageId: messageId is String && messageId.isNotEmpty ? messageId : null,
    );
  }

  final String serverTag;
  final String channelId;

  /// The message to open at; null to open the channel at its newest.
  final String? messageId;
}

/// Where a phone's pushes reach it: which service, and its token there.
class PushToken {
  const PushToken({
    required this.platform,
    required this.token,
    required this.appId,
  });

  static PushToken? fromMap(Object? map) {
    if (map is! Map) return null;
    final platform = map['platform'];
    final token = map['token'];
    final appId = map['appId'];
    if (platform is! String || token is! String || token.isEmpty) return null;
    return PushToken(
      platform: platform,
      token: token,
      appId: appId is String ? appId : '',
    );
  }

  /// `apns` or `fcm`.
  final String platform;
  final String token;

  /// The app's bundle id or package name, which the gateway pushes to.
  final String appId;
}

/// The platform's notifications. Every method is safe to call on any
/// platform and never throws: a notification that cannot be shown is not
/// worth failing anything over.
abstract class NotificationHost {
  /// Asks for permission to notify, where the platform asks; answers whether
  /// it is granted.
  Future<bool> requestPermission();

  Future<void> show(MessageNotification notification);

  /// Takes down what is shown for one channel.
  Future<void> cancelChannel(String serverTag, String channelId);

  /// Takes down everything shown for one server.
  Future<void> cancelServer(String serverTag);

  /// Notifications the person opened while the app was running.
  Stream<NotificationTap> get taps;

  /// The notification the app was launched from, once; null when it was not.
  Future<NotificationTap?> takeLaunchTap();

  /// Whether this platform is pushed to (phones), as opposed to notifying
  /// only while the app runs.
  bool get receivesPushes;

  /// The push token, once the platform has one; null where nothing pushes.
  Future<PushToken?> pushToken();

  /// A new push token, when the platform rotates it.
  Stream<PushToken> get pushTokenChanges;

  /// Hands the platform's push handler what it needs to read one server's
  /// pushes: the key they are encrypted with, and the server's name to show.
  Future<void> setPushKey(String serverTag, Uint8List key, String serverName);

  Future<void> removePushKey(String serverTag);
}

/// A host that shows nothing: for tests, and platforms without one.
class InactiveNotificationHost implements NotificationHost {
  const InactiveNotificationHost();

  @override
  Future<bool> requestPermission() async => false;

  @override
  Future<void> show(MessageNotification notification) async {}

  @override
  Future<void> cancelChannel(String serverTag, String channelId) async {}

  @override
  Future<void> cancelServer(String serverTag) async {}

  @override
  Stream<NotificationTap> get taps => const Stream.empty();

  @override
  Future<NotificationTap?> takeLaunchTap() async => null;

  @override
  bool get receivesPushes => false;

  @override
  Future<PushToken?> pushToken() async => null;

  @override
  Stream<PushToken> get pushTokenChanges => const Stream.empty();

  @override
  Future<void> setPushKey(
    String serverTag,
    Uint8List key,
    String serverName,
  ) async {}

  @override
  Future<void> removePushKey(String serverTag) async {}
}

/// The host every runner answers, over `raindrop/notifications`.
class ChannelNotificationHost implements NotificationHost {
  ChannelNotificationHost({required this.receivesPushes});

  static const _channel = MethodChannel('raindrop/notifications');

  static final _taps = StreamController<NotificationTap>.broadcast();
  static final _tokens = StreamController<PushToken>.broadcast();
  static bool _listening = false;

  @override
  final bool receivesPushes;

  static void _listen() {
    if (_listening) return;
    _listening = true;
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'tap':
          final tap = NotificationTap.fromMap(call.arguments);
          if (tap != null) _taps.add(tap);
        case 'pushToken':
          final token = PushToken.fromMap(call.arguments);
          if (token != null) _tokens.add(token);
      }
    });
  }

  Future<T?> _invoke<T>(String method, [Object? arguments]) async {
    _listen();
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Future<bool> requestPermission() async =>
      await _invoke<bool>('requestPermission') ?? false;

  @override
  Future<void> show(MessageNotification notification) =>
      _invoke<void>('show', notification.toMap());

  @override
  Future<void> cancelChannel(String serverTag, String channelId) =>
      _invoke<void>('cancelChannel', {
        'serverTag': serverTag,
        'channelId': channelId,
      });

  @override
  Future<void> cancelServer(String serverTag) =>
      _invoke<void>('cancelServer', {'serverTag': serverTag});

  @override
  Stream<NotificationTap> get taps {
    _listen();
    return _taps.stream;
  }

  @override
  Future<NotificationTap?> takeLaunchTap() async =>
      NotificationTap.fromMap(await _invoke<Object?>('takeLaunchTap'));

  @override
  Future<PushToken?> pushToken() async => receivesPushes
      ? PushToken.fromMap(await _invoke<Object?>('pushToken'))
      : null;

  @override
  Stream<PushToken> get pushTokenChanges {
    _listen();
    return _tokens.stream;
  }

  @override
  Future<void> setPushKey(String serverTag, Uint8List key, String serverName) =>
      _invoke<void>('setPushKey', {
        'serverTag': serverTag,
        'key': base64Encode(key),
        'serverName': serverName,
      });

  @override
  Future<void> removePushKey(String serverTag) =>
      _invoke<void>('removePushKey', {'serverTag': serverTag});
}

/// The host for the platform this build runs on.
NotificationHost createNotificationHost() => switch (currentPlatform) {
  RaindropPlatform.android ||
  RaindropPlatform.ios => ChannelNotificationHost(receivesPushes: true),
  RaindropPlatform.macos ||
  RaindropPlatform.windows ||
  RaindropPlatform.linux => ChannelNotificationHost(receivesPushes: false),
  _ => const InactiveNotificationHost(),
};
