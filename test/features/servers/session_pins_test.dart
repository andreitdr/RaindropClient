// Which certificates a server in the list may answer with. One added by a
// build that did not pin those the system trusts has no pins: it is held to
// the system's trust and pinned then, never open to whoever answers.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/core/crypto/mls_crypto_engine.dart';
import 'package:raindrop_client/core/models/server_profile.dart';
import 'package:raindrop_client/core/network/pin_registry.dart';
import 'package:raindrop_client/core/storage/app_prefs.dart';
import 'package:raindrop_client/core/storage/secure_store.dart';
import 'package:raindrop_client/core/theme/theme_controller.dart';
import 'package:raindrop_client/features/identity/controllers/vault_follower.dart';
import 'package:raindrop_client/features/security/controllers/device_setup_controller.dart';
import 'package:raindrop_client/features/servers/controllers/session_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/crypto_library.dart';
import '../../support/fake_server.dart';
import '../../support/test_certificates.dart';

const _id = '0f8fad5b-d9cb-469f-a165-70867728950e';
const _token = 'the session of before';

class _Follower extends Fake implements VaultFollower {
  int pushes = 0;

  @override
  void pushSoon() => pushes++;
}

void main() {
  final authority = TestAuthority();
  const secure = SecureStore();
  late FakeServer server;
  late _Follower follower;
  late Directory dir;

  setUpAll(() async {
    authority.trust();
    await loadCryptoLibrary();
  });

  setUp(() {
    dir = Directory.systemTemp.createTempSync('raindrop_session_pins');
    follower = _Follower();
  });
  tearDown(() async {
    await server.stop();
    PinRegistry.instance.unpin('localhost', server.port);
    dir.deleteSync(recursive: true);
  });

  /// The app as it starts, with [server] in its list and nothing pinned for
  /// it but what is given.
  Future<ProviderContainer> start({
    String? token = _token,
    TestCertificate? pinned,
    TestKey? identity,
  }) async {
    FlutterSecureStorage.setMockInitialValues({
      'client.root': base64.encode(Uint8List(32)..[0] = 1),
      'client.recovery_seed': base64.encode(Uint8List(32)),
      'server.$_id.token': ?token,
      'server.$_id.fingerprint': ?pinned?.fingerprint,
      if (identity != null)
        'server.$_id.identity': base64.encode(identity.publicKey),
    });
    SharedPreferences.setMockInitialValues({
      'servers.list': jsonEncode([
        ServerProfile(
          id: _id,
          host: 'localhost',
          port: server.port,
          displayName: 'Home',
        ).toJson(),
      ]),
    });
    final container = ProviderContainer(
      overrides: [
        appPrefsProvider.overrideWithValue(
          AppPrefs(await SharedPreferences.getInstance()),
        ),
        vaultFollowerProvider.overrideWithValue(follower),
        cryptoEngineProvider.overrideWith((ref, serverId) async {
          final engine = await MlsCryptoEngine.open(
            path: '${dir.path}/store.db',
            key: Uint8List(32)..[0] = 1,
          );
          ref.onDispose(engine.dispose);
          return engine;
        }),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  Future<ServerSession?> session(ProviderContainer container) async {
    final opened = await container.read(serverSessionProvider(_id).future);
    // The refusal is noted a moment later.
    await Future<void>.delayed(Duration.zero);
    return opened;
  }

  test('a server without a pin does not get the session token under a '
      'certificate that anybody could have made', () async {
    server = await FakeServer.start(TestCertificate.selfSigned());
    final container = await start();

    expect(await session(container), isNull);
    expect(server.calls, isEmpty);
    expect(
      container.read(signInFailureProvider(_id))?.code,
      'certificate_mismatch',
    );
    expect(await secure.pinnedFingerprint(_id), isNull);
    expect(await secure.sessionToken(_id), _token, reason: 'it is still good');
  });

  test('a server without a pin is pinned when the system trusts it', () async {
    final certificate = authority.issue();
    server = await FakeServer.start(certificate);
    final container = await start();

    expect((await session(container))?.token, _token);
    expect(await secure.pinnedFingerprint(_id), certificate.fingerprint);
    expect(
      await secure.pinnedIdentityKey(_id),
      orderedEquals(server.identity.publicKey),
    );
    expect(follower.pushes, 1, reason: 'the vault can carry it now');
  });

  test(
    'a server without pins signs in again once its session lapsed',
    () async {
      server = await FakeServer.start(authority.issue());
      final container = await start(token: null);

      expect((await session(container))?.token, FakeServer.newToken);
      expect(
        await secure.pinnedIdentityKey(_id),
        orderedEquals(server.identity.publicKey),
      );
      expect(await secure.sessionToken(_id), FakeServer.newToken);
    },
    skip: needsCryptoLibrary,
  );

  test('a server without pins behind a proxy the system trusts is pinned by '
      "the proxy's certificate and its own key", () async {
    final proxy = authority.issue();
    server = await FakeServer.start(proxy);
    server.speaksOf = TestCertificate.selfSigned();
    final container = await start();

    expect((await session(container))?.token, _token);
    expect(await secure.pinnedFingerprint(_id), proxy.fingerprint);
    expect(
      await secure.pinnedIdentityKey(_id),
      orderedEquals(server.identity.publicKey),
    );
  });

  test('a server pinned by a certificate the system trusts does not give the '
      'token to one that anybody could have made', () async {
    final certificate = authority.issue();
    server = await FakeServer.start(TestCertificate.selfSigned());
    final container = await start(pinned: certificate, identity: TestKey());

    expect(await session(container), isNull);
    expect(server.tokens, isEmpty);
    expect(
      container.read(signInFailureProvider(_id))?.code,
      'certificate_mismatch',
    );
    expect(await secure.pinnedFingerprint(_id), certificate.fingerprint);
  });

  test('a renewed certificate the system trusts is accepted, and pinned when '
      "the server's key signed it", () async {
    final before = authority.issue(), renewed = authority.issue();
    server = await FakeServer.start(renewed);

    expect(
      (await session(await start(pinned: before, identity: TestKey())))?.token,
      _token,
    );
    expect(
      await secure.pinnedFingerprint(_id),
      before.fingerprint,
      reason: 'signed by a key that is not the pinned one',
    );

    final container = await start(pinned: before, identity: server.identity);
    expect((await session(container))?.token, _token);
    expect(await secure.pinnedFingerprint(_id), renewed.fingerprint);
    expect(follower.pushes, 0, reason: 'nothing was missing');
  });

  test(
    "a certificate the server made is followed when its key signed it",
    () async {
      final renewed = TestCertificate.selfSigned();
      server = await FakeServer.start(renewed);
      final container = await start(
        pinned: TestCertificate.selfSigned(),
        identity: server.identity,
      );

      expect((await session(container))?.token, _token);
      expect(await secure.pinnedFingerprint(_id), renewed.fingerprint);
    },
  );

  test("the voice library's sockets get the pin with the session", () async {
    final certificate = authority.issue();
    server = await FakeServer.start(certificate);
    await session(await start());

    final presented = await SecureSocket.connect('localhost', server.port);
    addTearDown(presented.destroy);
    expect(
      PinRegistry.instance.accepts(
        presented.peerCertificate!,
        'localhost',
        server.port,
      ),
      isTrue,
    );
  });
}
