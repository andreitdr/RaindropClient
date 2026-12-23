import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../crypto/crypto_engine.dart';
import '../crypto/device_channel.dart';
import 'local_network.dart';

/// An open, encrypted connection to another device that holds the person's
/// root. Which device it is says [peerKey]; whether it is one they approved is
/// for whoever uses the link to find out before telling it anything.
abstract interface class SyncLink {
  /// The sync key the other device proved it holds.
  Uint8List get peerKey;

  /// Whether this side made the connection.
  bool get dialed;

  /// What the other device sends, a frame at a time and in order. Done when
  /// the connection has ended, for whatever reason. One listener.
  Stream<Uint8List> get frames;

  /// Sends a frame. Throws [SyncLinkClosed] once the connection has ended.
  Future<void> send(Uint8List frame);

  Future<void> close();
}

class SyncLinkClosed implements Exception {
  const SyncLinkClosed();

  @override
  String toString() => 'SyncLinkClosed';
}

/// A [SyncLink] over a plain TCP connection: everything that protects it is
/// the [DeviceChannel]'s.
class TcpSyncLink implements SyncLink {
  TcpSyncLink._(
    this._socket,
    this._channel, {
    required this.dialed,
    required this.maxQueued,
  }) {
    // A connection that is reset says so here as well as to [_read], which
    // closes the link; nobody waits for this one.
    _socket.done.ignore();
    unawaited(_read());
  }

  /// How many bytes of frames may have arrived without being taken. Reading
  /// must go on while a send waits (see [_read]), so a device that sends faster
  /// than this one works is cut off here instead. Two of the core's largest
  /// frames (16 MiB each); requests go one at a time, so an honest device is
  /// nowhere near it.
  static const maxQueuedBytes = 32 << 20;

  /// How long the other side has to prove who it is.
  static const handshakeTimeout = Duration(seconds: 10);

  /// How long the other side has to read a frame before it is given up:
  /// whatever is sent after waits for it.
  static const sendTimeout = Duration(seconds: 30);

  /// Makes the connection at [address] and the handshake over it. Throws when
  /// there is nobody there, or nobody holding [root].
  static Future<TcpSyncLink> dial(
    InternetAddress address,
    int port, {
    required Uint8List root,
    required Uint8List key,
    Duration connectTimeout = const Duration(seconds: 5),
    int maxQueued = maxQueuedBytes,
  }) async {
    final socket = await Socket.connect(address, port, timeout: connectTimeout);
    final DeviceChannel channel;
    try {
      channel = await DeviceChannel.dial(root: root, key: key);
    } on Object {
      socket.destroy();
      rethrow;
    }
    final link = TcpSyncLink._(
      socket,
      channel,
      dialed: true,
      maxQueued: maxQueued,
    );
    link._write(await channel.opening());
    return link._opened();
  }

  /// The handshake over a connection somebody else made to this device.
  static Future<TcpSyncLink> accept(
    Socket socket, {
    required Uint8List root,
    required Uint8List key,
    int maxQueued = maxQueuedBytes,
  }) async {
    final DeviceChannel channel;
    try {
      channel = await DeviceChannel.listen(root: root, key: key);
    } on Object {
      socket.destroy();
      rethrow;
    }
    return TcpSyncLink._(
      socket,
      channel,
      dialed: false,
      maxQueued: maxQueued,
    )._opened();
  }

  final Socket _socket;
  final DeviceChannel _channel;

  @override
  final bool dialed;

  final int maxQueued;
  final _frames = StreamController<Uint8List>();

  /// The bytes of frames that arrived and have not been taken yet.
  int _queued = 0;
  final _open = Completer<Uint8List>();
  Future<void> _sending = Future.value();
  bool _closed = false;

  @override
  late final Uint8List peerKey;

  @override
  Stream<Uint8List> get frames => _taken;

  // Counted off when the listener gets a frame, not when it is queued; a
  // paused listener leaves them queued.
  late final Stream<Uint8List> _taken = _frames.stream.map((frame) {
    _queued -= frame.length;
    return frame;
  });

  Future<TcpSyncLink> _opened() async {
    try {
      peerKey = await _open.future.timeout(handshakeTimeout);
      return this;
    } on Object {
      await close();
      rethrow;
    }
  }

  /// Takes what arrives a piece at a time, in order: each message builds on the
  /// one before. It goes on while a [send] is waiting, so that two devices
  /// sending each other much at once do not wait for one another.
  Future<void> _read() async {
    try {
      await for (final bytes in _socket) {
        if (_closed) break;
        final received = await _channel.receive(bytes);
        if (_closed) break;
        if (received.reply.isNotEmpty) _write(received.reply);
        if (received.peerKey case final key? when !_open.isCompleted) {
          _open.complete(key);
        }
        for (final frame in received.frames) {
          _queued += frame.length;
          _frames.add(frame);
        }
        // Any number of frames can arrive in one piece, and a listener only gets
        // them after this turn: what is left then is what is not being taken.
        if (_queued > maxQueued) await Future<void>.delayed(Duration.zero);
        if (_closed) break;
        if (_queued > maxQueued) {
          debugPrint('device sync: frames are not being taken');
          break;
        }
      }
    } on CryptoException catch (e) {
      // Not one of the person's devices, or a connection somebody tampered
      // with: either way it is over.
      debugPrint('device sync: ${e.message}');
    } on SocketException catch (e) {
      debugPrint('device sync: $e');
    }
    await close();
  }

  void _write(Uint8List bytes) {
    if (_closed) throw const SyncLinkClosed();
    _socket.add(bytes);
  }

  /// One at a time, and each written out before the next is encrypted, so a
  /// slow network holds the sender back.
  @override
  Future<void> send(Uint8List frame) {
    final sent = _sending.then((_) async {
      if (_closed) throw const SyncLinkClosed();
      try {
        _write(await _channel.send(frame));
        await _socket.flush().timeout(sendTimeout);
        // Closing ends the wait too, without the frame having gone out.
        if (_closed) throw const SyncLinkClosed();
      } on SyncLinkClosed {
        rethrow;
      } on Object catch (e) {
        debugPrint('device sync: sending: $e');
        unawaited(close());
        throw const SyncLinkClosed();
      }
    });
    _sending = sent.then((_) {}, onError: (_) {});
    return sent;
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    if (!_open.isCompleted) {
      _open.future.ignore();
      _open.completeError(const SyncLinkClosed());
    }
    _socket.destroy();
    if (_frames.hasListener) {
      unawaited(_frames.close());
    } else {
      // Nobody will ever listen, and closing would wait for them to.
      _frames.close().ignore();
    }
  }
}

/// Where this device can be connected to by the person's others.
class SyncListener {
  SyncListener._(this._server, this.port, this._isLocal);

  /// How many connections may be in the middle of proving who they are, in
  /// all. When they are all taken the one that has waited longest is let go,
  /// not the newcomer, so that silent ones cannot keep real devices out.
  static const maxPending = 8;

  /// How many of those may come from one address.
  static const maxPendingPerAddress = 2;

  final ServerSocket _server;
  final int port;
  final Future<bool> Function(InternetAddress address) _isLocal;
  final _links = StreamController<TcpSyncLink>();

  /// In the order they came.
  final _pending = <_Pending>[];

  /// Connections whose other side holds the root.
  Stream<TcpSyncLink> get links => _links.stream;

  /// [isLocal] says whether an address may connect at all; by default only
  /// those on the local network do, whatever the listener is bound to.
  static Future<SyncListener> start({
    required Uint8List root,
    required Uint8List key,
    Future<bool> Function(InternetAddress address)? isLocal,
  }) async {
    final server = await _bind();
    final listener = SyncListener._(
      server,
      server.port,
      isLocal ?? _onLocalNetwork,
    );
    server.listen(
      (socket) => unawaited(listener._accept(socket, root, key)),
      onError: (Object e) => debugPrint('device sync: listening: $e'),
    );
    return listener;
  }

  /// A socket on a free port, for both IPv4 and IPv6 where there is IPv6.
  static Future<ServerSocket> _bind() async {
    if (Platform.isMacOS || Platform.isIOS) return _bindOnApple();
    try {
      return await ServerSocket.bind(InternetAddress.anyIPv6, 0);
    } on SocketException {
      // No IPv6 on this device.
      return ServerSocket.bind(InternetAddress.anyIPv4, 0);
    }
  }

  /// As [_bind], where a port the system gives out as free may be another
  /// program's. Dart sets SO_REUSEADDR, and Apple's systems then only refuse a
  /// port that is held at the very same address. A socket for IPv4 and IPv6 is
  /// let in beside one for 127.0.0.1 or for all of IPv4, and that one, being
  /// more particular, gets the connections.
  ///
  /// So every address is tried by itself. All of IPv4 is first, and held until
  /// the listener is there: from then on the listener keeps others off it, and
  /// would have kept this one off as well.
  static Future<ServerSocket> _bindOnApple() async {
    for (var tried = 1; ; tried++) {
      final claim = await ServerSocket.bind(InternetAddress.anyIPv4, 0);
      final port = claim.port;
      var server = claim;
      var taken = false;
      try {
        server = await ServerSocket.bind(InternetAddress.anyIPv6, port);
      } on SocketException catch (e) {
        // Without IPv6 on this device, the claim is the one to listen on.
        taken = _isTaken(e);
      }
      taken = taken || await _isHeldAtOneAddress(port);
      // Listening on a port that is shared is still better than not at all.
      if (!taken || tried == _maxPorts) {
        if (server != claim) await claim.close();
        return server;
      }
      if (server != claim) await server.close();
      await claim.close();
    }
  }

  /// How many ports [_bindOnApple] tries. Few are held by others, but the
  /// system gives ports out one after another, so a program that asked for
  /// several has them in a row. A try takes less than a millisecond.
  static const _maxPorts = 100;

  /// Whether another program holds [port] at one of this device's addresses.
  static Future<bool> _isHeldAtOneAddress(int port) async {
    for (final address in [
      InternetAddress.loopbackIPv4,
      InternetAddress.loopbackIPv6,
      ...await ownAddresses(),
    ]) {
      try {
        final probe = await ServerSocket.bind(address, port);
        await probe.close();
      } on SocketException catch (e) {
        if (_isTaken(e)) return true;
      }
    }
    return false;
  }

  /// Whether Apple's systems refused a socket over its port, and not because
  /// this device has no IPv6 (EAFNOSUPPORT, 47) or not that address any more
  /// (EADDRNOTAVAIL, 49). Not only EADDRINUSE: a port this program holds itself
  /// is refused by Dart, with a code of its own.
  static bool _isTaken(SocketException e) =>
      !const {47, 49}.contains(e.osError?.errorCode);

  static Future<bool> _onLocalNetwork(InternetAddress address) async =>
      isOnLocalNetwork(address, await ownAddresses());

  Future<void> _accept(Socket socket, Uint8List root, Uint8List key) async {
    final InternetAddress from;
    try {
      from = socket.remoteAddress;
      // Before anything is read or counted.
      if (!await _isLocal(from)) {
        socket.destroy();
        return;
      }
    } on Object {
      socket.destroy();
      return;
    }
    final mine = _Pending(socket, from.address);
    _makeRoomFor(mine);
    _pending.add(mine);
    try {
      final link = await TcpSyncLink.accept(socket, root: root, key: key);
      if (_links.isClosed) {
        await link.close();
      } else {
        _links.add(link);
      }
    } on Object catch (e) {
      debugPrint('device sync: a connection came to nothing: $e');
    } finally {
      _pending.remove(mine);
    }
  }

  /// Lets go of the one that has waited longest, from the same address first.
  void _makeRoomFor(_Pending next) {
    final live = _pending.where((p) => !p.letGo).toList();
    final same = live.where((p) => p.from == next.from).toList();
    if (same.length >= maxPendingPerAddress) {
      same.first.release();
      live.remove(same.first);
    }
    if (live.length >= maxPending) live.first.release();
  }

  Future<void> close() async {
    _links.close().ignore();
    await _server.close();
  }
}

class _Pending {
  _Pending(this.socket, this.from);

  final Socket socket;
  final String from;

  /// Already cut off, though it may not have left the list yet.
  bool letGo = false;

  void release() {
    letGo = true;
    socket.destroy();
  }
}

/// This device's addresses on the networks it is on, for a device that is told
/// them rather than finding it.
Future<List<String>> localAddresses() async {
  try {
    final interfaces = await NetworkInterface.list(includeLinkLocal: false);
    return [
      for (final interface in interfaces)
        for (final address in interface.addresses)
          if (!address.isLoopback) address.address,
    ];
  } on Object catch (e) {
    debugPrint('device sync: addresses: $e');
    return const [];
  }
}
