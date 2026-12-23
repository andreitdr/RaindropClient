import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/core/crypto/device_channel.dart';
import 'package:raindrop_client/core/crypto/identity_crypto.dart';
import 'package:raindrop_client/core/sync/sync_link.dart';

import '../../support/crypto_library.dart';
import '../../support/socket_options.dart';

void main() {
  setUpAll(loadCryptoLibrary);

  late Uint8List root;
  late SyncKey laptop, phone;
  final closing = <Future<void> Function()>[];

  setUp(() async {
    root = await IdentityCrypto.newRoot();
    laptop = await SyncKey.generate();
    phone = await SyncKey.generate();
  });

  tearDown(() async {
    for (final close in closing) {
      await close();
    }
    closing.clear();
  });

  Future<SyncListener> listens({
    Future<bool> Function(InternetAddress)? isLocal,
  }) async {
    final listener = await SyncListener.start(
      root: root,
      key: laptop.secret,
      isLocal: isLocal,
    );
    closing.add(listener.close);
    return listener;
  }

  Future<TcpSyncLink> dials(SyncListener listener) async {
    final link = await TcpSyncLink.dial(
      InternetAddress.loopbackIPv4,
      listener.port,
      root: root,
      key: phone.secret,
    );
    closing.add(link.close);
    return link;
  }

  Future<Socket> silentSocket(int port) async {
    final socket = await Socket.connect(InternetAddress.loopbackIPv4, port);
    socket.done.ignore();
    closing.add(() async => socket.destroy());
    return socket;
  }

  /// Whether the other end has closed the socket, within a moment.
  Future<bool> isCutOff(Socket socket) async {
    try {
      await socket.drain<void>().timeout(const Duration(seconds: 2));
      return true;
    } on TimeoutException {
      return false;
    } on SocketException {
      return true;
    }
  }

  group('the listener', () {
    test('turns away an address that is not on the local network', () async {
      final asked = <InternetAddress>[];
      final listener = await listens(
        isLocal: (address) async {
          asked.add(address);
          return false;
        },
      );
      final links = <TcpSyncLink>[];
      listener.links.listen(links.add);
      final socket = await silentSocket(listener.port);
      expect(await isCutOff(socket), isTrue);
      expect(asked, hasLength(1));
      await expectLater(
        TcpSyncLink.dial(
          InternetAddress.loopbackIPv4,
          listener.port,
          root: root,
          key: phone.secret,
        ),
        throwsA(anything),
      );
      expect(links, isEmpty);
    }, skip: needsCryptoLibrary);

    test('lets in a real device by default, from loopback', () async {
      final listener = await listens();
      final accepted = listener.links.first;
      final dialled = await dials(listener);
      final link = await accepted;
      expect(link.peerKey, phone.publicKey);
      expect(dialled.peerKey, laptop.publicKey);
      await link.close();
    }, skip: needsCryptoLibrary);

    test('is not kept full by eight silent connections', () async {
      final listener = await listens();
      final accepted = listener.links.first;
      final silent = [
        for (var i = 0; i < SyncListener.maxPending; i++)
          await silentSocket(listener.port),
      ];
      final real = await dials(listener);
      final link = await accepted;
      expect(link.peerKey, phone.publicKey);
      expect(real.peerKey, laptop.publicKey);
      // The ones that waited longest were let go, to make room.
      expect(await isCutOff(silent.first), isTrue);
      await link.close();
    }, skip: needsCryptoLibrary);

    test('lets one address hold only two places, the oldest going', () async {
      final listener = await listens();
      final first = await silentSocket(listener.port);
      final second = await silentSocket(listener.port);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final third = await silentSocket(listener.port);
      expect(await isCutOff(first), isTrue);
      expect(
        await isCutOff(second)
            .timeout(const Duration(milliseconds: 300), onTimeout: () => false),
        isFalse,
      );
      expect(await isCutOff(third), isFalse);
    }, skip: needsCryptoLibrary);

    test('does not share its port with another program', () async {
      final interfaces = await NetworkInterface.list(includeLoopback: true);
      final addresses = [
        InternetAddress.anyIPv4,
        for (final interface in interfaces) ...interface.addresses,
      ];
      for (final address in addresses) {
        // Several, as they come in a row when one program asks for them.
        final others = [
          for (var i = 0; i < 20; i++) await ServerSocket.bind(address, 0),
        ];
        try {
          final held = [for (final other in others) other.port];
          final listener = await _offering(held, listens);
          expect(held, isNot(contains(listener.port)), reason: '$address');
        } finally {
          for (final other in others) {
            await other.close();
          }
        }
      }
    }, skip: needsCryptoLibrary);
  });

  test('a connection reset during the handshake is closed, and the error goes '
      'nowhere else', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    closing.add(() async => server.close());
    server.listen((socket) {
      socket.done.ignore();
      socket.listen((_) => reset(socket), onError: (_) {});
    });
    await expectLater(
      TcpSyncLink.dial(
        InternetAddress.loopbackIPv4,
        server.port,
        root: root,
        key: phone.secret,
      ),
      throwsA(isA<SyncLinkClosed>()),
    );
    // One that nobody caught would fail the test.
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }, skip: needsCryptoLibrary);

  group('a link whose frames are not taken', () {
    late _Relay relay;

    /// Two linked devices, the first of which holds at most [limit] bytes of
    /// frames not taken. Made by hand, as the listener's own use the default.
    /// With [held], what the second sends from then on stays in [relay].
    Future<(TcpSyncLink, TcpSyncLink)> pair(
      int limit, {
      bool held = false,
    }) async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      closing.add(() async => server.close());
      relay = await _Relay.to(server.port);
      closing.add(relay.close);
      final connecting = server.first;
      final other = TcpSyncLink.dial(
        InternetAddress.loopbackIPv4,
        held ? relay.port : server.port,
        root: root,
        key: phone.secret,
      );
      final mine = await TcpSyncLink.accept(
        await connecting,
        root: root,
        key: laptop.secret,
        maxQueued: limit,
      );
      closing.add(mine.close);
      final theirs = await other;
      closing.add(theirs.close);
      relay.holds = held;
      return (mine, theirs);
    }

    Future<void> sends(TcpSyncLink link, int frames, int size) async {
      for (var i = 0; i < frames; i++) {
        await link.send(Uint8List(size));
      }
    }

    test('is closed at the limit', () async {
      final (mine, theirs) = await pair(10000);
      // Nobody listens to mine.
      await expectLater(
        sends(theirs, 100, 1000),
        throwsA(isA<SyncLinkClosed>()),
      ).timeout(const Duration(seconds: 10));
      await expectLater(theirs.frames, emitsDone);
      await expectLater(
        mine.send(Uint8List(1)),
        throwsA(isA<SyncLinkClosed>()),
      );
    }, skip: needsCryptoLibrary);

    test('is not closed when the frames are taken', () async {
      final (mine, theirs) = await pair(10000);
      var got = 0;
      final taking = mine.frames.listen((frame) => got += frame.length);
      closing.add(() async => taking.cancel());
      // Ten times what it may hold, one frame at a time.
      await sends(theirs, 100, 1000);
      await _until(() => got == 100000);
      await mine.send(Uint8List(1));
    }, skip: needsCryptoLibrary);

    test('is not closed when many arrive at once and are taken', () async {
      // Nothing is read here until all of it has arrived, as on a busy
      // machine, and then in one piece.
      final (mine, theirs) = await pair(10000, held: true);
      var got = 0;
      final taking = mine.frames.listen((frame) => got += frame.length);
      closing.add(() async => taking.cancel());
      await sends(theirs, 100, 1000);
      await relay.lets();
      await _until(() => got == 100000);
      await mine.send(Uint8List(1));
    }, skip: needsCryptoLibrary);

    test('is not closed by a listener that pauses and goes on', () async {
      final (mine, theirs) = await pair(10000);
      var got = 0;
      final taking = mine.frames.listen((frame) => got += frame.length);
      closing.add(() async => taking.cancel());
      taking.pause();
      await sends(theirs, 5, 1000);
      taking.resume();
      await _until(() => got == 5000);
      await sends(theirs, 5, 1000);
      await _until(() => got == 10000);
    }, skip: needsCryptoLibrary);

    test('keeps reading while it sends', () async {
      // Two devices sending each other much at once must not wait for one
      // another: reading goes on, within the limit.
      final (mine, theirs) = await pair(1 << 20);
      final taking = mine.frames.listen((_) {});
      closing.add(() async => taking.cancel());
      final other = theirs.frames.listen((_) {});
      closing.add(() async => other.cancel());
      await Future.wait([sends(mine, 20, 100000), sends(theirs, 20, 100000)])
          .timeout(const Duration(seconds: 20));
    }, skip: needsCryptoLibrary);
  });
}

/// Runs [body] on a system whose choice of a free port falls on [ports] first,
/// one after another, where they can be had at all: macOS gives out a port that
/// another program holds, Linux never does.
Future<T> _offering<T>(List<int> ports, Future<T> Function() body) {
  final outside = Zone.current;
  final left = ports.iterator;
  return IOOverrides.runZoned(
    body,
    serverSocketBind:
        (address, wanted, {backlog = 0, v6Only = false, shared = false}) {
          Future<ServerSocket> bind(int port) => outside.run(
            () => ServerSocket.bind(
              address,
              port,
              backlog: backlog,
              v6Only: v6Only,
              shared: shared,
            ),
          );
          if (wanted != 0 || !left.moveNext()) return bind(wanted);
          return bind(left.current).onError<SocketException>((_, _) => bind(0));
        },
  );
}

/// Passes on what two devices send each other. While it [holds], what the one
/// that dialled sends is kept, until it is let go in one piece.
class _Relay {
  _Relay._(this._server, this._port);

  static Future<_Relay> to(int port) async {
    final relay = _Relay._(
      await ServerSocket.bind(InternetAddress.loopbackIPv4, 0),
      port,
    );
    relay._server.listen(relay._joins);
    return relay;
  }

  final ServerSocket _server;
  final int _port;
  final _held = BytesBuilder();
  final _sockets = <Socket>[];
  bool holds = false;

  int get port => _server.port;

  Future<void> _joins(Socket dialled) async {
    final onward = await Socket.connect(InternetAddress.loopbackIPv4, _port);
    _sockets.addAll([dialled, onward]);
    for (final socket in _sockets) {
      socket.done.ignore();
    }
    dialled.listen(
      (bytes) => holds ? _held.add(bytes) : onward.add(bytes),
      onError: (_) {},
    );
    onward.listen(dialled.add, onError: (_) {});
  }

  /// Lets go of what it held, once nothing more has come for a moment.
  Future<void> lets() async {
    int length;
    do {
      length = _held.length;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    } while (_held.length != length);
    holds = false;
    _sockets.last.add(_held.takeBytes());
  }

  Future<void> close() async {
    for (final socket in _sockets) {
      socket.destroy();
    }
    await _server.close();
  }
}

Future<void> _until(bool Function() done) async {
  final deadline = DateTime.now().add(const Duration(seconds: 10));
  while (!done()) {
    if (DateTime.now().isAfter(deadline)) fail('waited too long');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}
