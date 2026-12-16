/// The person's one identity, as the Rust core computes it: the root secret,
/// the account it has on each server, the recovery key, the vault, the app
/// PIN and pairing a new device (`RaindropCrypto/docs/root-identity.md`).
///
/// Free functions over bytes — none of this belongs to one server's
/// [CryptoEngine]. The secrets themselves live in `IdentityStore`; nothing
/// here keeps them.
library;

import 'dart:typed_data';

import 'bridge/api/identity.dart' as rust;
import 'crypto_engine.dart';
import 'mls_crypto_engine.dart';

/// A new recovery key: [words] to show the person once, and the [seed] the
/// device keeps so it can seal the root on servers joined later, with the
/// [recipient] it keeps so it can make recovery authorities there.
class NewRecoveryKey {
  const NewRecoveryKey({
    required this.words,
    required this.seed,
    required this.recipient,
  });

  final String words;
  final Uint8List seed;
  final Uint8List recipient;
}

/// What a server checks an identity replacement against: a key whose private
/// half ([sealedKey]) only the recovery words open.
class RecoveryAuthority {
  const RecoveryAuthority({
    required this.lookupId,
    required this.publicKey,
    required this.sealedKey,
  });

  final String lookupId;
  final Uint8List publicKey;
  final Uint8List sealedKey;
}

/// A new device's side of a pairing in progress.
class PairingStart {
  const PairingStart({
    required this.offer,
    required this.commitment,
    required this.codeSecret,
    required this.exchangeSecret,
  });

  /// Handed to the relay.
  final Uint8List offer;

  /// Goes in the pairing code.
  final Uint8List commitment;

  /// Goes in the pairing code too, and never to the relay. The approval is
  /// sealed to it, so only a device that saw the code can seal one that
  /// opens. Held in memory until the approval arrives, and nowhere longer.
  final Uint8List codeSecret;

  /// Held in memory until the approval arrives, and nowhere longer.
  final Uint8List exchangeSecret;
}

abstract final class IdentityCrypto {
  static Future<Uint8List> newRoot() => guardCrypto(rust.newRootSecret);

  /// The account id [root] has on the server whose identity key is
  /// [serverKey]. The same on every paired device, and unrelated to the
  /// account on any other server.
  static Future<String> accountId(Uint8List root, Uint8List serverKey) =>
      guardCrypto(
        () async =>
            (await rust.deriveAccount(root: root, serverKey: serverKey)).userId,
      );

  /// The identity key [root] certifies devices with on that server. A device
  /// whose own key is another belongs to an identity since replaced, or to
  /// one not replaced there yet.
  static Future<Uint8List> identityKey(Uint8List root, Uint8List serverKey) =>
      guardCrypto(
        () async => (await rust.deriveAccount(
          root: root,
          serverKey: serverKey,
        )).identityKey,
      );

  static Future<NewRecoveryKey> newRecoveryKey() => guardCrypto(() async {
    final made = await rust.newRecoveryKey();
    return NewRecoveryKey(
      words: made.words,
      seed: made.seed,
      recipient: made.recipient,
    );
  });

  /// What a device keeps of [words] to make recovery authorities with.
  static Future<Uint8List> recipientFromWords(String words) =>
      guardCrypto(() => rust.recoveryRecipientFromWords(words: words));

  /// The name the recovery authority is stored under on one server.
  static Future<String> authorityLookupId(
    Uint8List seed,
    Uint8List serverKey,
  ) => guardCrypto(
    () => rust.recoveryAuthorityLookupId(seed: seed, serverKey: serverKey),
  );

  /// Makes [userId]'s recovery authority for one server. Nobody can use it
  /// without the words, this device included.
  static Future<RecoveryAuthority> newRecoveryAuthority({
    required Uint8List recipient,
    required Uint8List seed,
    required Uint8List serverKey,
    required String userId,
  }) => guardCrypto(() async {
    final made = await rust.newRecoveryAuthority(
      recipient: recipient,
      seed: seed,
      serverKey: serverKey,
      userId: userId,
    );
    return RecoveryAuthority(
      lookupId: made.lookupId,
      publicKey: made.publicKey,
      sealedKey: made.sealedKey,
    );
  });

  /// Opens [current] with [words] and approves the identity that signed
  /// [certificate] taking the account over, with [next] in its place. Throws
  /// [CryptoErrorKind.backupLocked] when it was sealed for other words.
  static Future<Uint8List> signReplacement({
    required String words,
    required RecoveryAuthority current,
    required Uint8List serverKey,
    required String userId,
    required Uint8List nonce,
    required Uint8List certificate,
    required RecoveryAuthority next,
  }) => guardCrypto(
    () => rust.signIdentityReplacement(
      words: words,
      current: _toRust(current),
      serverKey: serverKey,
      userId: userId,
      nonce: nonce,
      certificate: certificate,
      next: _toRust(next),
    ),
  );

  /// Opens [current] with the old [words] and approves [next], made for new
  /// ones, taking its place. Throws as [signReplacement] does.
  static Future<Uint8List> signAuthorityRotation({
    required String words,
    required RecoveryAuthority current,
    required Uint8List serverKey,
    required String userId,
    required RecoveryAuthority next,
  }) => guardCrypto(
    () => rust.signAuthorityRotation(
      words: words,
      current: _toRust(current),
      serverKey: serverKey,
      userId: userId,
      next: _toRust(next),
    ),
  );

  static rust.RecoveryAuthority _toRust(RecoveryAuthority a) =>
      rust.RecoveryAuthority(
        lookupId: a.lookupId,
        publicKey: a.publicKey,
        sealedKey: a.sealedKey,
      );

  /// Throws [CryptoErrorKind.malformed] for a typo: the words carry a checksum.
  static Future<Uint8List> seedFromWords(String words) =>
      guardCrypto(() => rust.recoverySeedFromWords(words: words));

  /// The name the sealed root is stored under on one server.
  static Future<String> lookupId(Uint8List seed, Uint8List serverKey) =>
      guardCrypto(
        () => rust.recoveryLookupId(seed: seed, serverKey: serverKey),
      );

  static Future<Uint8List> sealRoot({
    required Uint8List seed,
    required Uint8List serverKey,
    required Uint8List root,
  }) => guardCrypto(
    () => rust.sealRoot(seed: seed, serverKey: serverKey, root: root),
  );

  /// Throws [CryptoErrorKind.backupLocked] for the wrong words.
  static Future<Uint8List> openRoot({
    required Uint8List seed,
    required Uint8List serverKey,
    required Uint8List blob,
  }) => guardCrypto(
    () => rust.openRoot(seed: seed, serverKey: serverKey, blob: blob),
  );

  static Future<Uint8List> sealVault({
    required Uint8List root,
    required Uint8List serverKey,
    required Uint8List plaintext,
  }) => guardCrypto(
    () =>
        rust.sealVault(root: root, serverKey: serverKey, plaintext: plaintext),
  );

  static Future<Uint8List> openVault({
    required Uint8List root,
    required Uint8List serverKey,
    required Uint8List blob,
  }) => guardCrypto(
    () => rust.openVault(root: root, serverKey: serverKey, blob: blob),
  );

  /// The key [root] seals its profile on the server whose identity key is
  /// [serverKey] under: the same on every device the person has paired.
  static Future<Uint8List> profileKey(Uint8List root, Uint8List serverKey) =>
      guardCrypto(
        () => rust.deriveProfileKey(root: root, serverKey: serverKey),
      );

  /// Seals a profile's bytes as [userId]'s, under their profile [key].
  static Future<Uint8List> sealProfile({
    required Uint8List key,
    required String userId,
    required Uint8List plaintext,
  }) => guardCrypto(
    () => rust.sealProfile(key: key, userId: userId, plaintext: plaintext),
  );

  /// Opens [userId]'s sealed profile; a [CryptoException] when it is not
  /// theirs or not under [key].
  static Future<Uint8List> openProfile({
    required Uint8List key,
    required String userId,
    required Uint8List blob,
  }) =>
      guardCrypto(() => rust.openProfile(key: key, userId: userId, blob: blob));

  static Future<Uint8List> sealWithPin(Uint8List plaintext, String pin) =>
      guardCrypto(() => rust.sealWithPin(plaintext: plaintext, pin: pin));

  /// Throws [CryptoErrorKind.backupLocked] for the wrong PIN.
  static Future<Uint8List> openWithPin(Uint8List blob, String pin) =>
      guardCrypto(() => rust.openWithPin(blob: blob, pin: pin));

  static Future<PairingStart> beginPairing({
    required String deviceName,
    required String platform,
  }) => guardCrypto(() async {
    final begun = await rust.beginPairing(
      deviceName: deviceName,
      platform: platform,
    );
    return PairingStart(
      offer: begun.offer,
      commitment: begun.commitment,
      codeSecret: begun.codeSecret,
      exchangeSecret: begun.exchangeSecret,
    );
  });

  /// Who is asking to be paired, once [offer] has been checked against the
  /// pairing code's [commitment]. Throws [CryptoErrorKind.verification] when
  /// the relay handed over a different offer.
  static Future<({String deviceName, String platform})> readPairingOffer(
    Uint8List offer,
    Uint8List commitment,
  ) => guardCrypto(() async {
    final info = await rust.readPairingOffer(
      offer: offer,
      commitment: commitment,
    );
    return (deviceName: info.deviceName, platform: info.platform);
  });

  /// Seals [payload] to [offer] and the pairing code's [codeSecret], after
  /// checking [offer] against the code's [commitment].
  static Future<Uint8List> approvePairing({
    required Uint8List offer,
    required Uint8List commitment,
    required Uint8List codeSecret,
    required Uint8List payload,
  }) => guardCrypto(
    () => rust.approvePairing(
      offer: offer,
      commitment: commitment,
      codeSecret: codeSecret,
      payload: payload,
    ),
  );

  /// Throws [CryptoErrorKind.verification] for an approval not sealed to
  /// [codeSecret] — one the relay made itself rather than a device that saw
  /// the code.
  static Future<Uint8List> completePairing({
    required Uint8List approval,
    required Uint8List offer,
    required Uint8List exchangeSecret,
    required Uint8List codeSecret,
  }) => guardCrypto(
    () => rust.completePairing(
      approval: approval,
      offer: offer,
      exchangeSecret: exchangeSecret,
      codeSecret: codeSecret,
    ),
  );
}
