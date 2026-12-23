import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:raindrop_client/core/crypto/device_channel.dart';
import 'package:raindrop_client/core/network/grpc/protocol.dart' as pb;
import 'package:raindrop_client/core/sync/sync_link.dart';
import 'package:raindrop_client/features/identity/models/sync_peers.dart';

/// Whoever holds the root and a sync key of their own: says, frame by frame,
/// what a test has it say, and keeps all it hears.
class RawDevice {
  RawDevice._(this.name, this.key, this.link) {
    link.frames.listen(
      (bytes) => heard.add(pb.DeviceSyncFrame.fromBuffer(bytes)),
      onDone: () => isCut = true,
    );
  }

  static Future<RawDevice> connect(
    String name,
    int port, {
    required Uint8List root,
    required SyncKey key,
  }) async => RawDevice._(
    name,
    key,
    await TcpSyncLink.dial(
      InternetAddress.loopbackIPv4,
      port,
      root: root,
      key: key.secret,
    ),
  );

  final String name;
  final SyncKey key;
  final SyncLink link;
  final heard = <pb.DeviceSyncFrame>[];
  bool isCut = false;

  final nonce = newSyncNonce();

  List<pb.DeviceSyncFrame_Frame> get kinds => [
    for (final frame in heard) frame.whichFrame(),
  ];

  /// The other side's part in the number, once it has shown it.
  Uint8List? get theirNonce => [
    for (final frame in heard)
      if (frame.hasReveal()) Uint8List.fromList(frame.reveal.nonce),
  ].firstOrNull;

  /// The number the other side shows, worked out from this one.
  String get number => syncCheckNumber(
    ownKey: key.publicKey,
    ownNonce: nonce,
    peerKey: link.peerKey,
    peerNonce: theirNonce!,
  );

  Uint8List get commitment =>
      syncCheckCommitment(from: key.publicKey, to: link.peerKey, nonce: nonce);

  Future<void> says(pb.DeviceSyncFrame frame) =>
      link.send(frame.writeToBuffer());

  Future<void> greets({List<int>? commitment, Uint8List? ticket}) => says(
    pb.DeviceSyncFrame(
      hello: pb.SyncHello(
        version: 1,
        installId: name,
        deviceName: 'the $name',
        ticket: ticket,
        checkCommitment: commitment ?? this.commitment,
      ),
    ),
  );

  Future<void> reveals([Uint8List? nonce]) => says(
    pb.DeviceSyncFrame(reveal: pb.SyncReveal(nonce: nonce ?? this.nonce)),
  );
}
