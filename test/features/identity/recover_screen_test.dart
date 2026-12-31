// Recovering with the 24 words, over a real connection to a server that holds
// the sealed root: the server ends up in the list with its pins, whether or not
// the system trusts its certificate. Needs the Rust core.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/core/crypto/identity_crypto.dart';
import 'package:raindrop_client/core/storage/app_prefs.dart';
import 'package:raindrop_client/core/storage/secure_store.dart';
import 'package:raindrop_client/core/theme/theme_controller.dart';
import 'package:raindrop_client/features/identity/controllers/vault_follower.dart';
import 'package:raindrop_client/features/identity/screens/recover_screen.dart';
import 'package:raindrop_client/features/servers/controllers/servers_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/crypto_library.dart';
import '../../support/fake_server.dart';
import '../../support/test_certificates.dart';

class _Follower extends Fake implements VaultFollower {
  @override
  void pushSoon() {}
}

void main() {
  final authority = TestAuthority();
  setUpAll(() async {
    authority.trust();
    await loadCryptoLibrary();
  });

  for (final (name, make) in [
    ('the system trusts', authority.issue),
    ('the server made', TestCertificate.selfSigned),
  ]) {
    testWidgets('recovers from a server with a certificate $name', (
      tester,
    ) async {
      FlutterSecureStorage.setMockInitialValues({});
      SharedPreferences.setMockInitialValues({});
      final container = ProviderContainer(
        overrides: [
          appPrefsProvider.overrideWithValue(
            AppPrefs(await SharedPreferences.getInstance()),
          ),
          vaultFollowerProvider.overrideWithValue(_Follower()),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: RecoverScreen()),
        ),
      );

      // Real sockets, which the test's own clock does not move.
      await tester.runAsync(() async {
        final certificate = make();
        final server = await FakeServer.start(certificate);
        final words = await IdentityCrypto.newRecoveryKey();
        server.sealedRoot = await IdentityCrypto.sealRoot(
          seed: words.seed,
          serverKey: server.identity.publicKey,
          root: await IdentityCrypto.newRoot(),
        );

        final fields = find.byType(TextFormField);
        await tester.enterText(fields.at(0), 'localhost');
        await tester.enterText(fields.at(1), '${server.port}');
        await tester.enterText(fields.at(2), words.words);
        await tester.ensureVisible(find.text('Recover'));
        await tester.pump();
        await tester.tap(find.text('Recover'));
        await tester.pump();
        // Until it is done, one way or the other: the button is back.
        while (container.read(serversControllerProvider).isEmpty &&
            find.text('Recover').evaluate().isEmpty) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          await tester.pump();
        }

        final listed = container.read(serversControllerProvider);
        expect(listed, hasLength(1));
        expect(listed.single.port, server.port);
        const secure = SecureStore();
        final id = listed.single.id;
        expect(await secure.pinnedFingerprint(id), certificate.fingerprint);
        expect(
          await secure.pinnedIdentityKey(id),
          orderedEquals(server.identity.publicKey),
        );
        await server.stop();
      });
      await tester.pumpWidget(const SizedBox());
    }, skip: needsCryptoLibrary != null);
  }
}
