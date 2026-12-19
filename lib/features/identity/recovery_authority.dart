import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/crypto/crypto_engine.dart';
import '../../core/crypto/identity_crypto.dart';
import '../../core/network/api_exception.dart';
import '../../core/network/e2ee_api.dart';
import '../../core/storage/identity_store.dart';
import 'device_sign_in.dart';

/// The servers, by id, where older recovery words than the current ones can
/// still replace the person's identity: the recovery authority there is not
/// the current words'. Known once a server's session has opened.
final olderWordsProvider = NotifierProvider<OlderWords, Set<String>>(
  OlderWords.new,
);

class OlderWords extends Notifier<Set<String>> {
  @override
  Set<String> build() => const {};

  void record(String serverId, {required bool older}) {
    if (state.contains(serverId) == older) return;
    state = older
        ? {...state, serverId}
        : {
            for (final id in state)
              if (id != serverId) id,
          };
  }
}

/// Gives the account on one server its recovery authority, if it has none:
/// what later lets the person replace their identity with the recovery words.
/// Nothing happens on a device that does not hold the words' recipient yet,
/// or that is not signed in there with [identity]. Best-effort; the next
/// session tries again.
///
/// Returns whether the account's authority belongs to other words than the
/// current ones, or null when that was not found out.
Future<bool?> ensureRecoveryAuthority({
  required E2eeApi api,
  required String token,
  required Iterable<String> capabilities,
  required ClientIdentity identity,
  required DeviceKeys device,
  required Uint8List serverKey,
}) async {
  final recipient = identity.recoveryRecipient;
  if (recipient == null ||
      !capabilities.contains(identityReplacementCapability)) {
    return null;
  }
  try {
    if (!await _speaksFor(identity, device, serverKey)) return null;
    final lookupId = await api.recoveryAuthorityLookupId(token);
    if (lookupId != null) {
      return lookupId !=
          await IdentityCrypto.authorityLookupId(
            identity.recoverySeed,
            serverKey,
          );
    }
    await api.putRecoveryAuthority(
      token,
      await IdentityCrypto.newRecoveryAuthority(
        recipient: recipient,
        seed: identity.recoverySeed,
        serverKey: serverKey,
        userId: device.userId,
      ),
    );
    return false;
  } on ApiException catch (e) {
    // authority_exists: another of the person's devices was first.
    if (e.code != 'authority_exists') {
      debugPrint('recovery authority: not set up: $e');
    }
  } on CryptoException catch (e) {
    debugPrint('recovery authority: not set up: $e');
  }
  return null;
}

/// Puts an authority for the current recovery words in the place of the one
/// [oldWords] open, after which those can no longer replace the identity on
/// this server. A lost answer does no harm: the next try finds the current
/// words' authority there.
///
/// Returns false, changing nothing, when the authority is neither's or this
/// device cannot make one. Throws an [ApiException] when the server cannot
/// be reached or wants a code ([needsAuthenticatorCode]).
Future<bool> rotateRecoveryAuthority({
  required E2eeApi api,
  required String token,
  required ClientIdentity identity,
  required DeviceKeys device,
  required Uint8List serverKey,
  required String oldWords,
  String? typedCode,
}) async {
  final recipient = identity.recoveryRecipient;
  if (recipient == null || !await _speaksFor(identity, device, serverKey)) {
    return false;
  }
  final lookupId = await api.recoveryAuthorityLookupId(token);
  if (lookupId ==
      await IdentityCrypto.authorityLookupId(
        identity.recoverySeed,
        serverKey,
      )) {
    return true;
  }
  if (lookupId == null ||
      lookupId !=
          await IdentityCrypto.authorityLookupId(
            await IdentityCrypto.seedFromWords(oldWords),
            serverKey,
          )) {
    return false;
  }

  final current = (await api.recoveryAuthority(lookupId)).authority;
  final next = await IdentityCrypto.newRecoveryAuthority(
    recipient: recipient,
    seed: identity.recoverySeed,
    serverKey: serverKey,
    userId: device.userId,
  );
  final Uint8List signature;
  try {
    signature = await IdentityCrypto.signAuthorityRotation(
      words: oldWords,
      current: current,
      serverKey: serverKey,
      userId: device.userId,
      next: next,
    );
  } on CryptoException catch (e) {
    // Named for these words, but not sealed for them.
    if (e.kind == CryptoErrorKind.backupLocked) return false;
    rethrow;
  }
  await withAuthenticatorCode(
    typedCode: typedCode,
    secret: identity.authenticatorSecret,
    attempt: (code) => api.rotateRecoveryAuthority(
      token,
      next: next,
      signature: signature,
      code: code,
    ),
  );
  return true;
}

/// Whether [device] is the account's under [identity], and not still under
/// one that it replaced.
Future<bool> _speaksFor(
  ClientIdentity identity,
  DeviceKeys device,
  Uint8List serverKey,
) async => listEquals(
  device.userIdentityKey,
  await IdentityCrypto.identityKey(identity.root, serverKey),
);
