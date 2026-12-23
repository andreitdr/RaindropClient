import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/server_profile.dart';
import '../../identity/controllers/vault_follower.dart';
import '../../identity/controllers/vault_sync.dart';
import '../../voice/controllers/voice_call_controller.dart';
import 'servers_controller.dart';
import 'session_controller.dart';

/// What taking a server off this device means for the person's others.
enum ServerRemoval {
  /// Nothing: they keep it, and it does not come back here from them.
  here,

  /// It goes from here, and each of the others asks whether it is to go from
  /// there too when it next hears of it.
  everywhere,

  /// This is one of them, and the person said yes.
  followed,
}

/// The servers being taken off right now, by id.
final _underWay = <String>{};

/// Whether [serverId] is being taken off this device right now: the vault may
/// say it is removed before the list does.
bool isBeingRemoved(String serverId) => _underWay.contains(serverId);

/// Takes [server] off this device, with the keys and messages kept for it. A
/// call there is left first. [read] is a `Ref`'s or a `WidgetRef`'s, and is
/// only used at once: a widget that shows the server goes with it. Returns
/// whether it was this call that did it, not one already under way.
///
/// Local, whatever [removal] says: the account stays on the server, and the
/// server is only told to forget this device if it happens to be listening.
///
/// For [ServerRemoval.everywhere] the vault is also written to [server] itself
/// before this device signs out of it, for at most [tellFor]: it may be the
/// only server there is, and the others are only written to a few seconds
/// later. [onNotTold] is called when no open server could be written to at all,
/// so that the person's other devices will only hear of it on the same network.
Future<bool> removeServer(
  T Function<T>(ProviderListenable<T> provider) read,
  ServerProfile server,
  ServerRemoval removal, {
  Duration tellFor = const Duration(seconds: 5),
  void Function()? onNotTold,
}) async {
  if (!_underWay.add(server.id)) return false;
  try {
    final call = read(voiceCallProvider.notifier);
    final inCall = read(voiceCallProvider).serverId == server.id;
    final session = read(serverSessionProvider(server.id).notifier);
    final servers = read(serversControllerProvider.notifier);
    if (removal == ServerRemoval.everywhere) {
      // Taken now: the server's providers go with it.
      final open = read(serverSessionProvider(server.id)).valueOrNull;
      final others = [
        for (final other in read(serversControllerProvider))
          if (other.id != server.id &&
              read(serverSessionProvider(other.id)).valueOrNull != null)
            other.id,
      ];
      var told = false;
      // First, so that closing the app half way does not bring it back here
      // from the person's other devices.
      final vault = read(vaultProvider.notifier);
      final follower = read(vaultFollowerProvider);
      // Not marked when the vault names another account at this address, as
      // after a reinstall: that one is the live server. This one then only
      // goes from here, and its address is not hidden (below) either.
      if (await vault.markServerRemoved(
        '${server.host}:${server.port}',
        accountId: server.id,
      )) {
        follower.pushSoon();
        // Once it is signed out of there is nothing to write to, and with no
        // other server open the push above reaches nobody.
        if (open != null) {
          try {
            told = await vault
                .sync(open)
                .timeout(tellFor, onTimeout: () => false);
          } on Object catch (e) {
            // The removal goes on: this is only to tell the others sooner.
            debugPrint('vault: could not tell ${server.host}: $e');
          }
        }
        if (!told && others.isEmpty) onNotTold?.call();
      }
    }

    if (inCall) await call.leave();
    // Carries on without waiting for an answer.
    await session.logout(forgetDevice: true);
    await servers.remove(server.id, hide: removal == ServerRemoval.here);
    return true;
  } finally {
    _underWay.remove(server.id);
  }
}
