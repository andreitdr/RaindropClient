import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../security/controllers/device_setup_controller.dart';
import '../../servers/controllers/servers_controller.dart';
import '../../servers/controllers/session_controller.dart';
import '../models/vault.dart';
import 'vault_sync.dart';

/// Which of [listed], the ids a server has for this account's devices, no
/// device in [vault] says are its own there. [serverKey] is the server's
/// `host:port`.
Set<String> unknownDevices(
  Vault vault, {
  required String serverKey,
  required Iterable<String> listed,
}) => listed.toSet().difference({
  for (final device in vault.activeDevices) ?device.deviceIds[serverKey],
});

/// Reads the vault of [serverId] again while that server lists a device of this
/// account that the vault does not know: one that joined, or came back, since
/// the vault was last read, which is otherwise only when a session opens.
/// Watched while the device list is on screen.
///
/// The server tells of a device before that device has written itself into the
/// vault, so once is not enough. It stops when the device is known, and after
/// [_tries] for one that never says who it is (an older build's, or a thief's).
final deviceListWatchProvider = Provider.autoDispose.family<void, String>((
  ref,
  serverId,
) {
  final server = ref.watch(
    serversControllerProvider.select(
      (servers) => servers.where((s) => s.id == serverId).firstOrNull,
    ),
  );
  final listed = ref.watch(ownDevicesProvider(serverId)).valueOrNull;
  if (server == null || listed == null) return;
  // As text, so that a vault that changed in something else does not begin
  // this again.
  final unknown = ref.watch(
    vaultProvider.select(
      (vault) => (unknownDevices(
        vault,
        serverKey: '${server.host}:${server.port}',
        listed: [for (final device in listed) device.deviceId],
      ).toList()..sort()).join(' '),
    ),
  );
  if (unknown.isEmpty) return;

  var tries = 0;
  Future<void> read() async {
    tries++;
    final session = ref.read(serverSessionProvider(serverId)).valueOrNull;
    if (session != null) await ref.read(vaultProvider.notifier).sync(session);
  }

  unawaited(read());
  final again = Timer.periodic(_every, (timer) {
    if (tries >= _tries) return timer.cancel();
    unawaited(read());
  });
  ref.onDispose(again.cancel);
});

const _every = Duration(seconds: 3);
const _tries = 10;
