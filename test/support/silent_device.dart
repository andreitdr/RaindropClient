import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:raindrop_client/core/crypto/device_channel.dart';
import 'package:raindrop_client/core/network/grpc/protocol.dart' as pb;

import 'socket_options.dart';

/// A device of the person's that proves who it is and then reads nothing, as
/// one that hangs does, or one that means to: what it is sent stays where it
/// is until the buffers are full.
class SilentDevice {
  SilentDevice._(this._socket, this._channel);

  final Socket _socket;
  final DeviceChannel _channel;

  static Future<SilentDevice> connect(
    int port, {
    required Uint8List root,
    required SyncKey key,
  }) async {
    final socket = await Socket.connect(InternetAddress.loopbackIPv4, port);
    keepReceiveBufferSmall(socket);
    // Being cut off is what it is there for.
    socket.done.ignore();
    final channel = await DeviceChannel.dial(root: root, key: key.secret);
    final open = Completer<void>();
    late final StreamSubscription<Uint8List> reading;
    reading = socket.listen((bytes) async {
      reading.pause();
      final received = await channel.receive(bytes);
      if (received.reply.isNotEmpty) socket.add(received.reply);
      if (received.peerKey == null) {
        reading.resume();
      } else {
        open.complete(); // Paused for good.
      }
    }, onError: (_) {});
    socket.add(await channel.opening());
    await open.future;
    return SilentDevice._(socket, channel);
  }

  Future<void> says(pb.DeviceSyncFrame frame) async =>
      _socket.add(await _channel.send(frame.writeToBuffer()));

  void close() => _socket.destroy();
}
