// Which devices "I lost a device" removes, what it says about the ones it
// cannot place, and what it remembers until it is finished.
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/core/models/server_profile.dart';
import 'package:raindrop_client/core/storage/app_prefs.dart';
import 'package:raindrop_client/core/theme/theme_controller.dart';
import 'package:raindrop_client/features/identity/controllers/device_sync.dart';
import 'package:raindrop_client/features/identity/controllers/identity_controller.dart';
import 'package:raindrop_client/features/identity/controllers/lost_device.dart';
import 'package:raindrop_client/features/identity/controllers/vault_sync.dart';
import 'package:raindrop_client/features/identity/models/sync_peers.dart';
import 'package:raindrop_client/features/identity/models/vault.dart';
import 'package:raindrop_client/features/identity/widgets/lost_device_flow.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _home = 'home.example:5001';

VaultDevice _device(
  String id, {
  Map<String, String> ids = const {},
  bool removed = false,
  int at = 1,
}) => VaultDevice(
  installId: id,
  name: id,
  platform: 'ios',
  updatedAtMs: at,
  deviceIds: ids,
  removed: removed,
);

class _Vault extends VaultController {
  _Vault(this.vault);

  final Vault vault;

  @override
  Vault build() => vault;
}

/// Syncs with the devices of [approved].
class _Sync extends DeviceSyncController {
  _Sync(this.approved);

  final Map<String, SyncPeer> approved;

  @override
  DeviceSyncState build() => DeviceSyncState(approved: approved);

  @override
  Future<void> forget(String? installId) async =>
      state = state.copyWith(approved: const {});
}

void main() {
  final vault = const Vault()
      .withDevice(_device('mac', ids: {_home: 'mac-id'}))
      .withDevice(_device('phone', ids: {_home: 'phone-id'}))
      .withDevice(_device('tablet', ids: {_home: 'tablet-id'}));

  group('which devices are removed', () {
    ({Set<String> remove, int unidentified}) plan(
      String? lost,
      List<String> listed, {
      Vault? from,
    }) => devicesToRemove(
      vault: from ?? vault,
      lostInstallId: lost,
      serverKey: _home,
      ownDeviceId: 'mac-id',
      listed: listed,
    );

    test('only the lost one, when the vault knows them all', () {
      final result = plan('phone', ['mac-id', 'phone-id', 'tablet-id']);
      expect(result.remove, {'phone-id'});
      expect(result.unidentified, 0);
    });

    test('one nobody accounts for is counted, not passed over', () {
      final result = plan('phone', ['mac-id', 'phone-id', 'stranger']);
      expect(result.remove, {'phone-id'});
      expect(result.unidentified, 1);
    });

    test('a lost device with no id on this server is not guessed at', () {
      final old = vault.withDevice(_device('phone'));
      final result = plan('phone', ['mac-id', 'phone-id'], from: old);
      expect(result.remove, isEmpty);
      expect(result.unidentified, 1);
    });

    test('every other device, but never this one', () {
      final result = plan(null, ['mac-id', 'phone-id', 'stranger']);
      expect(result.remove, {'phone-id', 'stranger'});
      expect(result.unidentified, 0);
    });
  });

  group('the vault', () {
    test('keeps device ids and removals, and reads entries without them', () {
      final read = Vault.tryFromBytes(
        vault.withDevice(_device('phone', removed: true, at: 2)).toBytes(),
      )!;
      expect(read.devices['mac']!.deviceIds, {_home: 'mac-id'});
      expect(read.activeDevices.map((d) => d.installId), ['mac', 'tablet']);

      final json = _device('old').toJson();
      expect(json.keys, {'id', 'name', 'platform', 'updatedAt'});
      expect(VaultDevice.fromJson(json).removed, isFalse);
    });

    test('a removal outlives merging with a copy that has not heard', () {
      final removed = vault.withDevice(_device('phone', removed: true, at: 2));
      expect(removed.merge(vault).devices['phone']!.removed, isTrue);
      expect(vault.merge(removed).devices['phone']!.removed, isTrue);
    });
  });

  test('a removal is newer than the entry and the approval it ends', () async {
    const hour = 60 * 60 * 1000;
    final now = DateTime.now().millisecondsSinceEpoch;
    // The tablet's entry says that it is there, timed ahead by whoever has it;
    // the phone was approved by a device whose clock is ahead.
    final ahead = vault.withDevice(_device('tablet', at: now + 23 * hour));
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer(
      overrides: [
        appPrefsProvider.overrideWithValue(
          AppPrefs(await SharedPreferences.getInstance()),
        ),
        installIdProvider.overrideWith((ref) => 'mac'),
        vaultProvider.overrideWith(() => _Vault(ahead)),
        deviceSyncProvider.overrideWith(
          () => _Sync({
            'phone': SyncPeer(
              installId: 'phone',
              publicKey: Uint8List(32),
              deviceName: '',
              approvedAtMs: now + 2 * hour,
            ),
          }),
        ),
      ],
    );
    addTearDown(container.dispose);
    await container.read(lostDeviceProvider.notifier).remove(null);
    final devices = container.read(vaultProvider).devices;
    expect(devices['mac']!.removed, isFalse);
    expect(devices['phone']!.updatedAtMs, now + 2 * hour + 1);
    expect(devices['tablet']!.updatedAtMs, now + 23 * hour + 1);
    // The entry from before does not bring either back.
    final merged = container.read(vaultProvider).merge(ahead);
    expect(merged.activeDevices.map((d) => d.installId), ['mac']);
  });

  test('is over once the person has that one device back', () async {
    for (final (lost, found, left) in [
      ('phone', 'phone', false),
      ('phone', 'tablet', true),
      // Every other device was to go: the rest still has to.
      (null, 'phone', true),
    ]) {
      SharedPreferences.setMockInitialValues({});
      final prefs = AppPrefs(await SharedPreferences.getInstance());
      await prefs.setLostDevicePendingJson(
        LostDevicePending(
          installId: lost,
          previousAuthenticatorId: '',
          servers: const {'home'},
        ).toJson(),
      );
      final container = ProviderContainer(
        overrides: [appPrefsProvider.overrideWithValue(prefs)],
      );
      addTearDown(container.dispose);
      container.read(lostDeviceProvider.notifier).found(found);
      expect(container.read(lostDeviceProvider) != null, left);
      expect(prefs.lostDevicePendingJson != null, left);
    }
  });

  test('what is left to do survives a restart', () {
    const pending = LostDevicePending(
      installId: null,
      previousAuthenticatorId: 'abcd',
      servers: {'b', 'a'},
      authenticatorReplaced: true,
    );
    final read = LostDevicePending.fromJson(pending.toJson());
    expect(read.installId, isNull);
    expect(read.previousAuthenticatorId, 'abcd');
    expect(read.servers, {'a', 'b'});
    expect(read.authenticatorReplaced, isTrue);
  });

  testWidgets('what was added through a device is said before it is chosen', (
    tester,
  ) async {
    Uint8List key(int n) => Uint8List(32)..fillRange(0, 32, n);
    SyncPeer peer(String id, int n, [List<int> via = const []]) => SyncPeer(
      installId: id,
      publicKey: key(n),
      deviceName: 'the $id',
      approvedAtMs: 1,
      introducedBy: [for (final n in via) key(n)],
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          installIdProvider.overrideWith((ref) => 'mac'),
          vaultProvider.overrideWith(() => _Vault(vault)),
          deviceSyncProvider.overrideWith(
            () => _Sync({
              'phone': peer('phone', 1),
              'tablet': peer('tablet', 2, [1]),
              // Not in the vault: named as it calls itself.
              'planted': peer('planted', 3, [2]),
            }),
          ),
        ],
        child: MaterialApp(
          home: Consumer(
            builder: (context, ref, _) => TextButton(
              onPressed: () => startLostDevice(context, ref),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    Finder on(String device, String text) => find.descendant(
      of: find.widgetWithText(ListTile, device),
      matching: find.text(text),
    );
    expect(
      on(
        'phone',
        '"tablet" and "the planted" were added through it and have to be '
            'paired again.',
      ),
      findsOneWidget,
    );
    expect(
      on(
        'tablet',
        '"the planted" was added through it and has to be paired again.',
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('the result names what failed and what is uncertain', (
    tester,
  ) async {
    ServerProfile server(String name) =>
        ServerProfile(id: name, host: name, port: 1, displayName: name);
    await tester.pumpWidget(
      MaterialApp(
        home: LostDeviceResultDialog(
          lockedOut: false,
          results: [
            LostDeviceResult(server: server('Home'), removed: 1),
            LostDeviceResult(server: server('Work'), unidentified: 2),
            LostDeviceResult(server: server('Club'), failure: 'Offline.'),
          ],
        ),
      ),
    );
    expect(find.text('Signed out.'), findsOneWidget);
    expect(find.textContaining('2 other device(s)'), findsOneWidget);
    expect(find.textContaining('Not done yet: Offline.'), findsOneWidget);
    expect(find.text('Set up a new authenticator'), findsOneWidget);
    expect(find.textContaining('every device but this one'), findsOneWidget);
  });
}
