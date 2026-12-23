import 'dart:async';
import 'dart:math';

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
import '../../servers/controllers/server_removal.dart';
import '../../servers/controllers/servers_controller.dart';
import '../../servers/controllers/session_controller.dart';
import '../models/vault.dart';
import 'cloud_backup.dart';
import 'identity_controller.dart';
import 'vault_questions.dart';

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
      if (known != null) {
        // The entry stands, even when it names another account at this
        // address (a reinstalled server): rewriting it for each in turn would
        // have two devices that differ send each other a new vault for ever.
        // The vault keeps whichever the person added last ([addedHere]); the
        // other one simply stays on this device. Only an older build's entry,
        // without an account id, is completed, and only when it is this one's.
        if (known.accountId == null &&
            !known.removed &&
            await isEntryOf(known, server.id)) {
          vault = vault.withServer(
            known.copyWith(
              updatedAtMs: timeAfter(known.updatedAtMs),
              accountId: server.id,
            ),
          );
        }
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
          updatedAtMs: timeAfter(me?.updatedAtMs ?? 0),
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
    // Merged into the state as it is now: a setting or a removal recorded
    // while [_local] waited must not be written over.
    _save(state.merge(vault));
    return state;
  }

  /// This device's vault for another of the person's devices they are talking
  /// to directly: as a server's sealed copy has it, with the recovery seed.
  /// [root] is the one the two met under. Null when this device's identity is
  /// another by now: the seed of that is not for a device that may be what it
  /// was replaced because of.
  Future<Uint8List?> forDevice({required Uint8List root}) async {
    await ref.read(identityProvider.future);
    final local = await _local();
    final identity = _identityWith(root);
    if (identity == null) return null;
    _save(state.merge(local));
    final time = identity.recoveryUpdatedAtMs;
    return state
        .withRecovery(time > 0 ? identity.recoverySeed : null, time)
        .toBytes();
  }

  /// Merges the vault another of the person's devices sent into this one's.
  /// Returns whether this device's now says something that one does not.
  /// [root] is the one the two met under: with another identity here by now,
  /// or once [still] says that they are to stop, nothing more is taken.
  Future<bool> takeFromDevice(
    Uint8List bytes, {
    required Uint8List root,
    bool Function() still = _always,
  }) async {
    ClientIdentity? here() => still() ? _identityWith(root) : null;
    final theirs = Vault.tryFromBytes(bytes);
    await ref.read(identityProvider.future);
    if (theirs == null || here() == null) return false;
    await _adoptRecovery(theirs, root);
    final local = await _local();
    final before = here();
    if (before == null) return false;
    _save(state.merge(local).merge(theirs));
    await adoptServers(theirs, before, still: () => here() != null);
    final identity = here();
    if (identity == null) return false;
    await _dropReplacedAuthenticator(state, identity);
    final ours = await forDevice(root: root);
    return ours != null && !listEquals(ours, bytes);
  }

  /// The authenticator was replaced or removed on another device: the secret
  /// held here is no longer the account's, and using it would only put the old
  /// one back.
  Future<void> _dropReplacedAuthenticator(
    Vault merged,
    ClientIdentity identity,
  ) async {
    final held = identity.authenticatorSecret;
    if (held == null ||
        merged.authenticatorUpdatedAtMs <= 0 ||
        merged.authenticatorId == authenticatorIdOf(held)) {
      return;
    }
    await ref
        .read(identityProvider.notifier)
        .setAuthenticator(null, root: identity.root, replacing: held);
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
      await ref.read(identityProvider.future);
      final current = _identityWith(identity.root);
      if (current == null) return false;
      // Another server's sync may have brought something since.
      merged = state.merge(merged);
      _save(merged);
      await adoptServers(
        merged,
        current,
        still: () => _identityWith(identity.root) != null,
      );

      await _dropReplacedAuthenticator(merged, current);

      // A server joined since: the platform backup lists it too.
      unawaited(ref.read(cloudBackupProvider.notifier).refresh());

      // Sealed with the words as they are now, and only while this is still
      // the identity this began with.
      final latest = _identityWith(identity.root);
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
      if (_identityWith(identity.root) == null) return false;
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
  /// or every device but this one when it is null. [approvedAt] says when each
  /// was approved to sync, as far as this device knows: the removal is later
  /// than that too, whichever clock it was told by.
  Future<void> markRemoved(
    String? installId, {
    Map<String, int> approvedAt = const {},
  }) async {
    final own = await ref.read(installIdProvider.future);
    var vault = state;
    for (final device in state.activeDevices) {
      if (device.installId == own) continue;
      if (installId != null && device.installId != installId) continue;
      vault = vault.withDevice(
        device.copyWith(
          removed: true,
          updatedAtMs: timeAfter(
            max(device.updatedAtMs, approvedAt[device.installId] ?? 0),
          ),
        ),
      );
    }
    _save(vault);
  }

  /// Records that the person added [profile] on this device, with the pins
  /// [fingerprint] and [identityKey] it was added under. It always writes the
  /// entry for that address anew, not removed and for this account, and newer
  /// than what is there: the person's word now beats a removal from before,
  /// including one another device made earlier and sends later, and a
  /// reinstalled server's new account replaces the one it was removed for.
  /// Nothing else says a server was added: what [adoptServers] brings, and
  /// what [_local] finds, is never the person's own act.
  ///
  /// A removal that another device times ahead of this clock (they may differ
  /// by up to a day) still wins if it reaches this one after this.
  void addedHere(
    ServerProfile profile, {
    required String fingerprint,
    required Uint8List identityKey,
  }) {
    final existing = state.servers['${profile.host}:${profile.port}'];
    _save(
      state.withServer(
        VaultServer(
          host: profile.host,
          port: profile.port,
          displayName: profile.displayName,
          fingerprint: fingerprint,
          identityKey: identityKey,
          updatedAtMs: timeAfter(existing?.updatedAtMs ?? 0),
          accountId: profile.id,
        ),
      ),
    );
    ref.read(vaultAnswersProvider.notifier).forgetServer(profile.id);
  }

  /// [addedHere] for every server listed here, with the pins this device holds,
  /// whatever the vault says of it: once the identity is replaced, a removal in
  /// there may be the thief's, and would keep the server from each device that
  /// is paired afterwards.
  Future<void> addListedAgain() async {
    for (final listed in await _listedWithPins()) {
      addedHere(
        listed.server,
        fingerprint: listed.fingerprint,
        identityKey: listed.identityKey,
      );
    }
  }

  /// The servers listed here that this device holds pins for, one per
  /// address. Of two accounts at one address, the one the vault names stays
  /// named.
  Future<
    List<({ServerProfile server, String fingerprint, Uint8List identityKey})>
  >
  _listedWithPins() async {
    final byAddress = <String, ServerProfile>{};
    final named = <String>{};
    for (final server in ref.read(serversControllerProvider)) {
      final key = '${server.host}:${server.port}';
      if (named.contains(key)) continue;
      final entry = state.servers[key];
      if (entry != null && await isEntryOf(entry, server.id)) named.add(key);
      byAddress[key] = server;
    }
    final result =
        <({ServerProfile server, String fingerprint, Uint8List identityKey})>[];
    for (final server in byAddress.values) {
      final fingerprint = await _secure.pinnedFingerprint(server.id);
      final identityKey = await _secure.pinnedIdentityKey(server.id);
      if (fingerprint == null || identityKey == null) continue;
      result.add((
        server: server,
        fingerprint: fingerprint,
        identityKey: identityKey,
      ));
    }
    return result;
  }

  /// Every server the person is on as far as this device can tell: those the
  /// vault does not call removed, and those listed here, which count even
  /// when another device removed them (the person kept them on this one). For
  /// what is written down outside the vault, the platform backup and the
  /// emergency kit, so that restoring from it brings back what this device
  /// still has. A listed server is never marked removed here. The vault itself
  /// is left as it is.
  Future<List<VaultServer>> activeAndListed() async {
    final servers = {for (final s in state.activeServers) s.key: s};
    for (final listed in await _listedWithPins()) {
      final key = '${listed.server.host}:${listed.server.port}';
      servers[key] = VaultServer(
        host: listed.server.host,
        port: listed.server.port,
        displayName: listed.server.displayName,
        fingerprint: listed.fingerprint,
        identityKey: listed.identityKey,
        // Stable, so a backup that did not change is not written again.
        updatedAtMs: state.servers[key]?.updatedAtMs ?? 0,
        accountId: listed.server.id,
      );
    }
    return servers.values.toList();
  }

  /// Records that the person took the server [key] off all their devices.
  /// Only for the account [accountId]: a reinstalled server answers at the
  /// same address as another account, and the entry may name that one.
  /// Returns whether it marked anything. One marked already, and kept on this
  /// device until now, is marked anew: a newer removal has the person's other
  /// devices that kept it ask again. Adding a server again is [addedHere],
  /// never a mark taken back.
  Future<bool> markServerRemoved(
    String key, {
    required String accountId,
  }) async {
    final entry = state.servers[key];
    if (entry == null || !await isEntryOf(entry, accountId)) return false;
    // As it is now: the vault may have been merged while the id was worked out.
    final server = state.servers[key];
    if (server == null) return false;
    _save(
      state.withServer(
        server.copyWith(
          removed: true,
          updatedAtMs: timeAfter(server.updatedAtMs),
        ),
      ),
    );
    return true;
  }

  /// Whether the vault's [entry] is for the account [accountId]. An entry an
  /// older build wrote has no account id: it follows from the root.
  Future<bool> isEntryOf(VaultServer entry, String accountId) async {
    final known = entry.accountId;
    if (known != null) return known == accountId;
    final root = ref.read(identityProvider).valueOrNull?.root;
    if (root == null) return false;
    return await IdentityCrypto.accountId(root, entry.identityKey) == accountId;
  }

  /// Records settings the person just changed, by name; with
  /// [VaultSetting.unknownTime], ones from before they were recorded.
  void recordSettings(Map<String, Object?> values, {int? at}) {
    var vault = state;
    for (final entry in values.entries) {
      vault = vault.withSetting(
        entry.key,
        VaultSetting(
          entry.value,
          at ?? timeAfter(vault.settings[entry.key]?.updatedAtMs ?? 0),
        ),
      );
    }
    _save(vault);
  }

  /// [sync] with every server there is a session with now.
  Future<void> syncOpen() async {
    for (final server in ref.read(serversControllerProvider)) {
      final provider = serverSessionProvider(server.id);
      if (!ref.exists(provider)) continue;
      final session = ref.read(provider).valueOrNull;
      if (session != null) await sync(session);
    }
  }

  /// Records which authenticator the person now has (null for none), so
  /// their other devices learn of the change.
  void markAuthenticator(Uint8List? secret) => _save(
    state.withAuthenticator(
      authenticatorIdOf(secret),
      timeAfter(state.authenticatorUpdatedAtMs),
    ),
  );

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
  /// one with [root]. At once, so that nothing comes between asking and what is
  /// done on the strength of it; the identity has to have been loaded.
  ClientIdentity? _identityWith(Uint8List root) {
    final current = ref.read(identityProvider).valueOrNull;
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
        server.copyWith(
          updatedAtMs: timeAfter(server.updatedAtMs),
          accountId: await IdentityCrypto.accountId(root, server.identityKey),
        ),
      );
    }
    return complete;
  }

  /// Whether this device lists a server, or would once [adoptServers] has
  /// taken on those in [vault].
  bool hasServersWith(Vault vault) {
    if (ref.read(serversControllerProvider).isNotEmpty) return true;
    final hidden = ref.read(appPrefsProvider).hiddenServers;
    return state
        .merge(vault)
        .activeServers
        .any((server) => !hidden.contains(server.key));
  }

  static bool _always() => true;

  /// Adds every server in [vault] this device does not list yet — unless it
  /// was removed from this device on purpose. Each arrives with the pins the
  /// person's first device made, and its session then opens by itself. Stops
  /// where it is once [still] says that [vault] is no longer wanted here.
  Future<void> adoptServers(
    Vault vault,
    ClientIdentity identity, {
    bool Function() still = _always,
  }) async {
    await _adoptRecovery(vault, identity.root);
    if (!still()) return;
    _save(state.merge(vault));
    final hidden = ref.read(appPrefsProvider).hiddenServers;
    final listed = {
      for (final s in ref.read(serversControllerProvider))
        '${s.host}:${s.port}',
    };

    // As merged: another device may have removed one since [vault] was made.
    for (final server in vault.servers.values) {
      if (state.servers[server.key]?.removed ?? false) continue;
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
      // Nothing is awaited from here to the add: the keystore took its time
      // above, and the person may have removed the server meanwhile. Adding
      // it then would undo that, and `add` would even unhide the address.
      if (!still()) return;
      if (isBeingRemoved(id)) continue;
      final now = state.servers[server.key];
      final nowId =
          now?.accountId ??
          (now != null && listEquals(now.identityKey, server.identityKey)
              ? id
              : null);
      if (now == null || now.removed || nowId != id) continue;
      if (ref.read(appPrefsProvider).hiddenServers.contains(server.key)) {
        continue;
      }
      if (ref
          .read(serversControllerProvider)
          .any((s) => s.id == id || '${s.host}:${s.port}' == server.key)) {
        continue;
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
