import 'dart:typed_data';

import 'bridge/api/device_sync.dart' as rust;
import 'mls_crypto_engine.dart';

/// This device's sync key: the [secret] it keeps, and the [publicKey] the
/// person's other devices know it by.
class SyncKey {
  const SyncKey({required this.secret, required this.publicKey});

  final Uint8List secret;
  final Uint8List publicKey;

  static Future<SyncKey> generate() => guardCrypto(() async {
    final pair = await rust.newSyncKey();
    return SyncKey(secret: pair.secret, publicKey: pair.publicKey);
  });
}

/// A one-time secret that lets a device being paired introduce itself.
Future<Uint8List> newSyncTicket() => guardCrypto(rust.newSyncTicket);

/// What the devices holding [root] recognise each other by on a network, on
/// the day [at] is in (UTC). It tells nobody else anything.
Future<Uint8List> syncTag(Uint8List root, DateTime at) => guardCrypto(
  () => rust.syncTag(
    root: root,
    day: at.millisecondsSinceEpoch ~/ Duration.millisecondsPerDay,
  ),
);

/// What arriving bytes came to.
typedef ChannelReceived = ({
  List<Uint8List> frames,
  Uint8List reply,
  Uint8List? peerKey,
});

/// One side of an encrypted connection between two of the person's devices
/// (`RaindropCrypto/docs/device-sync.md`): only a device holding the same root
/// gets an answer, and [ChannelReceived.peerKey] says which device it is —
/// which the caller has to compare with the ones the person approved.
///
/// It moves no bytes itself. Calls must not overlap, since each message builds
/// on the one before; after an error it is finished.
class DeviceChannel {
  DeviceChannel._(this._channel);

  final rust.SyncChannel _channel;

  /// The side that connected. Send [opening] first.
  static Future<DeviceChannel> dial({
    required Uint8List root,
    required Uint8List key,
  }) => guardCrypto(
    () async =>
        DeviceChannel._(await rust.SyncChannel.dial(root: root, key: key)),
  );

  /// The side that was connected to.
  static Future<DeviceChannel> listen({
    required Uint8List root,
    required Uint8List key,
  }) => guardCrypto(
    () async =>
        DeviceChannel._(await rust.SyncChannel.listen(root: root, key: key)),
  );

  Future<Uint8List> opening() => guardCrypto(_channel.opening);

  Future<ChannelReceived> receive(Uint8List bytes) => guardCrypto(() async {
    final received = await _channel.receive(bytes: bytes);
    return (
      frames: received.frames,
      reply: received.reply,
      peerKey: received.peerKey,
    );
  });

  Future<Uint8List> send(Uint8List frame) =>
      guardCrypto(() => _channel.send(frame: frame));

  void dispose() => _channel.dispose();
}
