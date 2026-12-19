// The recovery seed and the time it dates from: kept together, taken on only
// by the identity they belong to, and only when newer.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/core/crypto/identity_crypto.dart';
import 'package:raindrop_client/core/storage/app_prefs.dart';
import 'package:raindrop_client/core/storage/identity_store.dart';
import 'package:raindrop_client/core/theme/theme_controller.dart';
import 'package:raindrop_client/features/identity/controllers/identity_controller.dart';
import 'package:raindrop_client/features/identity/controllers/vault_sync.dart';
import 'package:raindrop_client/features/identity/models/vault.dart';
import 'package:shared_preferences/shared_preferences.dart';

Uint8List _filled(int value) => Uint8List(32)..fillRange(0, 32, value);

final _root = _filled(1);
final _identity = ClientIdentity(
  root: _root,
  recoverySeed: _filled(2),
  recoveryUpdatedAtMs: 5,
  recoveryRecipient: _filled(3),
  authenticatorSecret: _filled(4),
);

void main() {
  const store = IdentityStore();
  const storage = FlutterSecureStorage();
  late AppPrefs prefs;
  late ProviderContainer container;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    prefs = AppPrefs(await SharedPreferences.getInstance());
    container = ProviderContainer(
      overrides: [appPrefsProvider.overrideWithValue(prefs)],
    );
    addTearDown(container.dispose);
  });

  IdentityController controller() => container.read(identityProvider.notifier);

  group('the time of the recovery words', () {
    test('is kept with their seed, and cleared with it', () async {
      await store.write(_identity);
      expect((await store.read())!.recoveryUpdatedAtMs, 5);

      await store.write(ClientIdentity(root: _root, recoverySeed: _filled(2)));
      expect((await store.read())!.recoveryUpdatedAtMs, 0);

      await store.write(_identity);
      await store.clear();
      expect(await storage.readAll(), isEmpty);
    });

    test('counts for no other seed, nor when it cannot be read', () async {
      await store.write(_identity);
      // As an older build, or a close between the two writes, leaves it.
      await storage.write(
        key: 'client.recovery_seed',
        value: base64.encode(_filled(9)),
      );
      final read = (await store.read())!;
      expect(read.recoverySeed, _filled(9));
      expect(read.recoveryUpdatedAtMs, 0);

      for (final time in ['', '5', '${recoveryIdOf(_filled(9))}:soon']) {
        await storage.write(key: 'client.recovery_time', value: time);
        expect((await store.read())!.recoveryUpdatedAtMs, 0);
      }
    });
  });

  group('taking on new words', () {
    setUp(() => store.write(_identity));

    test('is refused for another identity than the one they are of', () async {
      await controller().takeRecoverySeed(_filled(7), 9, root: _filled(8));
      await container
          .read(vaultProvider.notifier)
          .adoptServers(
            const Vault().withRecovery(_filled(7), 9),
            ClientIdentity(root: _filled(8), recoverySeed: _filled(7)),
          );
      final kept = (await store.read())!;
      expect(kept.recoverySeed, _filled(2));
      expect(kept.recoveryUpdatedAtMs, 5);
      expect(kept.recoveryRecipient, _filled(3));
    });

    test('is refused once a replacement asked for first is in', () async {
      final next = ClientIdentity(root: _filled(8), recoverySeed: _filled(9));
      await Future.wait([
        controller().replace(next),
        controller().takeRecoverySeed(_filled(7), 9, root: _root),
        controller().setAuthenticator(_filled(6), root: _root),
      ]);
      final kept = (await store.read())!;
      expect(kept.root, next.root);
      expect(kept.recoverySeed, next.recoverySeed);
      expect(kept.authenticatorSecret, isNull);
    });

    test('ends at the newer, whichever comes first', () async {
      final older = (seed: _filled(6), at: 8);
      final newer = (seed: _filled(7), at: 9);
      for (final order in [
        [older, newer],
        [newer, older],
      ]) {
        await controller().replace(_identity);
        await Future.wait([
          for (final words in order)
            controller().takeRecoverySeed(words.seed, words.at, root: _root),
        ]);
        final kept = (await store.read())!;
        expect(kept.recoverySeed, newer.seed);
        expect(kept.recoveryUpdatedAtMs, newer.at);
        expect(kept.recoveryRecipient, isNull);
      }
    });

    test('keeps the recipient when only the time is news', () async {
      await controller().takeRecoverySeed(_filled(2), 9, root: _root);
      final kept = (await store.read())!;
      expect(kept.recoveryUpdatedAtMs, 9);
      expect(kept.recoveryRecipient, _filled(3));
    });

    test('loses nothing to an authenticator set meanwhile', () async {
      await Future.wait([
        controller().setAuthenticator(_filled(6)),
        controller().takeRecoverySeed(_filled(7), 9, root: _root),
      ]);
      final kept = (await store.read())!;
      expect(kept.authenticatorSecret, _filled(6));
      expect(kept.recoverySeed, _filled(7));

      // Dropping the one held before does not touch the one set since.
      await controller().setAuthenticator(null, replacing: _filled(4));
      expect((await store.read())!.authenticatorSecret, _filled(6));
    });

    test('leaves nothing of them in the preferences', () async {
      await container
          .read(vaultProvider.notifier)
          .adoptServers(const Vault().withRecovery(_filled(7), 9), _identity);
      expect((await store.read())!.recoverySeed, _filled(7));
      expect(container.read(vaultProvider).recoverySeed, isNull);
      expect(prefs.identityVaultJson, isNotEmpty);
      expect(prefs.identityVaultJson.containsKey('recovery'), isFalse);
      expect(
        jsonEncode(prefs.identityVaultJson),
        isNot(contains(base64.encode(_filled(7)))),
      );
    });
  });

  test('new words are always newer than the ones before', () async {
    const ahead = 4000000000000;
    await store.write(_identity.copyWith(recoveryUpdatedAtMs: ahead));
    final recovery = NewRecoveryKey(
      words: 'new words',
      seed: _filled(7),
      recipient: _filled(8),
    );
    await controller().changeRecoveryKey(recovery);
    final kept = (await store.read())!;
    expect(kept.recoverySeed, _filled(7));
    expect(kept.recoveryUpdatedAtMs, ahead + 1);
  });

  test('a change that fails does not hold up the next', () async {
    // No identity yet: there is nothing to put an authenticator in.
    final failed = controller().setAuthenticator(_filled(6));
    final next = controller().replace(_identity);
    await expectLater(failed, throwsStateError);
    await next;
    expect((await store.read())!.root, _root);
  });
}
