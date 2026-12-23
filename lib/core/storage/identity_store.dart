import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../crypto/secret_id.dart';

/// The person's identity, as this device holds it.
class ClientIdentity {
  const ClientIdentity({
    required this.root,
    required this.recoverySeed,
    this.recoveryUpdatedAtMs = 0,
    this.recoveryRecipient,
    this.authenticatorSecret,
  });

  /// The root secret every server account is derived from. Held by the
  /// person's paired devices and nobody else.
  final Uint8List root;

  /// What this device keeps of the recovery key: enough to seal the root on
  /// a server joined later, not the 24 words themselves.
  final Uint8List recoverySeed;

  /// When the person last made new recovery words, the ones [recoverySeed]
  /// belongs to; 0 when they never have. The newest wins between the person's
  /// devices.
  final int recoveryUpdatedAtMs;

  /// The public half of a key only the 24 words can open. With it this device
  /// gives each server a recovery authority, which is what lets the person
  /// replace this identity after a device is stolen; it cannot use one. Null
  /// when the words were made before this was kept: they have to be typed
  /// once for it.
  final Uint8List? recoveryRecipient;

  /// The authenticator's secret, when the person has set one up. Held here
  /// so this device can add itself to a server without a code being typed.
  /// It is never put in the vault — the vault opens with the recovery words,
  /// and the authenticator is what stands between leaked words and the
  /// account — and reaches a new device over the pairing channel only.
  final Uint8List? authenticatorSecret;

  ClientIdentity copyWith({
    Uint8List? recoverySeed,
    int? recoveryUpdatedAtMs,
    Uint8List? recoveryRecipient,
    Uint8List? authenticatorSecret,
    bool clearRecipient = false,
    bool clearAuthenticator = false,
  }) => ClientIdentity(
    root: root,
    recoverySeed: recoverySeed ?? this.recoverySeed,
    recoveryUpdatedAtMs: recoveryUpdatedAtMs ?? this.recoveryUpdatedAtMs,
    recoveryRecipient: clearRecipient
        ? null
        : recoveryRecipient ?? this.recoveryRecipient,
    authenticatorSecret: clearAuthenticator
        ? null
        : authenticatorSecret ?? this.authenticatorSecret,
  );
}

/// Where the identity is kept: the platform keystore (Keychain, Keystore,
/// Credential Manager, libsecret), under keys that belong to the app and not
/// to any one server — removing a server never touches them.
class IdentityStore {
  const IdentityStore([this._storage = const FlutterSecureStorage()]);

  final FlutterSecureStorage _storage;

  static const _rootKey = 'client.root';
  static const _seedKey = 'client.recovery_seed';
  static const _recoveryTimeKey = 'client.recovery_time';
  static const _recipientKey = 'client.recovery_recipient';
  static const _replacementKey = 'client.identity_replacement';
  static const _authenticatorKey = 'client.authenticator';
  static const _installKey = 'client.install_id';
  static const _pinLockKey = 'client.pin_lock';
  static const _syncKey = 'client.device_sync';

  Future<ClientIdentity?> read() async {
    final root = await _bytes(_rootKey);
    final seed = await _bytes(_seedKey);
    if (root == null || seed == null) return null;
    return ClientIdentity(
      root: root,
      recoverySeed: seed,
      recoveryUpdatedAtMs: _timeFor(
        seed,
        await _storage.read(key: _recoveryTimeKey),
      ),
      recoveryRecipient: await _bytes(_recipientKey),
      authenticatorSecret: await _bytes(_authenticatorKey),
    );
  }

  /// The app can close between any two of these, so they go in an order that
  /// leaves nothing wrong behind. The root last: a new one must never be found
  /// with the old seed, which somebody holding a stolen device knows, and a
  /// replacement whose root is not there yet is made good at the next start.
  /// The recipient is gone while the seed changes: without one the person is
  /// asked for the words, while one of other words would be used.
  Future<void> write(ClientIdentity identity) async {
    final seed = base64.encode(identity.recoverySeed);
    if (await _storage.read(key: _seedKey) != seed) {
      await _storage.delete(key: _recipientKey);
    }
    // Before the seed, and naming it: a close in between leaves a time that
    // is not taken for the old seed's.
    if (identity.recoveryUpdatedAtMs > 0) {
      await _storage.write(
        key: _recoveryTimeKey,
        value:
            '${recoveryIdOf(identity.recoverySeed)}:'
            '${identity.recoveryUpdatedAtMs}',
      );
    } else {
      await _storage.delete(key: _recoveryTimeKey);
    }
    await _storage.write(key: _seedKey, value: seed);
    await _writeOrDelete(_recipientKey, identity.recoveryRecipient);
    await _writeOrDelete(_authenticatorKey, identity.authenticatorSecret);
    await _storage.write(key: _rootKey, value: base64.encode(identity.root));
  }

  /// Forgets the identity on this device. The accounts stay on their
  /// servers; without a paired device or the recovery words they are out of
  /// reach for good.
  Future<void> clear() async {
    await _storage.delete(key: _rootKey);
    await _storage.delete(key: _seedKey);
    await _storage.delete(key: _recoveryTimeKey);
    await _storage.delete(key: _recipientKey);
    await _storage.delete(key: _replacementKey);
    await _storage.delete(key: _authenticatorKey);
    await _storage.delete(key: _pinLockKey);
    await _storage.delete(key: _syncKey);
  }

  /// A random id for this install, so the device list in the vault can tell
  /// this device from the person's others. Not a secret, and not sent to any
  /// server.
  Future<String?> installId() => _storage.read(key: _installKey);

  Future<void> saveInstallId(String id) =>
      _storage.write(key: _installKey, value: id);

  /// The app-PIN lock: a small value sealed under the PIN (Argon2id, in the
  /// Rust core), present only on a device that has no biometric or system
  /// credential to unlock with. Opening it is what proves the PIN.
  Future<Uint8List?> pinLock() => _bytes(_pinLockKey);

  Future<void> savePinLock(Uint8List? blob) =>
      _writeOrDelete(_pinLockKey, blob);

  /// An identity replacement in progress (`IdentityReplacement`, as JSON).
  /// Here rather than in the preferences because it holds the old recovery
  /// words until every server has been seen to.
  Future<String?> replacement() => _storage.read(key: _replacementKey);

  Future<void> saveReplacement(String? json) => json == null
      ? _storage.delete(key: _replacementKey)
      : _storage.write(key: _replacementKey, value: json);

  /// This device's sync key and the devices the person approved to sync with
  /// it (`SyncPeers`, as JSON).
  Future<String?> syncPeers() => _storage.read(key: _syncKey);

  Future<void> saveSyncPeers(String json) =>
      _storage.write(key: _syncKey, value: json);

  /// The time in [stored] if it was written for [seed], else 0. An older
  /// build changes the seed and leaves the time as it was.
  static int _timeFor(Uint8List seed, String? stored) {
    final parts = stored?.split(':');
    if (parts == null || parts.length != 2 || parts[0] != recoveryIdOf(seed)) {
      return 0;
    }
    final time = int.tryParse(parts[1]) ?? 0;
    return time > 0 ? time : 0;
  }

  Future<void> _writeOrDelete(String key, Uint8List? value) => value == null
      ? _storage.delete(key: key)
      : _storage.write(key: key, value: base64.encode(value));

  Future<Uint8List?> _bytes(String key) async {
    final value = await _storage.read(key: key);
    return value == null ? null : base64.decode(value);
  }
}
