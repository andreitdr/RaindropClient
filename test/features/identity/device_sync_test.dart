// Device sync: being on the network, pairing, the numbers, a device that
// stops reading, and finding a device by itself.
// The device and its network are `SyncHarness`'s (test/support/sync_harness.dart).

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/core/crypto/device_channel.dart';
import 'package:raindrop_client/core/network/grpc/protocol.dart' as pb;
import 'package:raindrop_client/core/storage/identity_store.dart';
import 'package:raindrop_client/core/sync/sync_link.dart';
import 'package:raindrop_client/features/identity/controllers/device_sync.dart';
import 'package:raindrop_client/features/identity/controllers/device_sync_session.dart';
import 'package:raindrop_client/features/identity/controllers/vault_sync.dart';
import 'package:raindrop_client/features/identity/models/sync_peers.dart';
import 'package:raindrop_client/features/identity/models/vault.dart';

import '../../support/crypto_library.dart';
import '../../support/raw_device.dart';
import '../../support/silent_device.dart';
import '../../support/sync_harness.dart';

void main() {
  final h = SyncHarness()..register();

  test('stays off the network until there is a device to meet', () async {
    h.container.read(deviceSyncProvider);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(h.network.starts, 0);
    expect(h.container.read(deviceSyncProvider).looking, isFalse);

    final invitation = (await h.sync().invite())!;
    expect(h.network.starts, 1);
    expect(invitation.port, h.network.port);
    expect(h.network.recognised, hasLength(3));
    expect(h.network.recognised, contains(h.network.tag));
    expect(h.container.read(deviceSyncProvider).looking, isTrue);
  }, skip: needsCryptoLibrary);

  test('a device paired from here gets the history, and is kept', () async {
    for (var i = 0; i < 20; i++) {
      await h.say(h.store, 'm$i', i);
    }
    await h.paired();
    final session = await h.laptopConnects();
    await until(() => session.messages == 20);
    await until(() => saying(h.container, 'laptop')?.gaveEverything ?? false);
    expect(await h.count(h.laptop.open[testAccount]!), 20);

    final approved = h.container.read(deviceSyncProvider).approved['laptop']!;
    expect(approved.publicKey, h.laptop.key.publicKey);
    final kept = SyncPeers.tryDecode(
      await const IdentityStore().syncPeers(),
      rootId: rootIdOf(h.root),
    )!;
    expect(kept.isApproved(h.laptop.key.publicKey), isTrue);
    expect(kept.issued, isEmpty, reason: 'a ticket works once');

    // It was told of the server, too.
    expect(h.laptop.vaultItems.join(','), contains('one.example'));

    // And what is new follows, both ways.
    await h.say(h.store, 'later', 100);
    await until(() => session.messages == 21);
    await until(
      () => h.container.read(deviceSyncProvider).lastSynced['laptop'] != null,
    );
  }, skip: needsCryptoLibrary);

  test('a device nobody approved gets nothing until the person does', () async {
    await h.say(h.store, 'private', 1);
    h.sync().startSearching();
    await until(() => h.network.port != null);
    h.laptop.approves(
      SyncKey(secret: Uint8List(0), publicKey: h.sync().ownKey!),
    );
    final session = await h.laptopConnects();
    await until(() => session.stage == DeviceSyncStage.waitingThere);
    final waiting = await h.numberOf('laptop');
    expect(waiting.stage, DeviceSyncStage.waitingHere);
    expect(h.container.read(deviceSyncProvider).approved, isEmpty);
    expect(await h.count(h.laptop.open[testAccount]!), 0);
    // Both screens show one number.
    expect(waiting.checkNumber, await h.numberAt(session));

    expect(await h.sync().approve(waiting), isTrue);
    await until(() => session.messages == 1);
    h.sync().stopSearching();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(h.network.port, isNotNull, reason: 'there is a device to meet now');
  }, skip: needsCryptoLibrary);

  test('a device is not approved before there is a number', () async {
    h.sync().startSearching();
    await until(() => h.network.port != null);
    final somebody = await RawDevice.connect(
      'laptop',
      h.network.port!,
      root: h.root,
      key: h.laptop.key,
    );
    await somebody.greets();
    ConnectedDevice? shown() => saying(h.container, 'laptop');
    await until(() => shown() != null);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(shown()!.checkNumber, isNull);
    expect(await h.sync().approve(shown()!), isFalse);
    expect(h.container.read(deviceSyncProvider).approved, isEmpty);

    await until(() => somebody.theirNonce != null, 'its part of the number');
    await somebody.reveals();
    expect((await h.numberOf('laptop')).checkNumber, somebody.number);
    // It goes with the connection.
    await somebody.link.close();
    await until(() => shown() == null);
  }, skip: needsCryptoLibrary);

  group('somebody who says it is the laptop', () {
    /// Somebody else with the root, with a key of its own, saying [id].
    Future<RawDevice> impostor(String id, {bool reveals = true}) async {
      final somebody = await RawDevice.connect(
        id,
        h.network.port!,
        root: h.root,
        key: await SyncKey.generate(),
      );
      await somebody.greets();
      if (reveals) {
        await until(() => somebody.theirNonce != null, 'its nonce');
        await somebody.reveals();
      }
      return somebody;
    }

    test('does not take the place of the laptop, nor take it away on '
        'leaving', () async {
      await h.paired();
      final session = await h.laptopConnects();
      await until(() => session.stage == DeviceSyncStage.upToDate);
      DeviceSyncState state() => h.container.read(deviceSyncProvider);
      await until(
        () => state().connectionOf('laptop')?.stage == DeviceSyncStage.upToDate,
        'the laptop to be level',
      );
      final real = state().connectionOf('laptop')!;
      expect(real.publicKey, h.laptop.key.publicKey);

      final somebody = await impostor('laptop');
      await until(
        () => state().connectedAs('laptop').isNotEmpty,
        'the other to show',
      );
      expect(state().connected, hasLength(2));
      expect(
        state().connectedAs('laptop').single.publicKey,
        somebody.key.publicKey,
      );
      expect(state().connectionOf('laptop')!.publicKey, h.laptop.key.publicKey);
      expect(state().connectionOf('laptop')!.stage, DeviceSyncStage.upToDate);
      expect(state().connectionOf('laptop')!.checkNumber, real.checkNumber);

      await somebody.link.close();
      await until(() => state().connectedAs('laptop').isEmpty, 'it to go');
      expect(state().connectionOf('laptop')?.publicKey, h.laptop.key.publicKey);
      expect(state().connected, hasLength(1));
      // What was approved is shown of it, and the time it was level is the
      // laptop's alone.
      expect(state().approved['laptop']!.deviceName, 'the laptop');
      expect(state().lastSynced.keys, ['laptop']);
    }, skip: needsCryptoLibrary);

    test('is nobody\'s connection while no device is approved', () async {
      h.sync().startSearching();
      await until(() => h.network.port != null);
      final somebody = await impostor('laptop');
      await until(() => saying(h.container, 'laptop') != null);
      expect(
        h.container.read(deviceSyncProvider).connectionOf('laptop'),
        isNull,
        reason: 'nobody approved it',
      );
      expect(h.container.read(deviceSyncProvider).lastSynced, isEmpty);
      await somebody.link.close();
    }, skip: needsCryptoLibrary);
  });

  group('how often a number is shown to a device nobody approved', () {
    Future<RawDevice> asks() async {
      final somebody = await RawDevice.connect(
        'tablet',
        h.network.port!,
        root: h.root,
        key: await SyncKey.generate(),
      );
      await somebody.greets();
      return somebody;
    }

    /// Whether the number was shown, and the connection closed again.
    Future<bool> isShown() async {
      final somebody = await asks();
      final shown = await Future.any([
        until(() => somebody.theirNonce != null).then((_) => true),
        until(() => somebody.isCut).then((_) => false),
      ]);
      await somebody.link.close();
      await until(
        () => h.container.read(deviceSyncProvider).connected.isEmpty,
        'it to go',
      );
      return shown;
    }

    test('is ten times a minute at most, over all of them, and then '
        'again', () async {
      h.sync().startSearching();
      await until(() => h.network.port != null);
      for (var i = 0; i < 10; i++) {
        expect(await isShown(), isTrue, reason: 'number ${i + 1}');
        h.clockNow = h.clockNow.add(const Duration(seconds: 1));
      }
      // Each with a key of its own, as somebody in the middle would.
      final eleventh = await asks();
      await until(() => eleventh.isCut, 'the session to end');
      expect(eleventh.theirNonce, isNull);
      expect(await isShown(), isFalse);

      // The first was shown a minute ago, and the second a second later.
      h.clockNow = h.clockNow.add(const Duration(seconds: 50));
      expect(await isShown(), isTrue);
      expect(await isShown(), isFalse, reason: 'only the one that left');
      h.clockNow = h.clockNow.add(const Duration(minutes: 1));
      expect(await isShown(), isTrue);
    }, skip: needsCryptoLibrary);

    test('does not hold up a device that is approved', () async {
      await h.paired();
      final first = await h.laptopConnects();
      await until(() => first.stage == DeviceSyncStage.upToDate);
      await first.close();
      await until(
        () => h.container.read(deviceSyncProvider).connected.isEmpty,
        'the laptop to go',
      );
      var shown = 0;
      while (await isShown()) {
        shown++;
        expect(shown, lessThan(11), reason: 'the cap never came');
      }
      final again = await h.laptopConnects();
      await until(
        () => again.checkNumber != null,
        'the number of the approved laptop',
      );
      // And it was not counted: the next minute starts with all ten.
      await again.close();
      h.clockNow = h.clockNow.add(const Duration(minutes: 1));
      expect(await isShown(), isTrue);
    }, skip: needsCryptoLibrary);
  });

  test('a number is for one connection, and what it approves is the key it '
      'was made with', () async {
    await h.say(h.store, 'private', 1);
    h.sync().startSearching();
    await until(() => h.network.port != null);
    h.laptop.approves(
      SyncKey(secret: Uint8List(0), publicKey: h.sync().ownKey!),
    );
    final first = await h.laptopConnects();
    final compared = await h.numberOf('laptop');
    expect(compared.checkNumber, await h.numberAt(first));

    // The connection is lost, and they find each other again.
    await first.close();
    await until(
      () => h.container.read(deviceSyncProvider).connected.isEmpty,
      'the number to go',
    );
    final second = await h.laptopConnects();
    final now = await h.numberOf('laptop');
    expect(now.checkNumber, await h.numberAt(second));
    expect(now.checkNumber, isNot(compared.checkNumber));

    // It was lost while the person unlocked: what they compared was the same
    // device's, which is there over another connection.
    expect(await h.sync().approve(compared), isTrue);
    expect(
      h.container.read(deviceSyncProvider).approved['laptop']!.publicKey,
      h.laptop.key.publicKey,
    );
    await until(() => second.messages == 1);
  }, skip: needsCryptoLibrary);

  test('the number of a connection goes as soon as another takes its '
      'place', () async {
    h.sync().startSearching();
    await until(() => h.network.port != null);
    // Of the two, the connection this device makes is kept.
    final own = h.sync().ownKey!;
    var key = await SyncKey.generate();
    while (!sortsFirst(own, key.publicKey)) {
      key = await SyncKey.generate();
    }
    final listener = await SyncListener.start(root: h.root, key: key.secret);
    final replacing = listener.links.first;
    final tablet = await RawDevice.connect(
      'tablet',
      h.network.port!,
      root: h.root,
      key: key,
    );
    await tablet.greets();
    await until(() => tablet.theirNonce != null, 'its part of the number');
    await tablet.reveals();
    expect((await h.numberOf('tablet')).checkNumber, tablet.number);

    // The other end of the new one says nothing yet.
    h.network.shows(listener.port);
    final silent = await replacing;
    await until(() => tablet.isCut, 'the first connection to end');
    expect(saying(h.container, 'tablet')?.checkNumber, isNull);
    await silent.close();
    await listener.close();
  }, skip: needsCryptoLibrary);

  group('a device that stops reading', () {
    final silent = <SilentDevice>[];
    tearDown(() {
      for (final device in silent) {
        device.close();
      }
      silent.clear();
    });

    /// Paired from here, and approved by its ticket.
    Future<SilentDevice> connects(String name) async {
      final ticket = (await h.sync().invite())!.ticket;
      final device = await SilentDevice.connect(
        h.network.port!,
        root: h.root,
        key: await SyncKey.generate(),
      );
      silent.add(device);
      await device.says(
        pb.DeviceSyncFrame(
          hello: pb.SyncHello(
            version: 1,
            installId: name,
            ticket: ticket,
            checkCommitment: Uint8List(syncCheckLength),
          ),
        ),
      );
      await until(
        () => saying(h.container, name) != null,
        '$name to be let in',
      );
      return device;
    }

    /// Has this device tell everybody connected more than the buffers hold.
    Future<void> fillsTheBuffers(SilentDevice device) async {
      final vault = const Vault().withDevice(
        VaultDevice(
          installId: 'large',
          name: 'x' * (8 << 20),
          platform: 'macos',
          updatedAtMs: 1,
        ),
      );
      await device.says(
        pb.DeviceSyncFrame(vault: pb.SyncVault(vault: vault.toBytes())),
      );
      await until(
        () => h.container.read(vaultProvider).devices.containsKey('large'),
        'the vault to be taken in',
      );
      // Being sent by now: a change of the vault waits for half a second.
      await Future<void>.delayed(const Duration(milliseconds: 900));
    }

    test('cannot hold up its own removal', () async {
      await fillsTheBuffers(await connects('phone'));
      await h.sync().forget('phone').timeout(const Duration(seconds: 1));
      await until(
        () => h.container.read(deviceSyncProvider).connected.isEmpty,
        'the connection to end',
      );
      expect(
        h.container.read(deviceSyncProvider).approved.keys,
        isNot(contains('phone')),
      );
    }, skip: needsCryptoLibrary);

    test('cannot hold up removing every device, nor can two', () async {
      final phone = await connects('phone');
      await connects('tablet');
      await fillsTheBuffers(phone);
      await h.sync().forget(null).timeout(const Duration(seconds: 1));
      await until(
        () => h.container.read(deviceSyncProvider).connected.isEmpty,
        'the connections to end',
      );
      expect(h.container.read(deviceSyncProvider).approved, isEmpty);
    }, skip: needsCryptoLibrary);
  });

  test('finds a device by itself, and keeps one connection of two', () async {
    await h.say(h.store, 'm', 1);
    h.laptop.open[testAccount]!.dispose();
    h.laptop.open[testAccount] = await h.newStore(inChannel: true);
    await h.paired();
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
    h.network.shows(listener.port);
    await until(() => h.sessions.any((s) => s.messages == 1));
    expect(await h.count(h.laptop.open[testAccount]!), 1);

    // The other finds this one as well. What came before still counts.
    await h.say(h.laptop.open[testAccount]!, 'from the laptop', 3);
    await until(() => saying(h.container, 'laptop')?.messages == 1);
    await h.laptopConnects();
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(h.container.read(deviceSyncProvider).connected.keys, [
      base64.encode(h.laptop.key.publicKey),
    ], reason: 'still level, over whichever of the two was kept');
    await h.say(h.store, 'later', 2);
    await until(() async => await h.count(h.laptop.open[testAccount]!) == 3);
    await listener.close();
  }, skip: needsCryptoLibrary);
}
