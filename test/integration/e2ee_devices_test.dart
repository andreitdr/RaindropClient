// End-to-end test of device identities against a real RaindropServer, with
// the real Rust crypto core: what the C# server parses and verifies is exactly
// what the Rust core produces.
//
// Needs the crypto library built (`cargo build -p raindrop_crypto_ffi` in
// ../RaindropCrypto) and a server with a fresh database, named by
// RAINDROP_TEST_SERVER (host:port), for example:
//
//   RAINDROP_URLS=https://localhost:5097 RAINDROP_DB_CONNECTION_STRING="Data Source=/tmp/e2ee.db" dotnet run --project ../RaindropServer/ServerCli
//   RAINDROP_TEST_SERVER=localhost:5097 flutter test test/integration
//
// Skips itself when either is missing.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/core/crypto/mls_crypto_engine.dart';
import 'package:raindrop_client/core/network/api_exception.dart';
import 'package:raindrop_client/core/network/e2ee_api.dart';
import 'package:raindrop_client/core/network/raindrop_channel.dart';
import 'package:raindrop_client/core/network/users_api.dart';
import 'package:raindrop_client/features/identity/device_sign_in.dart';
import 'package:uuid/uuid.dart';

import 'support/sign_up.dart';

const _uuid = Uuid();

Matcher _apiError(String code) =>
    throwsA(isA<ApiException>().having((e) => e.code, 'code', code));

void main() {
  late Directory dir;
  late UsersApi users;
  late E2eeApi api;

  setUpAll(() async {
    if (integrationSkip != null) return;
    await loadCrypto();
    final parts = testServer!.split(':');
    final client = RaindropChannel.firstContact(
      host: parts[0],
      port: int.parse(parts[1]),
    );
    users = UsersApi(client);
    api = E2eeApi(client);
  });
  setUp(() => dir = Directory.systemTemp.createTempSync('raindrop_e2ee'));
  tearDown(() => dir.deleteSync(recursive: true));

  Future<MlsCryptoEngine> engine(String name) => MlsCryptoEngine.open(
    path: '${dir.path}/$name.db',
    key: Uint8List(32)..fillRange(0, 32, name.length),
  );

  test('devices, binding, a second device and revoking', () async {
    final info = await users.serverInfo();
    expect(info.capabilities, contains(e2eeDevicesCapability));
    final serverKey = info.identityKey!;

    // Alice's first device establishes her identity.
    final person = await newPerson();
    final laptop = await engine('laptop');
    final alice = await signUp(
      users,
      laptop,
      username: freshName('alice'),
      person: person,
    );
    final laptopKeys = (await laptop.device())!;

    // What the app does each time it connects: confirm the device (a no-op)
    // and bind the session.
    await api.registerDevice(alice.token, laptopKeys.certificate);
    await api.bindSession(
      alice.token,
      deviceId: laptopKeys.deviceId,
      signature: await laptop.signSessionChallenge(
        await api.sessionChallenge(alice.token),
      ),
    );

    // A signature by another key does not bind.
    final other = await engine('other');
    await other.createIdentity(userId: alice.user.userId, deviceId: _uuid.v4());
    final nonce = await api.sessionChallenge(alice.token);
    await expectLater(
      api.bindSession(
        alice.token,
        deviceId: laptopKeys.deviceId,
        signature: await other.signSessionChallenge(nonce),
      ),
      _apiError('invalid_signature'),
    );

    // A device signed by a different identity key cannot sign in as her.
    final stranger = (await other.device())!;
    final challenge = await users.beginAuth(alice.user.userId);
    await expectLater(
      users.completeAuth(
        userId: alice.user.userId,
        deviceId: stranger.deviceId,
        nonce: challenge,
        signature: await other.signAuthChallenge(
          serverKey: serverKey,
          nonce: challenge,
        ),
        certificate: stranger.certificate,
      ),
      _apiError('identity_mismatch'),
    );

    // Bob sees Alice's identity key and device.
    final bob = await signUp(
      users,
      await engine('bob'),
      username: freshName('bob'),
    );
    final listed = await api.listDevices(bob.token, [alice.user.userId]);
    expect(listed.single.identityKey, laptopKeys.userIdentityKey);
    expect(listed.single.devices.single.deviceId, laptopKeys.deviceId);

    // Her phone, really hers, still cannot be added through the laptop's
    // session: that would skip the authenticator. It signs in for itself.
    final phone = await engine('phone');
    final phoneKeys = await phone.createIdentityFromRoot(
      root: person.root,
      serverKey: serverKey,
      deviceId: _uuid.v4(),
    );
    await expectLater(
      api.registerDevice(alice.token, phoneKeys.certificate),
      _apiError('certificate_mismatch'),
    );
    final onPhone = await signInWithDevice(
      api: users,
      engine: phone,
      identity: person,
      serverKey: serverKey,
    );
    expect(phoneKeys.userIdentityKey, laptopKeys.userIdentityKey);
    expect(
      (await api.listDevices(bob.token, [alice.user.userId])).single.devices,
      hasLength(2),
    );

    // The laptop revokes the phone; the phone's session ends.
    await api.revokeDevice(alice.token, phoneKeys.deviceId);
    await expectLater(
      api.listDevices(onPhone.token, [alice.user.userId]),
      _apiError('invalid_session'),
    );
  }, skip: integrationSkip);
}
