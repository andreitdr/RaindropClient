// Device sync while the identity is replaced.
// The device and its network are `SyncHarness`'s (test/support/sync_harness.dart).

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/core/crypto/device_channel.dart';
import 'package:raindrop_client/core/crypto/identity_crypto.dart';
import 'package:raindrop_client/core/network/grpc/protocol.dart' as pb;
import 'package:raindrop_client/core/storage/identity_store.dart';
import 'package:raindrop_client/core/sync/sync_link.dart';
import 'package:raindrop_client/features/identity/controllers/device_sync.dart';
import 'package:raindrop_client/features/identity/controllers/device_sync_session.dart';
import 'package:raindrop_client/features/identity/controllers/identity_controller.dart';
import 'package:raindrop_client/features/identity/controllers/identity_replacement.dart';
import 'package:raindrop_client/features/identity/controllers/pairing.dart';
import 'package:raindrop_client/features/identity/models/sync_peers.dart';
import 'package:raindrop_client/features/identity/models/vault.dart';

import '../../support/crypto_library.dart';
import '../../support/held_keystore.dart';
import '../../support/sync_harness.dart';

void main() {
  final h = SyncHarness()..register();

  group('another identity', () {
    late StolenDevice phone;
    late DeviceSyncSession session;
    late ClientIdentity next;

    ClientIdentity identityOf(Uint8List root) => ClientIdentity(
      root: root,
      recoverySeed: filled(7),
      recoveryUpdatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );

    Future<void> replaced() => h.container
        .read(identityReplacementProvider.notifier)
        .begin(
          words: 'the old words',
          next: next,
          backupCodes: const [],
          oldRoot: h.root,
        );

    /// As pairing again, the recovery words and a cloud backup do it.
    Future<void> takenOn() =>
        h.container.read(identityProvider.notifier).adopt(next);

    Future<StolenDevice> pairedFromHere(String name) async {
      final device = StolenDevice(name, await SyncKey.generate());
      device.ticketToShow = (await h.sync().invite())!.ticket;
      return device
        ..approves(SyncKey(secret: Uint8List(0), publicKey: h.sync().ownKey!));
    }

    ConnectedDevice met(String name, Uint8List key) => ConnectedDevice(
      installId: name,
      deviceName: name,
      publicKey: key,
      stage: DeviceSyncStage.waitingHere,
      checkNumber: 'the same',
    );

    /// Whatever the controller queues from now on waits until this is
    /// released. What sessions do by themselves goes on.
    Future<KeystoreHold> heldQueue() async {
      final hold = h.keystore.hold('write', 'client.device_sync');
      unawaited(h.sync().approve(met('tablet', filled(9))));
      await hold.reached;
      return hold;
    }

    /// The phone neither heard the new identity's seed nor left its own there.
    Future<void> nothingGotThrough() async {
      final identity = (await const IdentityStore().read())!;
      expect(identity.root, next.root);
      expect(identity.recoverySeed, next.recoverySeed);
      expect(identity.recoveryUpdatedAtMs, next.recoveryUpdatedAtMs);
      expect(
        phone.heard.map((vault) => vault.recoveryId),
        isNot(contains(recoveryIdOf(next.recoverySeed))),
      );
    }

    /// The person is left with the new identity and nothing else.
    Future<void> isOnlyTheNewOne() async {
      SyncPeers? list;
      await until(() async {
        list = SyncPeers.tryDecode(
          await const IdentityStore().syncPeers(),
          rootId: rootIdOf(next.root),
        );
        return list != null &&
            h.container.read(deviceSyncProvider).connected.isEmpty;
      }, 'the new identity to be settled in');
      // Whatever else was queued has had its turn after this.
      await h.sync().forget('nobody');
      expect(list!.peers, isEmpty);
      expect(list!.issued, isEmpty);
      expect(h.container.read(deviceSyncProvider).approved, isEmpty);
      await nothingGotThrough();
    }

    setUp(() async {
      if (needsCryptoLibrary != null) return;
      next = identityOf(await IdentityCrypto.newRoot());
      phone = await pairedFromHere('phone');
      session = await h.connects(phone);
      await until(() => phone.heard.isNotEmpty);
    });

    for (final (how, change) in [
      ('replaces the old one', replaced),
      ('is taken on', takenOn),
    ]) {
      test('that $how hears nothing from a device still connected, and '
          'tells it nothing', () async {
        // The controller does not get round to it, so nothing here depends on
        // who is quicker.
        final queue = await heldQueue();
        var time = next.recoveryUpdatedAtMs + 60 * 60 * 1000;
        Future<void> plantsItsOwn() {
          phone.says = const Vault().withRecovery(filled(66), ++time);
          return session.shareVault();
        }

        final talking = Timer.periodic(
          const Duration(milliseconds: 1),
          (_) => unawaited(plantsItsOwn()),
        );
        await change().timeout(const Duration(seconds: 5));
        await plantsItsOwn();
        await Future<void>.delayed(const Duration(milliseconds: 200));
        talking.cancel();
        await nothingGotThrough();
        await h.isCut(session);
        queue.release();
        await isOnlyTheNewOne();
        expect(h.network.port, isNull, reason: 'there is nobody to meet');
      }, skip: needsCryptoLibrary);
    }

    test('a new key that was asked for before the identity changed is not '
        'made for the new one', () async {
      final queue = await heldQueue();
      final starting = h.sync().startOver();
      await takenOn().timeout(const Duration(seconds: 5));
      queue.release();
      await starting;
      await isOnlyTheNewOne();
      final list = SyncPeers.tryDecode(
        await const IdentityStore().syncPeers(),
        rootId: rootIdOf(next.root),
      )!;
      expect(h.sync().ownKey, list.key.publicKey);
    }, skip: needsCryptoLibrary);

    test('lets in nobody who tries while it replaces the old one', () async {
      final found = await SyncListener.start(
        root: h.root,
        key: phone.key.secret,
      );
      final dialled = <TcpSyncLink>[];
      found.links.listen(dialled.add);
      // Still listening, because the system has not been told to stop.
      final queue = await heldQueue();
      final journal = h.keystore.hold('write', 'client.identity_replacement');
      final replacing = replaced();
      await journal.reached;
      await h.isCut(session);

      final again = [
        for (var i = 0; i < 3; i++) await h.connects(phone, h.network.port),
      ];
      for (final session in again) {
        await h.isCut(session);
        expect(session.installId, isNull, reason: 'it is not even greeted');
      }
      h.network.shows(found.port);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(dialled, isEmpty, reason: 'nor looked for');

      journal.release();
      await replacing;
      queue.release();
      await isOnlyTheNewOne();
      await found.close();
    }, skip: needsCryptoLibrary);

    test('does not take over a connection begun before it', () async {
      // Found by this device, which waits for it to prove who it is.
      final slow = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final connecting = slow.first;
      h.network.shows(slow.port);
      final socket = await connecting;
      // And the other way round.
      final early = await Socket.connect(
        InternetAddress.loopbackIPv4,
        h.network.port!,
      );
      early.done.ignore();
      await Future<void>.delayed(const Duration(milliseconds: 50));

      await replaced();
      await isOnlyTheNewOne();
      h.sync().startSearching();
      await until(() => h.network.starts == 2);

      try {
        final late = h.talks(
          phone,
          await TcpSyncLink.accept(socket, root: h.root, key: phone.key.secret),
        );
        await h.isCut(late);
        expect(late.installId, isNull);
      } on SyncLinkClosed {
        // Closed before it even knew.
      }
      final channel = await DeviceChannel.dial(
        root: h.root,
        key: phone.key.secret,
      );
      early.add(await channel.opening());
      // Its side of the handshake, and nothing more.
      await early
          .asyncMap(channel.receive)
          .forEach((received) {
            expect(received.frames, isEmpty);
            if (received.reply.isNotEmpty) early.add(received.reply);
          })
          .catchError((_) {}, test: (e) => e is SocketException);
      expect(h.container.read(deviceSyncProvider).connected, isEmpty);
      h.sync().stopSearching();
    }, skip: needsCryptoLibrary);

    test('knows none of the devices that were about to be approved', () async {
      phone.vouchesFor = [
        pb.SyncPeer(installId: 'friend', publicKey: filled(8)),
      ];
      final second = await pairedFromHere('second');
      final queue = await heldQueue();
      // Each of them waits in the queue: one vouched for, one with a ticket and
      // one the person compared numbers with.
      await session.sharePeers();
      await h.connects(second);
      unawaited(h.sync().approve(met('third', filled(7))));
      await Future<void>.delayed(const Duration(milliseconds: 100));

      await replaced();
      queue.release();
      await isOnlyTheNewOne();
    }, skip: needsCryptoLibrary);

    test('does not learn of devices from one of the old one', () async {
      phone.vouchesFor = [
        pb.SyncPeer(installId: 'friend', publicKey: filled(8)),
      ];
      final queue = await heldQueue();
      await replaced();
      // Behind what settles the new identity, if it were listened to.
      await session.sharePeers();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      queue.release();
      await isOnlyTheNewOne();
    }, skip: needsCryptoLibrary);

    test('never goes by a list still being made for the old one', () async {
      phone.vouchesFor = [
        pb.SyncPeer(installId: 'friend', publicKey: filled(8)),
      ];
      h.container.invalidate(installIdProvider);
      final reading = h.keystore.hold('read', 'client.install_id');
      await session.sharePeers();
      await reading.reached;

      await takenOn();
      final seen = <String>{};
      h.container.listen(
        deviceSyncProvider,
        (_, now) => seen.addAll(now.approved.keys),
      );
      reading.release();
      await isOnlyTheNewOne();
      expect(seen, isEmpty);
    }, skip: needsCryptoLibrary);

    test('or the same one, paired again, starts over', () async {
      phone.vouchesFor = [
        pb.SyncPeer(installId: 'friend', publicKey: filled(8)),
      ];
      final queue = await heldQueue();
      final before = h.sync().ownKey;
      final accepting = h.sync().accept(
        SyncInvitation(
          from: SyncPeer(
            installId: 'laptop',
            publicKey: h.laptop.key.publicKey,
            deviceName: 'the laptop',
            approvedAtMs: 1,
          ),
          ticket: filled(5),
          addresses: const [],
          port: 0,
        ),
      );
      // Behind it in the queue, from when this device went by its old key.
      await session.sharePeers();
      final approving = h.sync().approve(met('third', filled(7)));
      await Future<void>.delayed(const Duration(milliseconds: 100));
      queue.release();
      await accepting;
      await approving;
      await h.sync().forget('nobody');
      expect(h.sync().ownKey, isNot(before));
      expect(h.container.read(deviceSyncProvider).approved.keys, ['laptop']);
      await h.isCut(session);
    }, skip: needsCryptoLibrary);

    test('that does not come about leaves everything as it was', () async {
      await h.say(h.store, 'm', 1);
      phone.open[testAccount] = h.laptop.open.remove(testAccount)!;
      final journal = h.keystore.hold('write', 'client.identity_replacement');
      final replacing = replaced();
      await journal.reached;
      await h.isCut(session);
      await until(() => h.network.port == null, 'it to leave the network');
      expect(h.container.read(deviceSyncProvider).looking, isFalse);

      journal.fail();
      await expectLater(replacing, throwsA(isA<PlatformException>()));
      await until(() => h.network.port != null, 'it to come back');
      expect((await h.container.read(identityProvider.future))!.root, h.root);
      expect(h.container.read(deviceSyncProvider).approved.keys, ['phone']);
      final again = await h.connects(phone);
      await until(() => again.messages == 1);
      phone.open.values.single.dispose();
    }, skip: needsCryptoLibrary);
  });
}
