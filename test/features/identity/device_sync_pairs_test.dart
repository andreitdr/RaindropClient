// Device sync: two whole devices that find each other.
// The device and its network are `SyncHarness`'s (test/support/sync_harness.dart).

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/core/crypto/mls_crypto_engine.dart';
import 'package:raindrop_client/features/identity/controllers/device_sync.dart';
import 'package:raindrop_client/features/identity/controllers/identity_controller.dart';
import 'package:raindrop_client/features/security/controllers/device_setup_controller.dart';

import '../../support/crypto_library.dart';
import '../../support/held_keystore.dart';
import '../../support/sync_harness.dart';

void main() {
  final h = SyncHarness()..register();

  group('two devices that find each other', () {
    late ProviderContainer other;
    late FakeNetwork others;
    late MlsCryptoEngine othersStore;

    /// The numbers each has shown, with null for none.
    final here = <String?>[], there = <String?>[];

    /// This device has the key that sorts first.
    late bool hereFirst;

    String? shown(ProviderContainer on) => on
        .read(deviceSyncProvider)
        .connected
        .values
        .map((device) => device.checkNumber)
        .firstOrNull;

    setUp(() async {
      if (needsCryptoLibrary != null) return;
      here.clear();
      there.clear();
      h.sync().startSearching();
      await until(() => h.network.port != null);

      // Another whole device, with a keystore and a network of its own. This
      // one has read what it needs of its keystore by now.
      final own = await h.container.read(installIdProvider.future);
      h.keystore = HeldKeystore({
        'client.root': base64.encode(h.root),
        'client.recovery_seed': base64.encode(Uint8List(32)),
      });
      final ownNetwork = h.network, ownStore = h.store;
      h.network = others = FakeNetwork();
      h.store = othersStore = await h.newStore(inChannel: true);
      other = h.newContainer();
      expect(await other.read(installIdProvider.future), isNot(own));
      other.read(deviceSyncProvider.notifier).startSearching();
      await until(() => others.port != null);
      // Read when they are first used.
      await other.read(cryptoEngineProvider(testAccount).future);
      h.network = ownNetwork;
      h.store = ownStore;
      await h.container.read(cryptoEngineProvider(testAccount).future);

      hereFirst = sortsFirst(
        h.sync().ownKey!,
        other.read(deviceSyncProvider.notifier).ownKey!,
      );
      for (final (on, numbers) in [(h.container, here), (other, there)]) {
        on.listen(deviceSyncProvider, (_, _) {
          final now = shown(on);
          if (numbers.isEmpty || numbers.last != now) numbers.add(now);
        });
      }
    });
    tearDown(() async {
      if (needsCryptoLibrary != null) return;
      other.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      othersStore.dispose();
    });

    Future<void> settled() async {
      await until(() => shown(h.container) != null && shown(other) != null);
      // Longer than the number of a connection that goes is held back.
      await Future<void>.delayed(const Duration(milliseconds: 2500));
      expect(shown(h.container), isNotNull);
      expect(shown(h.container), shown(other));
    }

    test('at once show one number, and it does not change', () async {
      h.network.shows(others.port!);
      others.shows(h.network.port!);
      await settled();
      expect(here.nonNulls, hasLength(1), reason: '$here');
      expect(there.nonNulls, hasLength(1), reason: '$there');
    }, skip: needsCryptoLibrary);

    for (final gap in [5, 40, 300]) {
      test('$gap ms apart show one number, and it does not change', () async {
        // First the connection that the other of the two replaces.
        void dials({required bool first}) => first == hereFirst
            ? h.network.shows(others.port!)
            : others.shows(h.network.port!);
        dials(first: false);
        await Future<void>.delayed(Duration(milliseconds: gap));
        dials(first: true);
        await settled();
        expect(here.nonNulls, hasLength(1), reason: '$here');
        expect(there.nonNulls, hasLength(1), reason: '$there');
      }, skip: needsCryptoLibrary);
    }

    test('one long after the other: both leave the old number', () async {
      void dials({required bool first}) => first == hereFirst
          ? h.network.shows(others.port!)
          : others.shows(h.network.port!);
      dials(first: false);
      await settled();
      final old = shown(h.container);
      dials(first: true);
      await until(() => here.length > 2 && there.length > 2);
      await settled();
      expect(shown(h.container), isNot(old));
      // The old one is gone before the new one is there, on both.
      expect(here.skip(here.indexOf(old)), [old, null, shown(h.container)]);
      expect(there.skip(there.indexOf(old)), [old, null, shown(h.container)]);
    }, skip: needsCryptoLibrary);
  });
}
