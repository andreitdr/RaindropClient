import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/crypto/totp.dart';
import '../../../core/models/server_profile.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/network/e2ee_api.dart';
import '../../../core/storage/identity_store.dart';
import '../../../core/theme/theme_controller.dart';
import '../../security/controllers/device_setup_controller.dart';
import '../../servers/controllers/servers_controller.dart';
import '../../servers/controllers/session_controller.dart';
import '../models/vault.dart';
import 'device_sync.dart';
import 'identity_controller.dart';
import 'vault_sync.dart';

/// What is left of cutting off a lost device. Kept until it is done, so a
/// server that could not be reached is seen to when it next opens, and a
/// person who stopped half way is reminded.
class LostDevicePending {
  const LostDevicePending({
    required this.installId,
    required this.previousAuthenticatorId,
    required this.servers,
    this.authenticatorReplaced = false,
  });

  /// The lost device in the vault, or null for every device but this one.
  final String? installId;

  /// The authenticator the lost device knows ([authenticatorIdOf]). Only a
  /// different one keeps it out.
  final String previousAuthenticatorId;

  /// The servers, by account id, where it is not yet removed *and* locked
  /// out by a new authenticator.
  final Set<String> servers;

  /// Whether the person has set up the new authenticator.
  final bool authenticatorReplaced;

  LostDevicePending copyWith({
    Set<String>? servers,
    bool? authenticatorReplaced,
  }) => LostDevicePending(
    installId: installId,
    previousAuthenticatorId: previousAuthenticatorId,
    servers: servers ?? this.servers,
    authenticatorReplaced: authenticatorReplaced ?? this.authenticatorReplaced,
  );

  Map<String, dynamic> toJson() => {
    'installId': installId,
    'previousAuthenticatorId': previousAuthenticatorId,
    'servers': servers.toList()..sort(),
    'authenticatorReplaced': authenticatorReplaced,
  };

  factory LostDevicePending.fromJson(Map<String, dynamic> j) =>
      LostDevicePending(
        installId: j['installId'] as String?,
        previousAuthenticatorId: j['previousAuthenticatorId'] as String,
        servers: (j['servers'] as List).cast<String>().toSet(),
        authenticatorReplaced: j['authenticatorReplaced'] as bool,
      );
}

/// What happened on one server.
class LostDeviceResult {
  const LostDeviceResult({
    required this.server,
    this.removed = 0,
    this.unidentified = 0,
    this.failure,
  });

  final ServerProfile server;
  final int removed;

  /// Devices left on the account that no device in the vault says are its
  /// own. The lost one may be among them, when it last synced before device
  /// ids were kept.
  final int unidentified;

  /// Why nothing could be done here for now; null when it was.
  final String? failure;
}

/// Which of the account's devices on one server to remove, and how many of
/// the rest nobody in the vault accounts for.
///
/// The vault is a guide, not proof: the lost device could write to it too.
/// That is why what it cannot account for is counted and shown rather than
/// passed over, and why removing every other device is always on offer.
({Set<String> remove, int unidentified}) devicesToRemove({
  required Vault vault,
  required String? lostInstallId,
  required String serverKey,
  required String ownDeviceId,
  required Iterable<String> listed,
}) {
  final others = listed.where((id) => id != ownDeviceId).toSet();
  if (lostInstallId == null) return (remove: others, unidentified: 0);

  final lost = vault.devices[lostInstallId]?.deviceIds[serverKey];
  final kept = {
    for (final device in vault.activeDevices)
      if (device.installId != lostInstallId) ?device.deviceIds[serverKey],
  };
  final remove = {if (lost != null && others.contains(lost)) lost};
  return (
    remove: remove,
    unidentified: others.difference(remove).difference(kept).length,
  );
}

/// Signs a lost device out of every server and keeps it out, from any device
/// the person still has.
///
/// Removing it ends its sessions, but it still holds the identity and the
/// authenticator's secret, and with both it could add itself straight back.
/// So the authenticator is replaced as well, and each server's devices are
/// looked at once more afterwards for one that slipped in between. What it
/// still has is the identity itself; taking that away is replacing the
/// identity.
final lostDeviceProvider =
    NotifierProvider<LostDeviceController, LostDevicePending?>(
      LostDeviceController.new,
    );

class LostDeviceController extends Notifier<LostDevicePending?> {
  static const _reach = Duration(seconds: 8);

  @override
  LostDevicePending? build() {
    final stored = ref.read(appPrefsProvider).lostDevicePendingJson;
    if (stored == null) return null;
    try {
      return LostDevicePending.fromJson(stored);
    } on Object {
      return null;
    }
  }

  void _save(LostDevicePending? pending) {
    state = pending;
    ref.read(appPrefsProvider).setLostDevicePendingJson(pending?.toJson());
  }

  /// Removes the device [installId] — every device but this one when null —
  /// from every server that answers. [lockOut] has to follow: until then the
  /// device can add itself back.
  Future<List<LostDeviceResult>> remove(String? installId) async {
    final servers = ref.read(serversControllerProvider);
    _save(
      LostDevicePending(
        installId: installId,
        previousAuthenticatorId: ref.read(vaultProvider).authenticatorId,
        servers: {for (final server in servers) server.id},
      ),
    );
    final approved = ref.read(deviceSyncProvider).approved;
    // First, before any server is asked: until then the device goes on
    // receiving over the local network. The connections are cut at once; the
    // saving of the list waits its turn, so it is awaited last. Its failure is
    // logged rather than raised, so it cannot hide what the servers say.
    final cut = ref
        .read(deviceSyncProvider.notifier)
        .forget(installId)
        .catchError(
          (Object e) => debugPrint('lost device: could not forget it: $e'),
        );
    final results = await Future.wait([
      for (final server in servers) _removeOn(server, installId),
    ]);
    // Only now: which device is which is read from the entry above.
    await ref
        .read(vaultProvider.notifier)
        .markRemoved(
          installId,
          approvedAt: {
            for (final peer in approved.values)
              peer.installId: peer.approvedAtMs,
          },
        );
    await cut;
    return results;
  }

  /// Enrols the new authenticator wherever the lost device is still to be
  /// locked out, then removes anything it added meanwhile. Servers that do
  /// not answer stay pending, for [resume].
  Future<List<LostDeviceResult>> lockOut(
    Uint8List secret,
    List<String> backupCodes,
  ) async {
    final pending = state;
    if (pending == null) return const [];
    // Kept first: once a server takes the new secret, this device has to
    // have it too.
    await ref.read(identityProvider.notifier).setAuthenticator(secret);
    ref.read(vaultProvider.notifier).markAuthenticator(secret);
    _save(pending.copyWith(authenticatorReplaced: true));
    return _finish(secret, backupCodes);
  }

  /// Whether this device still holds the new authenticator. It can have
  /// dropped it: the lost device, not yet cut off somewhere, may have set one
  /// of its own there, which the vault then reports as the newer.
  Future<bool> holdsReplacement() async => await _replacedSecret() != null;

  /// Tries the servers still pending again, now that the authenticator has
  /// been replaced.
  Future<List<LostDeviceResult>> retry() async {
    final secret = await _replacedSecret();
    return secret == null ? const [] : _finish(secret, const []);
  }

  /// Finishes on a server whose session has just opened. Best-effort: what
  /// fails stays pending.
  Future<void> resume(ServerSession session) async {
    final pending = state;
    if (pending == null || !pending.servers.contains(session.profile.id)) {
      return;
    }
    final secret = await _replacedSecret();
    if (secret == null) return;
    await _lockOutOn(session.profile, secret, const []);
  }

  /// The person has the device [installId] and let it in again, so it is not
  /// lost. Finishing would sign it out once more. Nothing changes when every
  /// other device was to go: one of them being here says nothing of the rest.
  void found(String installId) {
    if (state?.installId == installId) _save(null);
  }

  /// [serverId] has the person's new identity, which nothing the lost device
  /// holds gets into: there is nothing left to do there.
  void shutOut(String serverId) {
    final pending = state;
    if (pending == null || !pending.servers.contains(serverId)) return;
    final left = {...pending.servers}..remove(serverId);
    _save(left.isEmpty ? null : pending.copyWith(servers: left));
  }

  /// The new authenticator's secret, or null while the person has not set
  /// one up (or another device has replaced it since).
  Future<Uint8List?> _replacedSecret() async {
    final pending = state;
    if (pending == null || !pending.authenticatorReplaced) return null;
    final secret = (await const IdentityStore().read())?.authenticatorSecret;
    if (secret == null ||
        authenticatorIdOf(secret) == pending.previousAuthenticatorId) {
      return null;
    }
    return secret;
  }

  Future<List<LostDeviceResult>> _finish(
    Uint8List secret,
    List<String> backupCodes,
  ) => Future.wait([
    for (final server in ref.read(serversControllerProvider))
      if (state?.servers.contains(server.id) ?? false)
        _lockOutOn(server, secret, backupCodes),
  ]);

  Future<LostDeviceResult> _removeOn(ServerProfile server, String? installId) =>
      _on(server, (session, ownDeviceId) async {
        final plan = devicesToRemove(
          vault: ref.read(vaultProvider),
          lostInstallId: installId,
          serverKey: '${server.host}:${server.port}',
          ownDeviceId: ownDeviceId,
          listed: await _listed(session),
        );
        await _revoke(session, plan.remove);
        return LostDeviceResult(
          server: server,
          removed: plan.remove.length,
          unidentified: plan.unidentified,
        );
      });

  Future<LostDeviceResult> _lockOutOn(
    ServerProfile server,
    Uint8List secret,
    List<String> backupCodes,
  ) async {
    final installId = state?.installId;
    final result = await _on(server, (session, ownDeviceId) async {
      // Removed first, so that it has no session left to put its own
      // authenticator back with.
      final before = await _listed(session);
      final plan = devicesToRemove(
        vault: ref.read(vaultProvider),
        lostInstallId: installId,
        serverKey: '${server.host}:${server.port}',
        ownDeviceId: ownDeviceId,
        listed: before,
      );
      await _revoke(session, plan.remove);
      await session.e2eeApi.enrollAuthenticator(
        session.token,
        secret: secret,
        code: Totp.code(secret),
        backupCodes: backupCodes,
      );
      // Whatever joined in between came in with the old authenticator.
      final slippedIn = (await _listed(session)).difference(before)
        ..remove(ownDeviceId);
      await _revoke(session, slippedIn);
      // The person's other devices learn from the vault that the secret
      // they hold is no longer the one.
      await ref.read(vaultProvider.notifier).sync(session);
      return LostDeviceResult(
        server: server,
        removed: plan.remove.length + slippedIn.length,
        unidentified: plan.unidentified,
      );
    });
    final pending = state;
    if (result.failure == null && pending != null) {
      final left = {...pending.servers}..remove(server.id);
      _save(left.isEmpty ? null : pending.copyWith(servers: left));
    }
    return result;
  }

  /// Runs [action] on [server] with this device's id there, turning a server
  /// that does not answer or refuses into a [LostDeviceResult.failure].
  Future<LostDeviceResult> _on(
    ServerProfile server,
    Future<LostDeviceResult> Function(ServerSession session, String deviceId)
    action,
  ) async {
    try {
      final session = await ref
          .read(serverSessionProvider(server.id).future)
          .timeout(_reach);
      final device = await (await ref.read(
        cryptoEngineProvider(server.id).future,
      )).device();
      if (session == null || device == null) {
        return LostDeviceResult(
          server: server,
          failure: 'This device is not signed in there.',
        );
      }
      final result = await action(session, device.deviceId);
      ref.invalidate(ownDevicesProvider(server.id));
      return result;
    } on ApiException catch (e) {
      return LostDeviceResult(server: server, failure: e.message);
    } on Object catch (e) {
      debugPrint('lost device: ${server.host}: $e');
      return LostDeviceResult(server: server, failure: 'It did not answer.');
    }
  }

  static Future<Set<String>> _listed(ServerSession session) async {
    final users = await session.e2eeApi.listDevices(session.token, [
      session.currentUser.userId,
    ]);
    return {
      for (final UserDevices user in users)
        for (final device in user.devices) device.deviceId,
    };
  }

  static Future<void> _revoke(ServerSession session, Set<String> ids) async {
    for (final id in ids) {
      try {
        await session.e2eeApi.revokeDevice(session.token, id);
      } on ApiException catch (e) {
        // Gone already, which is what was wanted.
        if (e.code != 'device_not_found') rethrow;
      }
    }
  }
}
