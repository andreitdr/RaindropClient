// Adding a server pins the certificate it showed and its identity key, whether
// or not the system trusts that certificate, and so puts it in the vault.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/core/network/api_exception.dart';
import 'package:raindrop_client/core/network/pin_registry.dart';
import 'package:raindrop_client/core/network/users_api.dart';
import 'package:raindrop_client/core/storage/app_prefs.dart';
import 'package:raindrop_client/core/storage/identity_store.dart';
import 'package:raindrop_client/core/storage/secure_store.dart';
import 'package:raindrop_client/core/theme/theme_controller.dart';
import 'package:raindrop_client/features/identity/controllers/vault_follower.dart';
import 'package:raindrop_client/features/identity/controllers/vault_sync.dart';
import 'package:raindrop_client/features/identity/models/vault.dart';
import 'package:raindrop_client/features/onboarding/controllers/connect_server_flow.dart';
import 'package:raindrop_client/features/servers/controllers/session_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/fake_server.dart';
import '../../support/test_certificates.dart';

const _id = '0f8fad5b-d9cb-469f-a165-70867728950e';

class _Follower extends Fake implements VaultFollower {
  @override
  void pushSoon() {}
}

void main() {
  final authority = TestAuthority();
  setUpAll(authority.trust);

  ConnectServerFlow flowTo(FakeServer server) => ConnectServerFlow(
    host: 'localhost',
    port: server.port,
    identity: ClientIdentity(root: Uint8List(32), recoverySeed: Uint8List(32)),
    // The account is written down, so nothing here needs the Rust core.
    knownServers: {
      'localhost:${server.port}': VaultServer(
        host: 'localhost',
        port: server.port,
        displayName: 'Home',
        fingerprint: '',
        identityKey: server.identity.publicKey,
        updatedAtMs: 1,
        accountId: _id,
      ),
    },
  );

  for (final (name, make) in [
    ('the system trusts', authority.issue),
    ('the server made', TestCertificate.selfSigned),
  ]) {
    testWidgets(
      'a server with a certificate $name is pinned when it is added',
      (tester) async {
        FlutterSecureStorage.setMockInitialValues({
          'client.root': base64.encode(Uint8List(32)),
          'client.recovery_seed': base64.encode(Uint8List(32)),
        });
        SharedPreferences.setMockInitialValues({});
        late WidgetRef ref;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appPrefsProvider.overrideWithValue(
                AppPrefs(await SharedPreferences.getInstance()),
              ),
              vaultFollowerProvider.overrideWithValue(_Follower()),
            ],
            child: Consumer(
              builder: (_, r, _) {
                ref = r;
                return const SizedBox();
              },
            ),
          ),
        );

        // Real sockets, which the test's own clock does not move.
        await tester.runAsync(() async {
          final certificate = make();
          final server = await FakeServer.start(certificate);
          addTearDown(
            () => PinRegistry.instance.unpin('localhost', server.port),
          );
          final flow = flowTo(server);
          await flow.probe();
          await flow.persist(
            ref,
            session: SessionResult(
              user: UserProfile(
                userId: _id,
                username: FakeServer.username,
                state: 'active',
                createdAtUtc: DateTime.utc(2026),
              ),
              token: FakeServer.newToken,
              expiresAtUtc: DateTime.utc(2027),
            ),
            displayName: 'Home',
          );

          const secure = SecureStore();
          final key = orderedEquals(server.identity.publicKey);
          expect(await secure.pinnedFingerprint(_id), certificate.fingerprint);
          expect(await secure.pinnedIdentityKey(_id), key);
          final entry = ref.read(vaultProvider).servers.values.single;
          expect(entry.fingerprint, certificate.fingerprint);
          expect(entry.identityKey, key);

          // The connection it was added over is the session's from here on.
          final session = await ref.read(serverSessionProvider(_id).future);
          expect(session!.client, same(flow.client));
          expect(
            session.client.pinner.pinnedFingerprint,
            certificate.fingerprint,
          );
          await session.client.close();
          await server.stop();
        });
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 1));
      },
    );
  }

  test(
    'a certificate the server made has to be the one it speaks of',
    () async {
      final server = await FakeServer.start(TestCertificate.selfSigned());
      addTearDown(server.stop);
      server.speaksOf = TestCertificate.selfSigned();
      final flow = flowTo(server);
      addTearDown(flow.client.close);
      await expectLater(
        flow.probe(),
        throwsA(
          isA<ApiException>().having(
            (e) => e.code,
            'code',
            'certificate_mismatch',
          ),
        ),
      );
    },
  );
}
