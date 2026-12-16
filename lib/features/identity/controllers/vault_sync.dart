import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/crypto/crypto_engine.dart';
import '../../../core/crypto/identity_crypto.dart';
import '../../../core/models/server_profile.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/platform/platform_info.dart';
import '../../../core/storage/identity_store.dart';
import '../../../core/storage/secure_store.dart';
import '../../../core/theme/theme_controller.dart';
import '../../security/controllers/device_setup_controller.dart';
import '../../servers/controllers/servers_controller.dart';
import '../../servers/controllers/session_controller.dart';
import '../models/vault.dart';
import 'cloud_backup.dart';
import 'identity_controller.dart';

/// The person's vault as this device last merged it.
final vaultProvider = NotifierProvider<VaultController, Vault>(
  VaultController.new,
);

/// Keeps the person's vault — their servers and their devices — the same on
/// this device and on every server they are on.
///
/// Each server holds a copy sealed under the root. Whenever a session opens,
/// this device reads that server's copy, merges it with its own, takes on
/// any server it had not heard of, and writes the merged vault back if that
/// server's copy was behind. So a server joined on the phone shows up on the
/// laptop the next time the laptop reaches any server the two share.
class VaultController extends Notifier<Vault> {
  static const _secure = SecureStore();

  @override
  Vault build() {
    final stored = ref.read(appPrefsProvider).identityVaultJson;
    if (stored.isEmpty) return const Vault();
    try {
      return Vault.fromJson(stored).withRecovery(null, 0);
    } on Object {
      return const Vault();
    }
  }

  /// Keeps [vault] without what it says of the recovery words: the identity
  /// alone holds that ([ClientIdentity.recoveryUpdatedAtMs]).
  void _save(Vault vault) {
    state = vault.withRecovery(null, 0);
    ref.read(appPrefsProvider).setIdentityVaultJson(state.toJson());
  }

  /// Everything this device knows first-hand: the servers in its list, with
  /// the pins it holds for them, and itself — with [deviceId], its id on the
  /// server at [serverKey], when a session there has just confirmed it.
  Future<Vault> _local({String? serverKey, String? deviceId}) async {
    var vault = state;
    final now = DateTime.now().millisecondsSinceEpoch;

    for (final server in ref.read(serversControllerProvider)) {
      final known = vault.servers['${server.host}:${server.port}'];
      if (known != null &&
          known.displayName == server.displayName &&
          known.accountId == server.id) {
        continue;
      }
      final fingerprint = await _secure.pinnedFingerprint(server.id);
      final identityKey = await _secure.pinnedIdentityKey(server.id);
      if (fingerprint == null || identityKey == null) continue;
      vault = vault.withServer(
        VaultServer(
          host: server.host,
          port: server.port,
          displayName: server.displayName,
          fingerprint: fingerprint,
          identityKey: identityKey,
          updatedAtMs: now,
          accountId: server.id,
        ),
      );
    }

    final installId = await ref.read(installIdProvider.future);
    final name = deviceName(ref.read(appPrefsProvider));
    final me = vault.devices[installId];
    final confirmed = serverKey != null && deviceId != null;
    if (me == null ||
        me.name != name ||
        // Marked as removed, yet signed in: it was paired again since.
        (confirmed && (me.removed || me.deviceIds[serverKey] != deviceId))) {
      vault = vault.withDevice(
        VaultDevice(
          installId: installId,
          name: name,
          platform: currentPlatform.name,
          updatedAtMs: now,
          deviceIds: {...?me?.deviceIds, if (confirmed) serverKey: deviceId},
          removed: !confirmed && (me?.removed ?? false),
        ),
      );
    }
    return vault;
  }

  /// The vault to hand a device being paired: this device's own view,
  /// brought up to date first.
  Future<Vault> current() async {
    final vault = await _local();
    _save(vault);
    return vault;
  }

  /// Merges this device's vault with the copy [session]'s server holds, and
  /// brings both up to date. Best-effort: a failure is logged and the next
  /// session tries again. [deviceId] is this device's id on that server,
  /// from a caller that has just confirmed it.
  Future<bool> sync(ServerSession session, {String? deviceId}) async {
    try {
      final identity = await const IdentityStore().read();
      final serverKey = await _secure.pinnedIdentityKey(session.profile.id);
      if (identity == null || serverKey == null) return false;
      // A server whose account still belongs to the identity this one
      // replaced: its vault must stay sealed under that one.
      final device = await (await ref.read(
        cryptoEngineProvider(session.profile.id).future,
      )).device();
      if (device == null ||
          !listEquals(
            device.userIdentityKey,
            await IdentityCrypto.identityKey(identity.root, serverKey),
          )) {
        return false;
      }

      final stored = await session.e2eeApi.getVault(session.token);
      Vault? remote;
      if (stored != null) {
        try {
          remote = Vault.tryFromBytes(
            await IdentityCrypto.openVault(
              root: identity.root,
              serverKey: serverKey,
              blob: stored.vault,
            ),
          );
        } on CryptoException {
          // Sealed under a root this device does not hold; it is replaced.
        }
      }

      var merged = (await _local(
        serverKey: '${session.profile.host}:${session.profile.port}',
        deviceId: deviceId,
      )).merge(remote ?? const Vault());
      await _adoptRecovery(merged, identity.root);
      final current = await _identityWith(identity.root);
      if (current == null) return false;
      // Another server's sync may have brought something since.
      merged = state.merge(merged);
      _save(merged);
      await adoptServers(merged, current);

      // The authenticator was replaced or removed on another device: the
      // secret held here is no longer the account's, and using it would only
      // put the old one back.
      final held = current.authenticatorSecret;
      if (held != null &&
          merged.authenticatorUpdatedAtMs > 0 &&
          merged.authenticatorId != authenticatorIdOf(held)) {
        await ref
            .read(identityProvider.notifier)
            .setAuthenticator(null, root: identity.root, replacing: held);
      }

      // A server joined since: the platform backup lists it too.
      unawaited(ref.read(cloudBackupProvider.notifier).refresh());

      // Sealed with the words as they are now, and only while this is still
      // the identity this began with.
      final latest = await _identityWith(identity.root);
      if (latest == null) return false;
      final seed = latest.recoverySeed;
      final time = latest.recoveryUpdatedAtMs;
      merged = merged.withRecovery(time > 0 ? seed : null, time);

      final lookupId = await IdentityCrypto.lookupId(seed, serverKey);
      if (remote != null &&
          remote.sameAs(merged) &&
          stored!.lookupId == lookupId) {
        return true;
      }
      final sealedRoot = await IdentityCrypto.sealRoot(
        seed: seed,
        serverKey: serverKey,
        root: identity.root,
      );
      final sealedVault = await IdentityCrypto.sealVault(
        root: identity.root,
        serverKey: serverKey,
        plaintext: merged.toBytes(),
      );
      if (await _identityWith(identity.root) == null) return false;
      await session.e2eeApi.putVault(
        session.token,
        lookupId: lookupId,
        sealedRoot: sealedRoot,
        vault: sealedVault,
      );
      return true;
    } on ApiException catch (e) {
      debugPrint('vault: could not sync with ${session.profile.host}: $e');
    } on CryptoException catch (e) {
      debugPrint('vault: could not seal for ${session.profile.host}: $e');
    }
    return false;
  }

  /// Records that the person took the device [installId] off their accounts,
  /// or every device but this one when it is null.
  Future<void> markRemoved(String? installId) async {
    final own = await ref.read(installIdProvider.future);
    final now = DateTime.now().millisecondsSinceEpoch;
    var vault = state;
    for (final device in state.activeDevices) {
      if (device.installId == own) continue;
      if (installId != null && device.installId != installId) continue;
      vault = vault.withDevice(
        device.copyWith(removed: true, updatedAtMs: now),
      );
    }
    _save(vault);
  }

  /// Records which authenticator the person now has (null for none), so
  /// their other devices learn of the change.
  void markAuthenticator(Uint8List? secret) => _save(
    state.withAuthenticator(
      authenticatorIdOf(secret),
      _newerThan(state.authenticatorUpdatedAtMs),
    ),
  );

  /// Now, or just after [earlier] when the device that wrote it had a clock
  /// ahead of this one's.
  static int _newerThan(int earlier) {
    final now = DateTime.now().millisecondsSinceEpoch;
    return now > earlier ? now : earlier + 1;
  }

  /// Takes on the recovery seed [vault] brings, when the person made new
  /// words on another device since. [root] is the identity the vault is of.
  Future<void> _adoptRecovery(Vault vault, Uint8List root) async {
    final seed = vault.recoverySeed;
    if (seed == null) return;
    await ref
        .read(identityProvider.notifier)
        .takeRecoverySeed(seed, vault.recoveryUpdatedAtMs, root: root);
  }

  /// This device's identity as it is now, or null when it is no longer the
  /// one with [root].
  Future<ClientIdentity?> _identityWith(Uint8List root) async {
    final current = await ref.read(identityProvider.future);
    return current != null && listEquals(current.root, root) ? current : null;
  }

  /// [vault] with the account id of every server written down, where an older
  /// build left it to follow from [root].
  Future<Vault> withAccountIds(Vault vault, Uint8List? root) async {
    var complete = vault;
    if (root == null) return complete;
    for (final server in vault.servers.values) {
      if (server.accountId != null) continue;
      complete = complete.withServer(
        VaultServer(
          host: server.host,
          port: server.port,
          displayName: server.displayName,
          fingerprint: server.fingerprint,
          identityKey: server.identityKey,
          updatedAtMs: DateTime.now().millisecondsSinceEpoch,
          accountId: await IdentityCrypto.accountId(root, server.identityKey),
        ),
      );
    }
    return complete;
  }

  /// Adds every server in [vault] this device does not list yet — unless it
  /// was removed from this device on purpose. Each arrives with the pins the
  /// person's first device made, and its session then opens by itself.
  Future<void> adoptServers(Vault vault, ClientIdentity identity) async {
    await _adoptRecovery(vault, identity.root);
    _save(state.merge(vault));
    final hidden = ref.read(appPrefsProvider).hiddenServers;
    final listed = {
      for (final s in ref.read(serversControllerProvider))
        '${s.host}:${s.port}',
    };

    for (final server in vault.servers.values) {
      if (listed.contains(server.key) || hidden.contains(server.key)) continue;
      final id =
          server.accountId ??
          await IdentityCrypto.accountId(identity.root, server.identityKey);
      if (await _secure.pinnedFingerprint(id) == null) {
        await _secure.pinFingerprint(id, server.fingerprint);
      }
      if (await _secure.pinnedIdentityKey(id) == null) {
        await _secure.pinIdentityKey(id, server.identityKey);
      }
      ref
          .read(serversControllerProvider.notifier)
          .add(
            ServerProfile(
              id: id,
              host: server.host,
              port: server.port,
              displayName: server.displayName,
            ),
          );
    }
  }
}
