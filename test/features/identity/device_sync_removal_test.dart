// Device sync: a device taken off, banned and starting over, tickets, a
// lost device, a device another one introduced, and connections that end.
// The device and its network are `SyncHarness`'s (test/support/sync_harness.dart).

import 'dart:async';
import 'dart:convert';

import 'package:fixnum/fixnum.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/core/crypto/device_channel.dart';
import 'package:raindrop_client/core/network/grpc/protocol.dart' as pb;
import 'package:raindrop_client/core/storage/identity_store.dart';
import 'package:raindrop_client/core/sync/sync_link.dart';
import 'package:raindrop_client/features/identity/controllers/app_lock.dart';
import 'package:raindrop_client/features/identity/controllers/device_sync.dart';
import 'package:raindrop_client/features/identity/controllers/device_sync_session.dart';
import 'package:raindrop_client/features/identity/controllers/identity_controller.dart';
import 'package:raindrop_client/features/identity/controllers/lost_device.dart';
import 'package:raindrop_client/features/identity/controllers/pairing.dart';
import 'package:raindrop_client/features/identity/controllers/vault_sync.dart';
import 'package:raindrop_client/features/identity/models/sync_peers.dart';
import 'package:raindrop_client/features/identity/models/vault.dart';
import 'package:raindrop_client/features/servers/controllers/session_controller.dart';

import '../../support/crypto_library.dart';
import '../../support/fake_device.dart';
import '../../support/sync_harness.dart';

void main() {
  final h = SyncHarness()..register();

  test('a device taken off the account is cut off for good', () async {
    await h.paired();
    final session = await h.laptopConnects();
    await until(() => session.stage == DeviceSyncStage.upToDate);

    await h.sync().forget('laptop');
    await until(
      () => h.container.read(deviceSyncProvider).connected.isEmpty,
      'the connection to end',
    );
    expect(h.container.read(deviceSyncProvider).approved, isEmpty);
    await h.say(h.store, 'after', 5);

    // It still holds the root, and tries again with what it knows.
    h.sync().startSearching();
    await until(() => h.network.port != null);
    final again = await h.laptopConnects();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(again.messages, 0);
    expect(again.isAdmitted, isFalse);
    expect(h.container.read(deviceSyncProvider).connected, isEmpty);
  }, skip: needsCryptoLibrary);

  group('this device was removed on the laptop', () {
    late SyncListener listener;
    var dials = 0;

    /// The laptop closes this device's connections without a word, until
    /// [speaks] says otherwise.
    var speaks = false;

    setUp(() async {
      if (needsCryptoLibrary != null) return;
      dials = 0;
      speaks = false;
      await h.paired();
      final session = await h.laptopConnects();
      await until(() => session.stage == DeviceSyncStage.upToDate);
      listener = await SyncListener.start(
        root: h.root,
        key: h.laptop.key.secret,
      );
      addTearDown(listener.close);
      listener.links.listen((link) {
        if (speaks) {
          h.talks(h.laptop, link);
        } else {
          unawaited(link.close());
        }
      });
      h.dialler = (address, port, {required root, required key}) {
        dials++;
        return TcpSyncLink.dial(address, port, root: root, key: key);
      };
      await session.close();
      await until(
        () => h.container.read(deviceSyncProvider).connected.isEmpty,
        'the connection to end',
      );
      h.network.shows(listener.port);
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });

    bool turnsAway() =>
        h.container.read(deviceSyncProvider).turnsAway('laptop');

    /// Dials until the laptop was asked [times] times in all.
    Future<void> asked(int times) async {
      await until(() async {
        if (dials < times) await h.sync().dialNow();
        return dials >= times;
      }, 'dial $times');
      await Future<void>.delayed(const Duration(milliseconds: 150));
    }

    test(
      'which is seen after three times, and then it is asked less',
      () async {
        await asked(2);
        expect(turnsAway(), isFalse, reason: 'twice may be bad luck');
        await asked(3);
        await until(turnsAway);
        // Once more, and from then on not every few seconds.
        await asked(4);
        await h.sync().dialNow();
        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect(dials, 4);
        h.clockNow = h.clockNow.add(const Duration(minutes: 1));
        await h.sync().dialNow();
        await until(() => dials == 5, 'a minute later');
        expect(h.container.read(deviceSyncProvider).approved.keys, [
          'laptop',
        ], reason: 'nothing is taken back on its account');
      },
      skip: needsCryptoLibrary,
    );

    test('and is forgotten once it speaks', () async {
      await asked(3);
      await until(turnsAway);
      speaks = true;
      // As when the person opens *Sync…*.
      h.sync().startSearching();
      await asked(4);
      await until(() => !turnsAway(), 'it to speak');
      expect(
        h.container.read(deviceSyncProvider).connectionOf('laptop'),
        isNotNull,
      );
    }, skip: needsCryptoLibrary);

    test('and is forgotten when this device starts again', () async {
      await asked(3);
      await until(turnsAway);
      await h.sync().startOver();
      expect(turnsAway(), isFalse);
      expect(h.container.read(deviceSyncProvider).turnedAwayBy, isEmpty);
    }, skip: needsCryptoLibrary);
  });

  group('a device that was banned starts over', () {
    Future<SyncPeers> kept() async => SyncPeers.tryDecode(
      await const IdentityStore().syncPeers(),
      rootId: rootIdOf(h.root),
    )!;

    test('with a new key, nobody approved, and the ban still there', () async {
      for (var i = 0; i < 3; i++) {
        await h.say(h.store, 'm$i', i);
      }
      await h.paired();
      final session = await h.laptopConnects();
      await until(() => session.stage == DeviceSyncStage.upToDate);
      final before = h.sync().ownKey!;
      final starts = h.network.starts;
      // Banned, and the person has another device they approved.
      await h.sync().forget('laptop');
      expect(h.container.read(deviceSyncProvider).removed, {'laptop'});
      final banned = (await kept()).removedKeys;
      expect(banned, isNotEmpty);
      await h.paired();

      await h.sync().startOver();
      // At once, not only when the list is saved.
      await h.isCut(session);
      final peers = await kept();
      expect(peers.key.publicKey, isNot(before));
      expect(h.sync().ownKey, peers.key.publicKey);
      expect(peers.peers, isEmpty);
      expect(peers.issued, isEmpty, reason: 'no ticket is left to use');
      expect(peers.removedKeys, banned);
      expect(peers.removedDevices.keys, ['laptop']);
      final state = h.container.read(deviceSyncProvider);
      expect(state.approved, isEmpty);
      expect(state.connected, isEmpty);
      expect(state.removed, {'laptop'});
      expect(state.wasRemoved('laptop'), isTrue);
      expect(await h.count(h.store), 3, reason: 'the messages stay');

      // Back on the network with the new key: the listener is a new one.
      h.sync().startSearching();
      await until(() => h.network.port != null && h.network.starts > starts);

      // The device that was lost, with the key it had, is no better off.
      final old = await h.laptopConnects();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(old.isAdmitted, isFalse);
      expect(old.messages, 0);
      expect(h.container.read(deviceSyncProvider).connected, isEmpty);
    }, skip: needsCryptoLibrary);

    test('is let in by the numbers on the device that had banned it, and the '
        'list shared with the others', () async {
      await h.paired();
      final session = await h.laptopConnects();
      await until(() => session.stage == DeviceSyncStage.upToDate);
      await h.sync().forget('laptop');
      await h.isCut(session);
      h.sync().startSearching();
      await until(() => h.network.port != null);

      // As things were: its key is closed before it says anything.
      final stuck = await h.laptopConnects();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(stuck.installId, isNull);
      expect(stuck.turnedAway, isTrue, reason: 'all it can tell');
      expect(h.container.read(deviceSyncProvider).connected, isEmpty);
      expect(h.container.read(deviceSyncProvider).wasRemoved('laptop'), isTrue);

      // It starts over: the same install id under a key nobody knows.
      final again = FakeDevice('laptop', await SyncKey.generate())
        ..open[testAccount] = await h.newStore()
        ..approves(SyncKey(secret: Uint8List(0), publicKey: h.sync().ownKey!));
      addTearDown(again.open[testAccount]!.dispose);
      await h.say(h.store, 'before', 1);
      final talking = await h.connects(again);
      await until(() => talking.stage == DeviceSyncStage.waitingThere);
      final waiting = await h.numberOf('laptop');
      expect(waiting.checkNumber, await h.numberAt(talking));
      expect(await h.count(again.open[testAccount]!), 0);

      expect(await h.sync().approve(waiting), isTrue);
      await until(() => talking.messages == 1);
      final peers = await kept();
      expect(peers.isApproved(again.key.publicKey), isTrue);
      expect(peers.peers['laptop']!.publicKey, again.key.publicKey);
      expect(peers.isRemoved(h.laptop.key.publicKey), isTrue);
      expect(peers.told.single.publicKey, again.key.publicKey);
      expect(
        h.container.read(deviceSyncProvider).approved['laptop']!.publicKey,
        again.key.publicKey,
      );
    }, skip: needsCryptoLibrary);

    test('is a no for one that comes with a key that is banned', () async {
      await h.paired();
      final session = await h.laptopConnects();
      await until(() => session.stage == DeviceSyncStage.upToDate);
      await h.sync().forget('laptop');
      h.sync().startSearching();
      await until(() => h.network.port != null);
      // What is on the screen was made with a key that is banned meanwhile.
      final shown = ConnectedDevice(
        installId: 'laptop',
        deviceName: 'Laptop',
        publicKey: h.laptop.key.publicKey,
        stage: DeviceSyncStage.waitingHere,
        checkNumber: '11111',
      );
      expect(await h.sync().approve(shown), isFalse);
      expect(h.container.read(deviceSyncProvider).approved, isEmpty);
    }, skip: needsCryptoLibrary);
  });

  /// The laptop tries with its ticket and is not let in.
  Future<void> isRefused() async {
    h.sync().startSearching();
    await until(() => h.network.port != null);
    await h.say(h.store, 'after', 5);
    final again = await h.laptopConnects();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(again.messages, 0);
    expect(h.container.read(deviceSyncProvider).approved, isEmpty);
  }

  test('removing every other device cancels a ticket nobody used', () async {
    await h.paired();
    await h.sync().forget(null);
    await isRefused();
  }, skip: needsCryptoLibrary);

  test('removing one device cancels a ticket nobody used', () async {
    await h.paired();
    await h.sync().forget('some other device');
    await isRefused();
  }, skip: needsCryptoLibrary);

  test('a pairing that did not come about gives its ticket back', () async {
    final invitation = (await h.sync().invite())!;
    h.laptop
      ..approves(SyncKey(secret: Uint8List(0), publicKey: h.sync().ownKey!))
      ..ticketToShow = invitation.ticket;
    await h.sync().takeBack(invitation);
    await isRefused();
  }, skip: needsCryptoLibrary);

  test('a lost device is cut off before any server is asked', () async {
    await h.paired();
    final session = await h.laptopConnects();
    await until(() => session.stage == DeviceSyncStage.upToDate);

    // No server answers, so whatever waits for the servers has not run yet.
    final answer = Completer<ServerSession?>();
    Sessions.hold = answer;
    h.container.invalidate(serverSessionProvider(testAccount));
    final removing = h.container
        .read(lostDeviceProvider.notifier)
        .remove('laptop');
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(h.container.read(deviceSyncProvider).connected, isEmpty);
    expect(h.container.read(deviceSyncProvider).approved, isEmpty);

    // It comes back meanwhile, and is refused.
    h.sync().startSearching();
    await until(() => h.network.port != null);
    final again = await h.laptopConnects();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(again.isAdmitted, isFalse);
    expect(again.messages, 0);

    answer.complete(null);
    final results = await removing;
    expect(results.single.failure, isNotNull);
    expect(h.container.read(deviceSyncProvider).approved, isEmpty);
  }, skip: needsCryptoLibrary);

  group('the ticket this device was given', () {
    late StolenDevice phone;
    // Another device's ticket, which only the store says of, here.
    final other = filled(9);

    Future<SyncPeers> stored() async => SyncPeers.tryDecode(
      await const IdentityStore().syncPeers(),
      rootId: rootIdOf(h.root),
    )!;

    setUp(() async {
      if (needsCryptoLibrary != null) return;
      phone = StolenDevice('phone', await SyncKey.generate());
    });

    /// Paired from the phone, which was given a ticket by this device's pairing
    /// and now admits this one.
    Future<void> paired() async {
      await h.sync().accept(
        SyncInvitation(
          from: SyncPeer(
            installId: 'phone',
            publicKey: phone.key.publicKey,
            deviceName: 'the phone',
            approvedAtMs: 1,
          ),
          ticket: filled(5),
          addresses: const [],
          port: 0,
        ),
      );
      // Another ticket, of another device, that is kept as it is.
      final peers = await stored();
      await const IdentityStore().saveSyncPeers(
        peers.withTicket(other, filled(9)).encode(),
      );
      await h.restarts();
      phone.approves(
        SyncKey(secret: Uint8List(0), publicKey: h.sync().ownKey!),
      );
      h.sync().startSearching();
      await until(() => h.network.port != null);
    }

    test('is spent by the first list from the device it was for', () async {
      await paired();
      final session = await h.connects(phone);
      await until(() => phone.greetings.isNotEmpty, 'the greeting');
      expect(phone.greetings.single.hasTicket(), isTrue);

      await until(
        () async => (await stored()).ticketFor(phone.key.publicKey) == null,
        'the ticket to be spent',
      );
      expect((await stored()).ticketFor(other), filled(9));

      // The next greeting carries no ticket, and the phone is still let in.
      await session.close();
      await until(() => saying(h.container, 'phone') == null, 'the end');
      await h.connects(phone);
      await until(() => phone.greetings.length == 2, 'the next greeting');
      expect(phone.greetings.last.hasTicket(), isFalse);
      await until(
        () => saying(h.container, 'phone')?.stage == DeviceSyncStage.upToDate,
        'the phone to be approved again',
      );
    }, skip: needsCryptoLibrary);
  });

  group('a device another one introduced', () {
    late StolenDevice phone, planted, deeper;
    late DeviceSyncSession phones, planteds;

    DeviceSyncState state() => h.container.read(deviceSyncProvider);

    pb.SyncPeer named(
      FakeDevice device, {
      List<Uint8List> via = const [],
      int at = 1,
    }) => pb.SyncPeer(
      installId: device.name,
      publicKey: device.key.publicKey,
      deviceName: 'the ${device.name}',
      introducedBy: via,
      approvedAtMs: Int64(at),
    );

    /// The vault says it of [names], as somebody with the root may have
    /// written it.
    Future<void> vaultSays(
      List<String> names, {
      required int at,
      bool removed = true,
    }) async {
      await h.container
          .read(vaultProvider.notifier)
          .takeFromDevice(
            names
                .fold(
                  const Vault(),
                  (vault, name) => vault.withDevice(
                    VaultDevice(
                      installId: name,
                      name: name,
                      platform: 'ios',
                      updatedAtMs: at,
                      removed: removed,
                    ),
                  ),
                )
                .toBytes(),
            root: h.root,
          );
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }

    Future<SyncPeers> stored() async => SyncPeers.tryDecode(
      await const IdentityStore().syncPeers(),
      rootId: rootIdOf(h.root),
    )!;

    int now() => DateTime.now().millisecondsSinceEpoch;
    const hour = 60 * 60 * 1000;

    Future<StolenDevice> device(String name) async => StolenDevice(
      name,
      await SyncKey.generate(),
    )..approves(SyncKey(secret: Uint8List(0), publicKey: h.sync().ownKey!));

    Future<StolenDevice> pairedFromHere(String name) async {
      final ticket = (await h.sync().invite())!.ticket;
      return (await device(name))..ticketToShow = ticket;
    }

    Future<void> isRefused(FakeDevice device) async {
      final session = await h.connects(device);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(session.isAdmitted, isFalse, reason: device.name);
      expect(session.messages, 0);
    }

    Set<String> via(String name) => {
      for (final key in state().approved[name]!.introducedBy)
        for (final device in [phone, planted, deeper, h.laptop])
          if (listEquals(device.key.publicKey, key)) device.name,
    };

    /// Paired from here, the phone names a device it planted, and that one
    /// names another.
    setUp(() async {
      if (needsCryptoLibrary != null) return;
      phone = await pairedFromHere('phone');
      planted = await device('planted');
      deeper = await device('deeper');
      phone.vouchesFor = [named(planted)];
      planted.vouchesFor = [named(deeper)];
      phones = await h.connects(phone);
      await until(() => state().approved.containsKey('planted'));
      planteds = await h.connects(planted);
      await until(() => state().approved.containsKey('deeper'));
    });

    test('goes with it, and is refused from then on', () async {
      expect(via('phone'), isEmpty);
      expect(via('planted'), {'phone'});
      expect(via('deeper'), {'planted'});
      planted.open[testAccount] = await h.newStore();
      await h.say(h.store, 'before', 1);
      await until(() => planteds.messages == 1, 'the planted one to get it');

      await h.sync().forget('phone');
      expect(state().approved, isEmpty);
      await h.isCut(phones);
      await h.isCut(planteds);
      await h.say(h.store, 'after', 2);
      h.sync().startSearching();
      await until(() => h.network.port != null);
      for (final device in [phone, planted, deeper]) {
        await isRefused(device);
      }
      // Nor does it come back by the word of a device that stays.
      final friend = await pairedFromHere('friend');
      friend.vouchesFor = [named(planted), named(deeper)];
      await h.connects(friend);
      await until(() => friend.lists.isNotEmpty && state().approved.isNotEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(state().approved.keys, ['friend']);
      planted.open.values.single.dispose();
    }, skip: needsCryptoLibrary);

    test('is cut off at once, whatever is queued', () async {
      final hold = h.keystore.hold('write', 'client.device_sync');
      unawaited(h.sync().invite());
      await hold.reached;
      final removing = h.sync().forget('phone');
      await h.isCut(planteds);
      hold.release();
      await removing;
      expect(state().approved, isEmpty);
    }, skip: needsCryptoLibrary);

    test('goes with it on the others, by what this one tells them', () async {
      final friend = await pairedFromHere('friend');
      await h.connects(friend);
      List<SyncPeer> told() => [
        for (final peer in friend.lists.last.peers)
          SyncPeer(
            installId: peer.installId,
            publicKey: Uint8List.fromList(peer.publicKey),
            deviceName: peer.deviceName,
            approvedAtMs: 1,
            introducedBy: [
              for (final key in peer.introducedBy) Uint8List.fromList(key),
            ],
          ),
      ];
      // As a third device keeps it.
      var third = (await SyncPeers.fresh(h.root)).approve(
        SyncPeer(
          installId: 'this',
          publicKey: h.sync().ownKey!,
          deviceName: '',
          approvedAtMs: 1,
        ),
      );
      void hears() => third = third.learn(
        told(),
        [
          for (final key in friend.lists.last.removedKeys)
            Uint8List.fromList(key),
        ],
        from: h.sync().ownKey!,
        ownInstallId: 'third',
      );
      await until(() => friend.lists.lastOrNull?.peers.length == 4);
      hears();
      expect(
        third.peers.keys,
        unorderedEquals(['this', 'phone', 'planted', 'deeper', 'friend']),
      );
      expect(third.peers['deeper']!.introducedBy, [
        h.sync().ownKey,
        planted.key.publicKey,
        phone.key.publicKey,
      ]);

      await h.sync().forget('phone');
      await until(() => friend.lists.last.removedKeys.isNotEmpty);
      hears();
      expect(third.peers.keys, unorderedEquals(['this', 'friend']));
      for (final device in [phone, planted, deeper]) {
        expect(third.isRemoved(device.key.publicKey), isTrue);
      }
    }, skip: needsCryptoLibrary);

    test('goes when another device says that one was removed', () async {
      final friend = await pairedFromHere('friend');
      final session = await h.connects(friend);
      await until(() => state().approved.containsKey('friend'));
      friend.saysRemoved = [phone.key.publicKey];
      await session.sharePeers();
      await until(() => state().approved.length == 1, 'all three to go');
      expect(state().approved.keys, ['friend']);
      await h.isCut(planteds);
    }, skip: needsCryptoLibrary);

    test('goes when the vault says that one was removed', () async {
      await h.container
          .read(vaultProvider.notifier)
          .takeFromDevice(
            const Vault()
                .withDevice(
                  VaultDevice(
                    installId: 'phone',
                    name: 'Phone',
                    platform: 'ios',
                    updatedAtMs: DateTime.now().millisecondsSinceEpoch + 1000,
                    removed: true,
                  ),
                )
                .toBytes(),
            root: h.root,
          );
      await until(() => state().approved.isEmpty, 'all three to go');
      await h.isCut(planteds);
      expect(
        (await stored()).removedKeys,
        isEmpty,
        reason: 'nothing is banned',
      );
    }, skip: needsCryptoLibrary);

    test('taken off by the vault alone, is let in again once the person '
        'compares numbers, and stays', () async {
      // All of the person's devices at once, as a thief would, far ahead.
      final ahead = now() + 23 * hour;
      final own = await h.container.read(installIdProvider.future);
      final all = ['phone', 'planted', 'deeper', own];
      await vaultSays(all, at: ahead);
      expect(state().approved, isEmpty);
      await h.isCut(phones);

      h.sync().startSearching();
      await until(() => h.network.port != null);
      await h.connects(phone);
      final asked = await h.numberOf('phone');
      expect(
        asked.stage,
        DeviceSyncStage.waitingHere,
        reason: 'not refused, but asked about',
      );
      expect(await h.sync().approve(asked), isTrue);
      expect(state().approved.keys, contains('phone'));
      // What it names is let in again as well, unless that was removed itself.
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(state().approved.keys, ['phone']);

      // The entry comes back with another server's copy, and after a restart.
      await vaultSays(all, at: ahead);
      expect(state().approved.keys, ['phone']);
      await h.restarts();
      await until(() => state().approved.isNotEmpty);
      await vaultSays(all, at: ahead);
      expect(state().approved.keys, ['phone']);
    }, skip: needsCryptoLibrary);

    test('removed here, does not come back by what the vault or another '
        'device says of it', () async {
      await h.sync().forget('phone');
      final kept = await stored();
      expect(kept.removedDevices.keys, ['phone']);
      // The thief takes the removal back, far ahead, and an old friend that
      // has not heard of it goes on naming it.
      await vaultSays(['phone'], at: now() + 23 * hour, removed: false);
      final friend = await pairedFromHere('friend');
      friend.vouchesFor = [named(phone, at: now() + 23 * hour)];
      await h.connects(friend);
      await until(() => friend.lists.isNotEmpty && state().approved.isNotEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(state().approved.keys, ['friend']);
      await isRefused(phone);
      // Only under a new key, once it is paired again.
      final again = await h.sync().approve(
        ConnectedDevice(
          installId: 'phone',
          deviceName: 'the phone',
          publicKey: phone.key.publicKey,
          stage: DeviceSyncStage.waitingHere,
          checkNumber: 'the same',
        ),
      );
      expect(again, isFalse);
      await h.connects(await pairedFromHere('phone'));
      await until(() => state().approved.containsKey('phone'));
      expect((await stored()).removedKeys, kept.removedKeys);
    }, skip: needsCryptoLibrary);

    test(
      'is not brought back by one that has not heard, which is told',
      () async {
        final friend = await pairedFromHere('friend');
        final session = await h.connects(friend);
        await until(() => state().approved.containsKey('friend'));
        // Approved long ago, and heard of only now.
        final long = now() - hour;
        await vaultSays(['phone', 'watch'], at: long + 1);
        expect(
          state().approved.keys,
          unorderedEquals(['phone', 'planted', 'deeper', 'friend']),
          reason: 'the phone was approved since',
        );
        final at = now();
        await vaultSays(['phone', 'watch'], at: at + 1);
        expect(state().approved.keys, ['friend']);
        final watch = await device('watch');
        friend.vouchesFor = [
          named(watch, at: long),
          named(phone, at: long),
          named(planted, via: [phone.key.publicKey], at: at + 5),
        ];
        await session.sharePeers();
        await Future<void>.delayed(const Duration(milliseconds: 300));
        expect(state().approved.keys, ['friend']);
        final told = friend.lists.last;
        expect(
          {for (final d in told.removedDevices) d.installId: d.removedAtMs},
          {'phone': Int64(at + 1), 'watch': Int64(at + 1)},
        );
        expect(told.removedKeys, isEmpty);
        expect(
          told.peers.single.approvedAtMs.toInt(),
          state().approved['friend']!.approvedAtMs,
        );

        // The person paired the watch again on the friend.
        friend.vouchesFor = [named(watch, at: at + 2)];
        await session.sharePeers();
        await until(() => state().approved.containsKey('watch'));
        expect(state().approved['watch']!.approvedAtMs, at + 2);
        // Until the friend says that it was removed there.
        friend
          ..vouchesFor = const []
          ..saysRemovedDevices = {'watch': at + 3};
        await session.sharePeers();
        await until(() => !state().approved.containsKey('watch'));
      },
      skip: needsCryptoLibrary,
    );

    test('goes at the next start when the app was closed before it was '
        'heard', () async {
      h.container.dispose();
      await h.prefs.setIdentityVaultJson(
        const Vault()
            .withDevice(
              VaultDevice(
                installId: 'phone',
                name: 'Phone',
                platform: 'ios',
                updatedAtMs: now() + 1000,
                removed: true,
              ),
            )
            .toJson(),
      );
      h.container = h.newContainer();
      await until(
        () async => (await stored()).peers.isEmpty,
        'the list to be read',
      );
      expect((await stored()).dropped, hasLength(3));
    }, skip: needsCryptoLibrary);

    for (final (how, ticket) in [('numbers', false), ('a ticket', true)]) {
      test('stays when the person approved it here by $how', () async {
        phone.vouchesFor = [named(planted), named(h.laptop)];
        await phones.sharePeers();
        await until(() => state().approved.containsKey('laptop'));
        expect(via('laptop'), {'phone'});
        h.laptop.approves(
          SyncKey(secret: Uint8List(0), publicKey: h.sync().ownKey!),
        );
        if (ticket) h.laptop.ticketToShow = (await h.sync().invite())!.ticket;
        final session = await h.laptopConnects();
        await until(() => saying(h.container, 'laptop') != null);
        if (!ticket) await h.sync().approve(await h.numberOf('laptop'));
        await until(() => via('laptop').isEmpty);
        // The lost one goes on naming it.
        await phones.sharePeers();

        await h.sync().forget('phone');
        expect(state().approved.keys, ['laptop']);
        await h.say(h.store, 'after', 2);
        await until(() => session.messages == 1);
      }, skip: needsCryptoLibrary);
    }

    test('stays when that one is paired again', () async {
      final again = await pairedFromHere('phone');
      await h.connects(again);
      await until(
        () => listEquals(
          state().approved['phone']!.publicKey,
          again.key.publicKey,
        ),
        'the new key to be taken',
      );
      expect(
        state().approved.keys,
        unorderedEquals(['phone', 'planted', 'deeper']),
      );
      await h.isCut(phones);
      await isRefused(phone);
      await h.sync().forget('phone');
      expect(state().approved, isEmpty);
    }, skip: needsCryptoLibrary);

    test('a list over every limit does not end the connection', () async {
      phone.vouchesFor = [
        pb.SyncPeer(installId: 'x' * 1000, publicKey: filled(1)),
        pb.SyncPeer(installId: 'short', publicKey: filled(1, 5)),
        pb.SyncPeer(
          installId: 'far',
          publicKey: filled(1),
          introducedBy: [for (var i = 0; i < 5000; i++) filled(i % 250)],
        ),
        for (var i = 10; i < 250; i++)
          pb.SyncPeer(
            installId: 'many $i',
            publicKey: filled(i),
            deviceName: 'n' * 1000,
          ),
      ];
      await phones.sharePeers();
      await until(() => state().approved.length == SyncPeers.maxPeers);
      expect(state().approved['many 10']!.deviceName, hasLength(64));
      phone.saysRemoved = [
        Uint8List(0),
        for (var i = 0; i < 3000; i++)
          filled(255)
            ..[0] = i >> 8
            ..[1] = i,
      ];
      await phones.sharePeers();
      late SyncPeers kept;
      await until(() async {
        kept = SyncPeers.tryDecode(
          await const IdentityStore().syncPeers(),
          rootId: rootIdOf(h.root),
        )!;
        return kept.removedKeys.isNotEmpty;
      });
      expect(kept.removedKeys, hasLength(SyncPeers.maxRemovedKeys));
      expect(
        state().connected.keys,
        contains(base64.encode(phone.key.publicKey)),
      );
      phone.open[testAccount] = await h.newStore();
      await phones.compareAgain();
      await h.say(h.store, 'm', 1);
      await until(() => phones.messages == 1);
      phone.open.values.single.dispose();
    }, skip: needsCryptoLibrary);

    test('is told where it came from when this one is paired', () async {
      final tablet = await device('tablet');
      await h.sync().accept(
        SyncInvitation(
          from: SyncPeer(
            installId: 'phone',
            publicKey: phone.key.publicKey,
            deviceName: 'the phone',
            approvedAtMs: 1,
          ),
          ticket: filled(5),
          addresses: const [],
          port: 0,
          peers: [
            SyncPeer(
              installId: 'tablet',
              publicKey: tablet.key.publicKey,
              deviceName: 'the tablet',
              approvedAtMs: 1,
              introducedBy: [h.laptop.key.publicKey],
            ),
          ],
        ),
      );
      expect(via('phone'), isEmpty);
      expect(via('tablet'), {'phone', 'laptop'});
      // And passes it on to the next.
      final invited = (await h.sync().invite())!.peers;
      expect(invited.singleWhere((p) => p.installId == 'tablet').introducedBy, [
        phone.key.publicKey,
        h.laptop.key.publicKey,
      ]);
      await h.sync().forget('phone');
      expect(state().approved, isEmpty);
    }, skip: needsCryptoLibrary);

    test('that pairs this one is let in, though the vault it brings calls it '
        'removed', () async {
      final tablet = await device('tablet');
      final at = now() + 23 * hour;
      await vaultSays(['phone', 'tablet'], at: at);
      SyncPeer peer(FakeDevice device, int at) => SyncPeer(
        installId: device.name,
        publicKey: device.key.publicKey,
        deviceName: '',
        approvedAtMs: at,
      );
      Future<void> accepts({required int tabletAt}) => h.sync().accept(
        SyncInvitation(
          from: peer(phone, 1),
          ticket: filled(5),
          addresses: const [],
          port: 0,
          peers: [peer(tablet, tabletAt)],
        ),
      );
      // The phone has not heard that the tablet was removed.
      await accepts(tabletAt: at - hour);
      expect(state().approved.keys, ['phone']);
      expect(state().approved['phone']!.approvedAtMs, at + 1);
      // It approved it again.
      await accepts(tabletAt: at + 1);
      expect(state().approved.keys, ['phone', 'tablet']);
      await vaultSays(['phone', 'tablet'], at: at);
      expect(state().approved.keys, ['phone', 'tablet']);
    }, skip: needsCryptoLibrary);
  });

  test('connections end at once, whatever the system takes its time '
      'over', () async {
    final lock = h.container.read(appLockProvider.notifier) as TestLock;
    await h.paired();
    final session = await h.laptopConnects();
    await until(() => session.stage == DeviceSyncStage.upToDate);

    final stopping = Completer<void>();
    h.network.busy = stopping.future;
    lock.lock();
    await h.isCut(session);

    final starting = Completer<void>();
    h.network.busy = starting.future;
    lock.unlock();
    stopping.complete();
    await until(() => h.network.port != null);
    final again = await h.laptopConnects();
    await until(() => again.installId != null, 'this device to greet it');
    final forgotten = h.sync().forget('laptop');
    await h.isCut(again);
    expect(h.container.read(deviceSyncProvider).approved, isNotEmpty);

    starting.complete();
    await forgotten;
    expect(h.container.read(deviceSyncProvider).approved, isEmpty);
  }, skip: needsCryptoLibrary);
}
