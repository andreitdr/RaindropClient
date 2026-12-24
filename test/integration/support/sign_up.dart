// What every integration test needs before it can start: the Rust core loaded,
// and people signed up on the server under test the way the app signs them up.
import 'dart:io';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated_io.dart';
import 'package:raindrop_client/core/crypto/bridge/frb_generated.dart';
import 'package:raindrop_client/core/crypto/identity_crypto.dart';
import 'package:raindrop_client/core/crypto/message_payload.dart';
import 'package:raindrop_client/core/crypto/mls_crypto_engine.dart';
import 'package:raindrop_client/core/network/users_api.dart';
import 'package:raindrop_client/core/storage/identity_store.dart';
import 'package:raindrop_client/features/identity/device_sign_in.dart';
import 'package:raindrop_client/features/security/controllers/channel_groups.dart';

const _library = '../RaindropCrypto/target/debug/libraindrop_crypto_ffi.dylib';

/// The server under test, as host:port.
final testServer = Platform.environment['RAINDROP_TEST_SERVER'];

/// Why these tests cannot run here, or null when they can.
final integrationSkip = testServer == null
    ? 'set RAINDROP_TEST_SERVER'
    : !File(_library).existsSync()
    ? 'build RaindropCrypto first'
    : null;

Future<void> loadCrypto() => RustLib.init(
  externalLibrary: ExternalLibrary.open(File(_library).absolute.path),
);

/// A username nobody on the server has yet.
String freshName(String base) =>
    '$base${DateTime.now().microsecondsSinceEpoch}';

/// Somebody new, who is on no server yet.
Future<ClientIdentity> newPerson() async => ClientIdentity(
  root: await IdentityCrypto.newRoot(),
  recoverySeed: (await IdentityCrypto.newRecoveryKey()).seed,
);

/// Registers [person] (somebody new unless given) as [username], on the device
/// whose empty store [engine] holds. The session is bound to that device.
Future<SessionResult> signUp(
  UsersApi users,
  MlsCryptoEngine engine, {
  required String username,
  ClientIdentity? person,
}) async => signInWithDevice(
  api: users,
  engine: engine,
  identity: person ?? await newPerson(),
  serverKey: (await users.serverInfo()).identityKey!,
  username: username,
);

/// [signUp] for a test that only wants the session: the device's keys are kept
/// in [dir] and never used again.
Future<SessionResult> signUpIn(
  Directory dir,
  UsersApi users, {
  required String username,
}) async {
  final engine = await MlsCryptoEngine.open(
    path: '${dir.path}/${DateTime.now().microsecondsSinceEpoch}.db',
    key: Uint8List(32)..fillRange(0, 32, 1),
  );
  try {
    return await signUp(users, engine, username: username);
  } finally {
    engine.dispose();
  }
}

extension SignedSend on ChannelGroups {
  /// Encrypts [payload] as the app sends it: attested, or a reader would hide
  /// it. One that is already attested, and a reaction, stay as they are.
  Future<Uint8List> encryptSigned(
    String channelId,
    MessagePayload payload,
  ) async {
    final bytes = payload.attestationBytes(channelId);
    final signed =
        payload.attestation != null ||
            payload.type == MessagePayload.reactionType
        ? payload
        : payload.withAttestation(
            payload.attestsFiles
                ? await engine.signMessageAttestationV2(bytes)
                : await engine.signMessageAttestation(bytes),
          );
    return encrypt(channelId, signed.encode());
  }
}
