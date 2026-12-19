import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/crypto/identity_crypto.dart';
import '../../../core/platform/platform_info.dart';
import '../../../core/storage/app_prefs.dart';
import '../../../core/storage/identity_store.dart';
import '../../../core/theme/theme_controller.dart';
import '../models/identity_replacement.dart';
import '../models/recovery_check.dart';
import 'identity_replacement.dart';

/// The person's identity on this device, or null before one was created,
/// paired or recovered — which is the first thing the app asks for.
///
/// One identity, however many servers: every account is derived from its
/// root, so signing in anywhere, adding a server, and coming back to a server
/// that was removed all need nothing more than this.
final identityProvider =
    AsyncNotifierProvider<IdentityController, ClientIdentity?>(
      IdentityController.new,
    );

class IdentityController extends AsyncNotifier<ClientIdentity?> {
  static const _store = IdentityStore();

  /// The last change of the identity asked for. Each reads the identity and
  /// writes all of it back, so they run one at a time ([_serial]).
  Future<void> _tail = Future.value();

  @override
  Future<ClientIdentity?> build() async {
    final stored = await _store.read();
    // A replacement is written down before the identity it brings, so a
    // close in between is made good here.
    final replacement = await _store.replacement();
    if (replacement == null) return stored;
    try {
      final next = IdentityReplacement.decode(replacement).next;
      if (stored != null && listEquals(stored.root, next.root)) return stored;
      await _store.write(next);
      return next;
    } on Object catch (e) {
      debugPrint('identity: could not read the replacement: $e');
      return stored;
    }
  }

  /// A brand-new person: makes the root and a recovery key. Returns the 24
  /// words, which exist nowhere once this returns but in what the caller
  /// shows.
  Future<String> create() async {
    final root = await IdentityCrypto.newRoot();
    final recovery = await IdentityCrypto.newRecoveryKey();
    await _serial(
      () => _install(
        ClientIdentity(
          root: root,
          recoverySeed: recovery.seed,
          recoveryRecipient: recovery.recipient,
        ),
      ),
    );
    return recovery.words;
  }

  /// Takes on an identity that came from another device (pairing) or from
  /// the recovery words. It ends a replacement this device had begun.
  Future<void> adopt(ClientIdentity identity) async {
    await _serial(() async {
      await _store.saveReplacement(null);
      await _install(identity);
    });
    ref.invalidate(identityReplacementProvider);
  }

  /// Takes on the identity that replaces this one
  /// (`IdentityReplacementController.begin`, which wrote it down first).
  Future<void> replace(ClientIdentity next) => _serial(() => _install(next));

  /// Keeps what later makes recovery authorities, from the current [words].
  /// Nothing happens when they have stopped being the current ones since they
  /// were checked.
  Future<void> keepRecipient(String words) => _serial(() async {
    final current = await _require();
    if (!await recoveryWordsMatch(current, words)) return;
    await _install(
      current.copyWith(
        recoveryRecipient: await IdentityCrypto.recipientFromWords(
          normalizeRecoveryWords(words),
        ),
      ),
    );
  });

  /// Replaces the recovery key with [recovery], whose words the person has
  /// confirmed. The old words stop recovering the account once every
  /// server's copy of the sealed root has been replaced, which the vault
  /// sync does as each server is next reached, on this device and the
  /// person's others. Each server's recovery authority is
  /// `rotateRecoveryAuthority`'s business.
  Future<void> changeRecoveryKey(NewRecoveryKey recovery) => _serial(() async {
    final current = await _require();
    final now = DateTime.now().millisecondsSinceEpoch;
    await _install(
      current.copyWith(
        recoverySeed: recovery.seed,
        // Just after the last change when the device that made it had a clock
        // ahead of this one's.
        recoveryUpdatedAtMs: now > current.recoveryUpdatedAtMs
            ? now
            : current.recoveryUpdatedAtMs + 1,
        recoveryRecipient: recovery.recipient,
      ),
    );
  });

  /// Takes on the seed of words the person made on another device at
  /// [updatedAtMs]. Nothing happens unless that is newer than what this device
  /// holds and its identity is still the one with [root]: a vault of the
  /// identity this one replaced must not bring its seed into this one. The
  /// recipient does not come with a new seed: a stolen device could otherwise
  /// have this one make recovery authorities for words of the thief's. So the
  /// person is asked to type the words here once.
  Future<void> takeRecoverySeed(
    Uint8List seed,
    int updatedAtMs, {
    required Uint8List root,
  }) => _serial(() async {
    final current = await future;
    if (current == null ||
        !listEquals(current.root, root) ||
        updatedAtMs <= current.recoveryUpdatedAtMs) {
      return;
    }
    await _install(
      current.copyWith(
        recoverySeed: seed,
        recoveryUpdatedAtMs: updatedAtMs,
        clearRecipient: !listEquals(current.recoverySeed, seed),
      ),
    );
  });

  /// Records the authenticator's secret (or that there is none any more).
  /// With [root], only while the identity is the one with it; with
  /// [replacing], only while that is the secret held.
  Future<void> setAuthenticator(
    Uint8List? secret, {
    Uint8List? root,
    Uint8List? replacing,
  }) => _serial(() async {
    final current = await _require();
    if (root != null && !listEquals(current.root, root)) return;
    if (replacing != null &&
        !listEquals(current.authenticatorSecret, replacing)) {
      return;
    }
    await _install(
      secret == null
          ? current.copyWith(clearAuthenticator: true)
          : current.copyWith(authenticatorSecret: secret),
    );
  });

  /// Runs [change] once [build] and every change before it have ended, however
  /// they ended: a [build] still running would put back what it read. Not to
  /// be called from inside a [change], which would wait for itself.
  Future<void> _serial(Future<void> Function() change) {
    final result = _tail
        .then((_) => future)
        .then((_) => change(), onError: (_) => change());
    _tail = result.then((_) {}, onError: (_) {});
    return result;
  }

  Future<void> _install(ClientIdentity identity) async {
    await _store.write(identity);
    state = AsyncData(identity);
  }

  Future<ClientIdentity> _require() async {
    final current = await future;
    if (current == null) throw StateError('This device has no identity yet.');
    return current;
  }
}

/// Whether to ask the person to check they still have their recovery words
/// (see [recoveryCheckDue]), and the two things that reset it.
final recoveryCheckDueProvider = NotifierProvider<RecoveryCheckDue, bool>(
  RecoveryCheckDue.new,
);

class RecoveryCheckDue extends Notifier<bool> {
  @override
  bool build() {
    final prefs = ref.watch(appPrefsProvider);
    return recoveryCheckDue(
      now: DateTime.now(),
      setAt: prefs.recoveryWordsSetAt,
      checkedAt: prefs.recoveryCheckedAt,
    );
  }

  /// New words were shown and the person typed some of them back.
  Future<void> recordWordsSet() async {
    await ref.read(appPrefsProvider).recordRecoveryWordsSet(DateTime.now());
    ref.invalidateSelf();
  }

  /// The person typed in all their words and they were the current ones.
  Future<void> recordChecked() async {
    await ref.read(appPrefsProvider).recordRecoveryChecked(DateTime.now());
    ref.invalidateSelf();
  }
}

/// Whether [words] are the current recovery words: the seed they make is the
/// one this device keeps. Checked here, with nothing sent anywhere. Throws
/// a `CryptoException` when they are not valid recovery words at all.
Future<bool> recoveryWordsMatch(ClientIdentity identity, String words) async {
  final seed = await IdentityCrypto.seedFromWords(
    normalizeRecoveryWords(words),
  );
  return listEquals(seed, identity.recoverySeed);
}

/// This install's id in the person's device list, made on first use.
final installIdProvider = FutureProvider<String>((ref) async {
  const store = IdentityStore();
  final existing = await store.installId();
  if (existing != null) return existing;
  final id = const Uuid().v4();
  await store.saveInstallId(id);
  return id;
});

/// What this device calls itself to the person's other devices: the name
/// they gave it, or the machine's own.
String deviceName(AppPrefs prefs) => prefs.deviceName ?? defaultDeviceName();

String defaultDeviceName() {
  try {
    final host = Platform.localHostname.replaceAll(RegExp(r'\.local$'), '');
    if (host.isNotEmpty && host != 'localhost') return _clip(host);
  } on Object {
    // No hostname on this platform: fall through to its name.
  }
  return switch (currentPlatform) {
    RaindropPlatform.ios => 'iPhone',
    RaindropPlatform.android => 'Android phone',
    RaindropPlatform.macos => 'Mac',
    RaindropPlatform.windows => 'Windows PC',
    RaindropPlatform.linux => 'Linux PC',
    RaindropPlatform.web => 'Browser',
  };
}

/// Pairing offers carry at most 64 bytes of name.
String _clip(String name) {
  var clipped = name;
  while (clipped.length > 1 && clipped.codeUnits.length > 40) {
    clipped = clipped.substring(0, clipped.length - 1);
  }
  return clipped;
}
