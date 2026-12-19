import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../../core/crypto/crypto_engine.dart';
import '../../core/crypto/identity_crypto.dart';
import '../../core/crypto/mls_crypto_engine.dart';
import '../../core/crypto/totp.dart';
import '../../core/network/api_exception.dart';
import '../../core/network/e2ee_api.dart';
import '../../core/network/members_api.dart';
import '../../core/network/users_api.dart';
import 'device_sign_in.dart';
import 'models/identity_replacement.dart';

/// Puts the person's new identity in the old one's place on one server, and
/// signs this device in with it.
///
/// The account's recovery authority approves it, opened with the old words.
/// An account that never had one is given it first, through this device's old
/// place on the account. The new device key is *staged* beside the old one
/// until the server has said yes; when its answer was lost, signing in with
/// the staged key is how the next call finds out which it was.
///
/// Returns the session when the server is [ReplacementStatus.done], and none
/// when it stays with the old identity. [enrolled] is false when the new
/// authenticator could not be put on the server, which is put right the next
/// time its session opens. Throws what has to be tried again: no
/// connection, or an [ApiException] asking for a code
/// ([needsAuthenticatorCode]).
Future<({ReplacementStatus status, SessionResult? session, bool enrolled})>
replaceIdentityOnServer({
  required UsersApi users,
  required E2eeApi e2ee,
  required MembersApi members,
  required MlsCryptoEngine engine,
  required IdentityReplacement replacement,
  required Uint8List serverKey,
  required String accountId,
  String? typedCode,
}) => _Replacer(
  users: users,
  e2ee: e2ee,
  members: members,
  engine: engine,
  replacement: replacement,
  serverKey: serverKey,
  accountId: accountId,
  typedCode: typedCode,
).run();

class _Replacer {
  _Replacer({
    required this.users,
    required this.e2ee,
    required this.members,
    required this.engine,
    required this.replacement,
    required this.serverKey,
    required this.accountId,
    required this.typedCode,
  });

  final UsersApi users;
  final E2eeApi e2ee;
  final MembersApi members;
  final MlsCryptoEngine engine;
  final IdentityReplacement replacement;
  final Uint8List serverKey;
  final String accountId;
  final String? typedCode;

  static const _refused = (
    status: ReplacementStatus.refused,
    session: null,
    enrolled: true,
  );

  Future<({ReplacementStatus status, SessionResult? session, bool enrolled})>
  run() async {
    final info = await users.serverInfo();
    if (!info.capabilities.contains(identityReplacementCapability)) {
      return (
        status: ReplacementStatus.unsupported,
        session: null,
        enrolled: true,
      );
    }

    final landed = await _signInIfReplaced();
    if (landed != null) return _finish(landed, info);

    final approval = await _findAuthority() ?? await _giveAuthority();
    if (approval == null) return _refused;

    final device = await _stage(replacement.next.root);
    final next = await IdentityCrypto.newRecoveryAuthority(
      recipient: replacement.next.recoveryRecipient!,
      seed: replacement.next.recoverySeed,
      serverKey: serverKey,
      userId: accountId,
    );
    final SessionResult session;
    try {
      session = await _withOldCode(
        (code) => signInStaged(
          api: users,
          engine: engine,
          device: device,
          serverKey: serverKey,
          code: code,
          approve: (nonce) async => (
            signature: await IdentityCrypto.signReplacement(
              words: approval.words,
              current: approval.authority,
              serverKey: serverKey,
              userId: accountId,
              nonce: nonce,
              certificate: device.certificate,
              next: next,
            ),
            next: next,
          ),
        ),
      );
    } on ApiException catch (e) {
      if (e.code == 'invalid_replacement') return _refused;
      rethrow;
    } on CryptoException catch (e) {
      if (e.kind == CryptoErrorKind.backupLocked) return _refused;
      rethrow;
    }
    return _finish(session, info);
  }

  Future<DeviceKeys> _stage(Uint8List root) => engine.stageIdentityFromRoot(
    root: root,
    serverKey: serverKey,
    userId: accountId,
    deviceId: const Uuid().v4(),
  );

  /// A session as the new identity, when the account is already its: an
  /// earlier answer was lost, or the app closed before writing it down.
  Future<SessionResult?> _signInIfReplaced() async {
    try {
      final device = await engine.device();
      if (device != null &&
          listEquals(
            device.userIdentityKey,
            await IdentityCrypto.identityKey(replacement.next.root, serverKey),
          )) {
        return await signInWithDevice(
          api: users,
          engine: engine,
          identity: replacement.next,
          serverKey: serverKey,
          accountId: accountId,
        );
      }
      return await signInStaged(
        api: users,
        engine: engine,
        device: await _stage(replacement.next.root),
        serverKey: serverKey,
      );
    } on ApiException catch (e) {
      if (e.code == 'identity_mismatch') return null;
      rethrow;
    }
  }

  /// The account's authority, and which of the old words open it.
  Future<({String words, RecoveryAuthority authority})?>
  _findAuthority() async {
    for (final words in replacement.words) {
      final seed = await IdentityCrypto.seedFromWords(words);
      try {
        final found = await e2ee.recoveryAuthority(
          await IdentityCrypto.authorityLookupId(seed, serverKey),
        );
        if (found.userId == accountId) {
          return (words: words, authority: found.authority);
        }
      } on ApiException catch (e) {
        if (e.code != 'authority_not_found') rethrow;
      }
    }
    return null;
  }

  /// Gives an account that has no authority one that the old words open.
  /// Null when it has one after all, which they do not, or when nothing here
  /// can speak for the account any more.
  Future<({String words, RecoveryAuthority authority})?>
  _giveAuthority() async {
    final token = await _oldToken();
    if (token == null) return null;
    final words = replacement.words.first;
    final authority = await IdentityCrypto.newRecoveryAuthority(
      recipient: await IdentityCrypto.recipientFromWords(words),
      seed: await IdentityCrypto.seedFromWords(words),
      serverKey: serverKey,
      userId: accountId,
    );
    try {
      await e2ee.putRecoveryAuthority(token, authority);
    } on ApiException catch (e) {
      if (e.code == 'authority_exists') return null;
      rethrow;
    }
    return (words: words, authority: authority);
  }

  /// A session as the old identity: this device's own, or — on a device new
  /// to the account, or one a thief took off it — as a new one.
  Future<String?> _oldToken() async {
    final device = await engine.device();
    if (device != null) {
      try {
        return (await signInAsDevice(
          api: users,
          engine: engine,
          device: device,
          serverKey: serverKey,
        )).token;
      } on ApiException catch (e) {
        const gone = {
          'identity_mismatch',
          'invalid_credentials',
          'device_exists',
          'authenticator_required',
        };
        if (!gone.contains(e.code)) rethrow;
      }
    }
    final root = replacement.oldRoot;
    if (root == null) return null;
    final staged = await _stage(root);
    try {
      return (await _withOldCode(
        (code) => signInStaged(
          api: users,
          engine: engine,
          device: staged,
          serverKey: serverKey,
          code: code,
        ),
      )).token;
    } on ApiException catch (e) {
      if (e.code == 'identity_mismatch') return null;
      rethrow;
    }
  }

  /// Runs [attempt] with the code the person typed, or one from the old
  /// authenticator.
  Future<SessionResult> _withOldCode(
    Future<SessionResult> Function(String? code) attempt,
  ) => withAuthenticatorCode(
    typedCode: typedCode,
    secret: replacement.oldAuthenticator,
    attempt: attempt,
  );

  Future<({ReplacementStatus status, SessionResult? session, bool enrolled})>
  _finish(SessionResult session, ServerInfo info) async {
    // Nothing staged is left when signing in found it committed already.
    final device = await engine.device();
    final newKey = await IdentityCrypto.identityKey(
      replacement.next.root,
      serverKey,
    );
    if (device == null || !listEquals(device.userIdentityKey, newKey)) {
      await engine.commitStagedIdentity();
    }
    final oldRoot = replacement.oldRoot;

    // The account is safe from here on; the rest is put right later if it
    // fails now.
    final secret = replacement.next.authenticatorSecret;
    var enrolled = true;
    try {
      if (secret != null) {
        await e2ee.enrollAuthenticator(
          session.token,
          secret: secret,
          code: Totp.code(secret),
          backupCodes: replacement.backupCodes,
        );
      }
    } on ApiException catch (e) {
      debugPrint('identity replacement: authenticator not enrolled: $e');
      enrolled = false;
    }
    if (oldRoot != null && info.capabilities.contains(profilesCapability)) {
      await _carryProfile(session.token, oldRoot);
    }
    return (
      status: ReplacementStatus.done,
      session: session,
      enrolled: enrolled,
    );
  }

  /// Seals the person's profile again under the key that comes with the new
  /// root, since nobody would open the old one from now on.
  Future<void> _carryProfile(String token, Uint8List oldRoot) async {
    try {
      final stored = await members.profiles(token, [accountId]);
      if (stored.isEmpty) return;
      final profile = await IdentityCrypto.openProfile(
        key: await IdentityCrypto.profileKey(oldRoot, serverKey),
        userId: accountId,
        blob: stored.single.sealed,
      );
      await members.setProfile(
        token,
        await IdentityCrypto.sealProfile(
          key: await IdentityCrypto.profileKey(
            replacement.next.root,
            serverKey,
          ),
          userId: accountId,
          plaintext: profile,
        ),
      );
    } on ApiException catch (e) {
      debugPrint('identity replacement: profile not carried over: $e');
    } on CryptoException catch (e) {
      debugPrint('identity replacement: profile not carried over: $e');
    }
  }
}
