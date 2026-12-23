// The list of the person's devices catching up with a device that joined, or
// came back, while it is on screen.
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/core/models/server_profile.dart';
import 'package:raindrop_client/core/network/e2ee_api.dart';
import 'package:raindrop_client/features/identity/controllers/device_list_watch.dart';
import 'package:raindrop_client/features/identity/controllers/vault_sync.dart';
import 'package:raindrop_client/features/identity/models/vault.dart';
import 'package:raindrop_client/features/security/controllers/device_setup_controller.dart';
import 'package:raindrop_client/features/servers/controllers/servers_controller.dart';
import 'package:raindrop_client/features/servers/controllers/session_controller.dart';

import '../../support/sync_harness.dart' show OpenSession, VaultApi;

const _home = ServerProfile(
  id: 'home',
  host: 'one.example',
  port: 5001,
  displayName: 'Home',
);

VaultDevice _device(String id, String there, {bool removed = false}) =>
    VaultDevice(
      installId: id,
      name: id,
      platform: 'ios',
      updatedAtMs: removed ? 1 : 2,
      deviceIds: {'one.example:5001': there},
      removed: removed,
    );

class _Servers extends ServersController {
  @override
  List<ServerProfile> build() => const [_home];
}

class _Session extends ServerSessionController {
  @override
  Future<ServerSession?> build(String arg) async =>
      OpenSession(_home, VaultApi());
}

/// Brings [arrives] with the sync number [after].
class _Vault extends VaultController {
  _Vault(this.vault, {this.arrives, this.after = 1});

  final Vault vault;
  final VaultDevice? arrives;
  final int after;
  int syncs = 0;

  @override
  Vault build() => vault;

  @override
  Future<bool> sync(ServerSession session, {String? deviceId}) async {
    await null;
    syncs++;
    if (arrives != null && syncs == after) state = state.withDevice(arrives!);
    return true;
  }
}

void main() {
  final known = const Vault().withDevice(_device('me', 'd1'));

  Future<void> watch(
    WidgetTester tester,
    _Vault vault,
    List<String> listed,
  ) async {
    final container = ProviderContainer(
      overrides: [
        serversControllerProvider.overrideWith(_Servers.new),
        serverSessionProvider.overrideWith(_Session.new),
        vaultProvider.overrideWith(() => vault),
        ownDevicesProvider.overrideWith(
          (ref, id) async => [
            for (final id in listed)
              DeviceSummary(
                deviceId: id,
                certificate: Uint8List(0),
                createdAtUtc: DateTime.utc(2026),
              ),
          ],
        ),
      ],
    );
    addTearDown(container.dispose);
    await container.read(serverSessionProvider('home').future);
    container.listen(deviceListWatchProvider('home'), (_, _) {});
    // Providers rebuild on a timer of no length, which needs time to pass.
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 1));
    }
  }

  testWidgets('is read until the new device is in it, and then not again', (
    tester,
  ) async {
    final vault = _Vault(
      known.withDevice(_device('phone', 'd2', removed: true)),
      arrives: _device('phone', 'd3'),
      after: 3,
    );
    await watch(tester, vault, ['d1', 'd3']);
    expect(vault.syncs, 1, reason: 'at once');
    await tester.pump(const Duration(seconds: 3));
    expect(vault.syncs, 2);
    await tester.pump(const Duration(seconds: 3));
    expect(vault.syncs, 3);
    await tester.pump(const Duration(minutes: 5));
    expect(vault.syncs, 3);
  });

  testWidgets('is left alone when every device is known', (tester) async {
    final vault = _Vault(known);
    await watch(tester, vault, ['d1']);
    await tester.pump(const Duration(minutes: 5));
    expect(vault.syncs, 0);
  });

  testWidgets('is given up for a device that never says who it is', (
    tester,
  ) async {
    final vault = _Vault(known);
    await watch(tester, vault, ['d1', 'stranger']);
    await tester.pump(const Duration(minutes: 5));
    expect(vault.syncs, 10);
  });

  test('a removed device does not account for the id it had', () {
    final vault = known.withDevice(_device('phone', 'd2', removed: true));
    Set<String> unknown(String server) =>
        unknownDevices(vault, serverKey: server, listed: ['d1', 'd2']);
    expect(unknown('one.example:5001'), {'d2'});
    expect(unknown('two.example:5001'), {'d1', 'd2'});
  });
}
