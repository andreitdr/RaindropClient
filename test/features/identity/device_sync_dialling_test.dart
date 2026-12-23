// Device sync: devices anybody on the network can announce.
// The device and its network are `SyncHarness`'s (test/support/sync_harness.dart).

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/core/crypto/device_channel.dart';
import 'package:raindrop_client/core/sync/peer_discovery.dart';
import 'package:raindrop_client/core/sync/sync_link.dart';
import 'package:raindrop_client/features/identity/controllers/device_sync.dart';
import 'package:raindrop_client/features/identity/controllers/device_sync_session.dart';
import 'package:raindrop_client/features/identity/controllers/pairing.dart';
import 'package:raindrop_client/features/identity/models/sync_peers.dart';

import '../../support/crypto_library.dart';
import '../../support/sync_harness.dart';

void main() {
  final h = SyncHarness()..register();

  group('devices anybody on the network can announce', () {
    FoundPeer peer(String name, String address, [int port = 5000]) => FoundPeer(
      name: name,
      addresses: [InternetAddress(address)],
      port: port,
    );

    // Every dial of the doubles below, and how many ran at once.
    late List<String> dials;
    var running = 0;
    var most = 0;

    setUp(() {
      dials = [];
      running = 0;
      most = 0;
    });

    /// Dials of any address but the real one fail, after a moment.
    void deadExceptReal({Object? error, Object? Function(int dial)? errorAt}) {
      final real = h.dialler;
      h.dialler = (address, port, {required root, required key}) async {
        if (address.isLoopback) {
          return real(address, port, root: root, key: key);
        }
        dials.add('${address.address}:$port');
        running++;
        if (running > most) most = running;
        await Future<void>.delayed(const Duration(milliseconds: 30));
        running--;
        throw errorAt?.call(dials.length) ??
            error ??
            const SocketException('nobody');
      };
    }

    Future<int> startsListening() async {
      await h.sync().invite();
      return h.network.port!;
    }

    Future<SyncListener> laptopListens() async {
      final listener = await SyncListener.start(
        root: h.root,
        key: h.laptop.key.secret,
      );
      listener.links.listen((link) {
        final session = DeviceSyncSession(
          link: link,
          host: h.laptop,
          announceInterval: const Duration(milliseconds: 50),
        );
        h.sessions.add(session);
        unawaited(session.run());
      });
      return listener;
    }

    test(
      '200 announced: 4 dials at a time, 16 kept, the first reached',
      () async {
        deadExceptReal();
        await h.paired();
        final listener = await laptopListens();
        h.network.showsAll([
          FoundPeer(
            name: 'real',
            addresses: [InternetAddress.loopbackIPv4],
            port: listener.port,
          ),
          for (var i = 0; i < 199; i++)
            peer('x$i', '10.9.${i ~/ 200}.${i + 1}'),
        ]);
        for (var round = 0; round < 10; round++) {
          await h.sync().dialNow();
          h.clockNow = h.clockNow.add(const Duration(seconds: 6));
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
        await until(
          () => h.container.read(deviceSyncProvider).connected.isNotEmpty,
          'the real one',
        );
        expect(most, lessThanOrEqualTo(4));
        expect(dials.toSet().length, lessThanOrEqualTo(15));
        expect(h.container.read(deviceSyncProvider).connected, isNotEmpty);
        await listener.close();
      },
      skip: needsCryptoLibrary,
    );

    test(
      'an address that is not on the local network is never dialled',
      () async {
        deadExceptReal();
        await startsListening();
        h.network.showsAll([
          peer('web', '8.8.8.8'),
          FoundPeer(
            name: 'v6',
            addresses: [InternetAddress('2001:db8::1')],
            port: 5000,
          ),
          peer('cgnat', '100.64.1.1'),
          peer('home', '192.168.77.5'),
        ]);
        await h.sync().dialNow();
        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect(dials, ['192.168.77.5:5000']);
      },
      skip: needsCryptoLibrary,
    );

    test('the same address under a new name keeps its back-off', () async {
      deadExceptReal();
      await startsListening();
      h.network.showsAll([peer('a', '10.1.1.1')]);
      await h.sync().dialNow();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      h.network.showsAll([peer('b', '10.1.1.1'), peer('c', '10.1.1.1')]);
      await h.sync().dialNow();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(dials, ['10.1.1.1:5000']);

      h.clockNow = h.clockNow.add(const Duration(seconds: 6));
      await h.sync().dialNow();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(dials, hasLength(2), reason: 'once, not once for each name');
      expect(h.network.reports.every((r) => !r.$2), isTrue);
    }, skip: needsCryptoLibrary);

    test('waits longer for an address that answers without the root', () async {
      deadExceptReal(error: StateError('handshake'));
      await startsListening();
      h.network.showsAll([peer('a', '10.1.1.1')]);
      final waits = <int>[];
      var last = 0;
      for (var s = 0; s < 3000 && waits.length < 6; s += 30) {
        h.clockNow = DateTime.utc(2030).add(Duration(seconds: s));
        await h.sync().dialNow();
        await Future<void>.delayed(const Duration(milliseconds: 60));
        if (dials.length > last) {
          last = dials.length;
          waits.add(s);
        }
      }
      expect(waits, [0, 60, 180, 420, 900, 1500]);
    }, skip: needsCryptoLibrary);

    test(
      'refusing once does not make an address that answers asked sooner',
      () async {
        // The first is refused, and every one after answers without the root.
        deadExceptReal(
          errorAt: (dial) => dial == 1 ? null : StateError('handshake'),
        );
        await startsListening();
        h.network.showsAll([peer('a', '10.1.1.1')]);
        final waits = <int>[];
        var last = 0;
        for (var s = 0; s < 400 && waits.length < 4; s += 5) {
          h.clockNow = DateTime.utc(2030).add(Duration(seconds: s));
          await h.sync().dialNow();
          await Future<void>.delayed(const Duration(milliseconds: 40));
          if (dials.length > last) {
            last = dials.length;
            waits.add(s);
          }
        }
        expect(waits, [0, 5, 65, 185]);
      },
      skip: needsCryptoLibrary,
    );

    test(
      'a refused address is retried after 5 seconds, then slower, to a minute',
      () async {
        deadExceptReal();
        await startsListening();
        h.network.showsAll([peer('a', '10.1.1.1')]);
        final waits = <int>[];
        var last = 0;
        for (var s = 0; s < 400 && waits.length < 7; s += 5) {
          h.clockNow = DateTime.utc(2030).add(Duration(seconds: s));
          await h.sync().dialNow();
          await Future<void>.delayed(const Duration(milliseconds: 40));
          if (dials.length > last) {
            last = dials.length;
            waits.add(s);
          }
        }
        expect(waits, [0, 5, 15, 35, 75, 135, 195]);
      },
      skip: needsCryptoLibrary,
    );

    test(
      'forgets names that went away and addresses not tried for a while',
      () async {
        deadExceptReal();
        await h.paired();
        final listener = await laptopListens();
        h.network.showsAll([
          FoundPeer(
            name: 'real',
            addresses: [InternetAddress.loopbackIPv4],
            port: listener.port,
          ),
          for (var i = 0; i < 10; i++) peer('x$i', '10.9.0.${i + 1}'),
        ]);
        await h.sync().dialNow();
        await until(
          () =>
              h.sync().remembered.names == 1 &&
              h.sync().remembered.addresses > 0,
          'the real one is reached and the dead ones are remembered',
        );
        await Future<void>.delayed(const Duration(milliseconds: 150));

        h.network.showsAll(const []);
        await until(
          () => h.sync().remembered.names == 0,
          'its name is not announced any more',
        );

        h.clockNow = h.clockNow.add(const Duration(minutes: 16));
        await h.sync().dialNow();
        expect(h.sync().remembered.addresses, 0);
        await listener.close();
      },
      skip: needsCryptoLibrary,
    );

    test(
      'says what each dial came to, so that dead devices can make room',
      () async {
        deadExceptReal();
        await startsListening();
        h.network.showsAll([peer('a', '10.1.1.1')]);
        await h.sync().dialNow();
        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect(h.network.reports, [('a', false)]);
      },
      skip: needsCryptoLibrary,
    );

    /// Dials go through here, and are recorded in [dials] before they are made
    /// for real: this device's own address is dialled too.
    void recordDials() {
      h.dialler = (address, port, {required root, required key}) {
        dials.add('${address.address}:$port');
        return TcpSyncLink.dial(address, port, root: root, key: key);
      };
    }

    Future<void> settled() =>
        Future<void>.delayed(const Duration(milliseconds: 100));

    /// The address that answers without being taken is dialled once, then not
    /// for a minute, then not for two.
    Future<void> waitsAMinuteThenTwo() async {
      await until(() => dials.length == 1, 'the first dial');
      await settled();
      h.clockNow = h.clockNow.add(const Duration(seconds: 59));
      await h.sync().dialNow();
      await settled();
      expect(dials, hasLength(1), reason: 'not again within a minute');
      h.clockNow = h.clockNow.add(const Duration(seconds: 1));
      await h.sync().dialNow();
      await until(() => dials.length == 2, 'a minute later');
      await settled();
      h.clockNow = h.clockNow.add(const Duration(minutes: 2));
      h.clockNow = h.clockNow.subtract(const Duration(seconds: 1));
      await h.sync().dialNow();
      await settled();
      expect(dials, hasLength(2), reason: 'not again within two minutes');
      h.clockNow = h.clockNow.add(const Duration(seconds: 1));
      await h.sync().dialNow();
      await until(() => dials.length == 3, 'two minutes later');
    }

    test('a device whose key was removed is dialled again only after a minute, '
        'then two', () async {
      await h.paired();
      final session = await h.laptopConnects();
      await until(() => session.stage == DeviceSyncStage.upToDate);
      await h.sync().forget('laptop');
      await until(
        () => h.container.read(deviceSyncProvider).connected.isEmpty,
        'the connection to end',
      );
      h.sync().startSearching();
      await until(() => h.network.port != null);
      final listener = await laptopListens();
      recordDials();
      h.network.showsAll([
        FoundPeer(
          name: 'real',
          addresses: [InternetAddress.loopbackIPv4],
          port: listener.port,
        ),
      ]);
      await waitsAMinuteThenTwo();
      await settled();
      await listener.close();
    }, skip: needsCryptoLibrary);

    test(
      'this device itself is dialled again only after a minute, then two',
      () async {
        await startsListening();
        recordDials();
        h.network.showsAll([
          FoundPeer(
            name: 'self',
            addresses: [InternetAddress.loopbackIPv4],
            port: h.network.port!,
          ),
        ]);
        await waitsAMinuteThenTwo();
      },
      skip: needsCryptoLibrary,
    );

    test('an invitation is not dialled once the two are connected and one went '
        'away', () async {
      final listener = await laptopListens();
      recordDials();
      await h.sync().accept(
        SyncInvitation(
          from: SyncPeer(
            installId: 'laptop',
            publicKey: h.laptop.key.publicKey,
            deviceName: 'the laptop',
            approvedAtMs: 1,
          ),
          ticket: filled(5),
          addresses: const ['127.0.0.1'],
          port: listener.port,
          peers: const [],
        ),
      );
      h.laptop.approves(
        SyncKey(secret: Uint8List(0), publicKey: h.sync().ownKey!),
      );
      await until(
        () => saying(h.container, 'laptop')?.stage == DeviceSyncStage.upToDate,
        'the two are connected',
      );
      expect(dials, isNotEmpty, reason: 'the invitation was dialled');

      for (final session in h.sessions) {
        await session.close();
      }
      h.sessions.clear();
      await listener.close();
      await until(
        () => h.container.read(deviceSyncProvider).connected.isEmpty,
        'the connection to end',
      );
      await settled();
      final before = dials.length;
      h.clockNow = h.clockNow.add(const Duration(minutes: 1));
      await h.sync().dialNow();
      await settled();
      expect(dials, hasLength(before));
    }, skip: needsCryptoLibrary);

    test(
      'a second connection to a device already connected is no back-off',
      () async {
        await h.paired();
        final session = await h.laptopConnects();
        await until(() => session.stage == DeviceSyncStage.upToDate);
        final listener = await laptopListens();
        h.network.showsAll([
          FoundPeer(
            name: 'real',
            addresses: [InternetAddress.loopbackIPv4],
            port: listener.port,
          ),
        ]);
        await until(() => h.network.reports.isNotEmpty, 'the dial came to it');
        await settled();
        expect(h.network.reports, contains(('real', true)));
        expect(h.network.reports.where((r) => !r.$2), isEmpty);
        expect(h.sync().remembered.addresses, 0);
        await listener.close();
      },
      skip: needsCryptoLibrary,
    );
  });
}
