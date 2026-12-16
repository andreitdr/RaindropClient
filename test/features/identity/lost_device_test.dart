// Which devices "I lost a device" removes, what it says about the ones it
// cannot place, and what it remembers until it is finished.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/core/models/server_profile.dart';
import 'package:raindrop_client/features/identity/controllers/lost_device.dart';
import 'package:raindrop_client/features/identity/models/vault.dart';
import 'package:raindrop_client/features/identity/widgets/lost_device_flow.dart';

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
