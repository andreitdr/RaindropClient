// Replacing the identity: what is remembered until every server has been seen
// to, what is forgotten then, and what the person is told. The replacing
// itself needs a server: test/integration/identity_replacement_test.dart.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/core/models/server_profile.dart';
import 'package:raindrop_client/core/network/api_exception.dart';
import 'package:raindrop_client/core/storage/app_prefs.dart';
import 'package:raindrop_client/core/storage/identity_store.dart';
import 'package:raindrop_client/core/theme/theme_controller.dart';
import 'package:raindrop_client/features/identity/controllers/identity_controller.dart';
import 'package:raindrop_client/features/identity/controllers/identity_replacement.dart';
import 'package:raindrop_client/features/identity/controllers/pairing.dart';
import 'package:raindrop_client/features/identity/models/identity_backup.dart';
import 'package:raindrop_client/features/identity/models/identity_replacement.dart';
import 'package:raindrop_client/features/identity/models/vault.dart';
import 'package:raindrop_client/features/identity/screens/replace_identity_screen.dart';
import 'package:raindrop_client/features/servers/controllers/servers_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

Uint8List _filled(int value) => Uint8List(32)..fillRange(0, 32, value);

final _next = ClientIdentity(
  root: _filled(1),
  recoverySeed: _filled(2),
  recoveryUpdatedAtMs: 12,
  recoveryRecipient: _filled(3),
  authenticatorSecret: _filled(4),
);

final _begun = IdentityReplacement(
  next: _next,
  servers: const {
    'a': ReplacementStatus.pending,
    'b': ReplacementStatus.pending,
  },
  words: const ['old words'],
  oldRoot: _filled(5),
  oldAuthenticator: _filled(6),
  backupCodes: const ['one', 'two'],
);

Future<ProviderContainer> _container() async {
  SharedPreferences.setMockInitialValues({});
  final prefs = AppPrefs(await SharedPreferences.getInstance());
  final container = ProviderContainer(
    overrides: [appPrefsProvider.overrideWithValue(prefs)],
  );
  addTearDown(container.dispose);
  return container;
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  group('what is remembered', () {
    test('survives being written down', () {
      final read = IdentityReplacement.decode(_begun.encode());
      expect(read.encode(), _begun.encode());
      expect(read.next.recoveryRecipient, _next.recoveryRecipient);
      expect(read.next.recoveryUpdatedAtMs, 12);
      final older = jsonDecode(_begun.encode()) as Map<String, dynamic>;
      (older['next'] as Map).remove('seedUpdatedAt');
      expect(
        IdentityReplacement.decode(jsonEncode(older)).next.recoveryUpdatedAtMs,
        0,
      );
      expect(read.previous.root, _filled(5));
      expect(read.previous.authenticatorSecret, _filled(6));
    });

    test('keeps the old secrets while any server is left, and no longer', () {
      final half = _begun.withStatus('a', ReplacementStatus.done);
      expect(half.isFinished, isFalse);
      expect(half.words, ['old words']);

      final ended = half.withStatus('b', ReplacementStatus.refused);
      expect(ended.isFinished, isTrue);
      expect(ended.words, isEmpty);
      expect(ended.oldRoot, isNull);
      expect(ended.oldAuthenticator, isNull);
      expect(ended.backupCodes, isEmpty);

      final again = ended.withWords('b', 'earlier words');
      expect(again.isPendingOn('b'), isTrue);
      expect(again.isPendingOn('a'), isFalse);
      expect(again.words, ['earlier words']);
    });

    test('keeps the backup codes for a server without the authenticator', () {
      final half = _begun.withStatus(
        'a',
        ReplacementStatus.done,
        enrolled: false,
      );
      final ended = half.withStatus('b', ReplacementStatus.done);
      expect(ended.isFinished, isTrue);
      expect(ended.isUnenrolledOn('a'), isTrue);
      expect(ended.isUnenrolledOn('b'), isFalse);
      expect(ended.backupCodes, ['one', 'two']);
      expect(ended.words, isEmpty);
      expect(ended.oldRoot, isNull);
      expect(ended.oldAuthenticator, isNull);

      final enrolled = ended.withEnrolled('a');
      expect(enrolled.unenrolled, isEmpty);
      expect(enrolled.backupCodes, isEmpty);

      // Written down and read back, and from a journal without the field.
      final read = IdentityReplacement.decode(ended.encode());
      expect(read.unenrolled, {'a'});
      expect(read.backupCodes, ['one', 'two']);
      expect(IdentityReplacement.decode(_begun.encode()).unenrolled, isEmpty);
      final older = jsonDecode(ended.encode()) as Map<String, dynamic>
        ..remove('unenrolled');
      expect(IdentityReplacement.decode(jsonEncode(older)).unenrolled, isEmpty);

      // A server taken off the device takes its entry, and the codes.
      final removed = ended.without('a');
      expect(removed.unenrolled, isEmpty);
      expect(removed.backupCodes, isEmpty);
    });

    test('taking the last server left off the device ends it', () {
      final left = _begun.withStatus('a', ReplacementStatus.done).without('b');
      expect(left.isFinished, isTrue);
      expect(left.words, isEmpty);
    });
  });

  group('the app closing', () {
    test(
      'before the new identity was stored leaves it stored next time',
      () async {
        const store = IdentityStore();
        await store.write(
          ClientIdentity(root: _filled(5), recoverySeed: _filled(7)),
        );
        await store.saveReplacement(_begun.encode());

        final container = await _container();
        final identity = await container.read(identityProvider.future);
        expect(identity!.root, _next.root);
        expect((await store.read())!.root, _next.root);
        final resumed = await container
            .read(identityReplacementProvider.notifier)
            .pendingOn('a');
        expect(resumed!.words, ['old words']);
      },
    );

    test('later does not undo what changed since', () async {
      const store = IdentityStore();
      final since = _next.copyWith(authenticatorSecret: _filled(9));
      await store.write(since);
      await store.saveReplacement(_begun.encode());

      final container = await _container();
      final identity = await container.read(identityProvider.future);
      expect(identity!.authenticatorSecret, _filled(9));
    });
  });

  test(
    'being paired again drops a replacement this device had begun',
    () async {
      const store = IdentityStore();
      await store.write(_next);
      await store.saveReplacement(_begun.encode());
      final container = await _container();
      expect(
        await container.read(identityReplacementProvider.future),
        isNotNull,
      );

      await container
          .read(identityProvider.notifier)
          .adopt(ClientIdentity(root: _filled(8), recoverySeed: _filled(8)));
      expect(await container.read(identityReplacementProvider.future), isNull);
      container.invalidate(identityProvider);
      expect((await container.read(identityProvider.future))!.root, _filled(8));
    },
  );

  test('a replacement is dismissed only once it has ended', () async {
    const store = IdentityStore();
    await store.write(_next);
    await store.saveReplacement(_begun.encode());
    final container = await _container();
    final controller = container.read(identityReplacementProvider.notifier);

    await controller.dismiss();
    expect(await store.replacement(), isNotNull);
    await controller.record('a', ReplacementStatus.done);
    await controller.record('b', ReplacementStatus.unsupported);
    await controller.dismiss();
    expect(await store.replacement(), isNull);
  });

  test(
    'a replacement is kept while a server lacks the authenticator',
    () async {
      const store = IdentityStore();
      await store.write(_next);
      await store.saveReplacement(_begun.encode());
      final container = await _container();
      final controller = container.read(identityReplacementProvider.notifier);

      await controller.record('a', ReplacementStatus.done, enrolled: false);
      await controller.record('b', ReplacementStatus.done);
      await controller.dismiss();
      expect(await store.replacement(), isNotNull);
      expect((await controller.unenrolledOn('a'))!.backupCodes, ['one', 'two']);
      expect(await controller.unenrolledOn('b'), isNull);

      await controller.enrolled('a');
      expect(await controller.unenrolledOn('a'), isNull);
      await controller.dismiss();
      expect(await store.replacement(), isNull);
    },
  );

  test('forgetting a server clears its missing authenticator', () async {
    const store = IdentityStore();
    await store.write(_next);
    await store.saveReplacement(_begun.encode());
    final container = await _container();
    final controller = container.read(identityReplacementProvider.notifier);

    await controller.record('a', ReplacementStatus.done, enrolled: false);
    await controller.record('b', ReplacementStatus.done);
    await controller.forget('a');
    expect(await controller.unenrolledOn('a'), isNull);
    await controller.dismiss();
    expect(await store.replacement(), isNull);
  });

  test('being paired again drops a missing authenticator too', () async {
    const store = IdentityStore();
    await store.write(_next);
    await store.saveReplacement(
      _begun
          .withStatus('a', ReplacementStatus.done, enrolled: false)
          .withStatus('b', ReplacementStatus.done)
          .encode(),
    );
    final container = await _container();
    await container
        .read(identityProvider.notifier)
        .adopt(ClientIdentity(root: _filled(8), recoverySeed: _filled(8)));
    expect(await store.replacement(), isNull);
  });

  test(
    'a paired device and a backup carry the recovery recipient and time',
    () {
      final paired = PairingPayload.tryFromBytes(
        PairingPayload(identity: _next, vault: const Vault()).toBytes(),
      )!;
      expect(paired.identity.recoveryRecipient, _filled(3));
      expect(paired.identity.recoveryUpdatedAtMs, 12);
      final backup = IdentityBackup.tryFromBytes(
        IdentityBackup(
          root: _filled(1),
          recoverySeed: _filled(2),
          recoveryUpdatedAtMs: 12,
          recoveryRecipient: _filled(3),
        ).toBytes(),
      )!;
      expect(backup.recoveryRecipient, _filled(3));
      expect(backup.recoveryUpdatedAtMs, 12);
      final olderBackup = IdentityBackup.tryFromBytes(
        IdentityBackup(root: _filled(1), recoverySeed: _filled(2)).toBytes(),
      )!;
      expect(olderBackup.recoveryUpdatedAtMs, 0);

      // From a build that did not know of it.
      final older = PairingPayload.tryFromBytes(
        PairingPayload(
          identity: ClientIdentity(root: _filled(1), recoverySeed: _filled(2)),
          vault: const Vault(),
        ).toBytes(),
      )!;
      expect(older.identity.recoveryRecipient, isNull);
      expect(older.identity.recoveryUpdatedAtMs, 0);
    },
  );

  testWidgets('a code is asked for only when this device cannot make one', (
    tester,
  ) async {
    Future<void> show(ClientIdentity identity) async {
      FlutterSecureStorage.setMockInitialValues({});
      await const IdentityStore().write(identity);
      final container = await _container();
      await container.read(identityProvider.future);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          key: UniqueKey(),
          container: container,
          child: const MaterialApp(home: ReplaceIdentityScreen()),
        ),
      );
      await tester.pump();
    }

    final code = find.text('Backup code or authenticator code');
    await show(_next);
    expect(find.text('Current recovery words'), findsOneWidget);
    expect(code, findsNothing);

    await show(ClientIdentity(root: _filled(1), recoverySeed: _filled(2)));
    expect(code, findsOneWidget);
  });

  testWidgets('with no server on this device it says so before anything '
      'else', (tester) async {
    Future<void> show({required bool listed}) async {
      FlutterSecureStorage.setMockInitialValues({});
      await const IdentityStore().write(_next);
      final container = await _container();
      await container.read(identityProvider.future);
      if (listed) {
        container
            .read(serversControllerProvider.notifier)
            .add(
              const ServerProfile(
                id: 'a',
                host: 'one.example',
                port: 5001,
                displayName: 'Home',
              ),
            );
      }
      await tester.pumpWidget(
        UncontrolledProviderScope(
          key: UniqueKey(),
          container: container,
          child: const MaterialApp(home: ReplaceIdentityScreen()),
        ),
      );
      await tester.pump();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
    }

    final refusal = find.text(
      'There is no server on this device, so there is nowhere to replace your '
      'identity. Add your servers back first.',
    );
    await show(listed: false);
    expect(refusal, findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing, reason: 'no new words yet');

    await show(listed: true);
    expect(refusal, findsNothing);
    expect(find.text('Enter all 24 words.'), findsOneWidget);
  });

  testWidgets('it names each server left on the old identity once', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    await const IdentityStore().write(_next);
    final container = await _container();
    await container.read(identityProvider.future);
    VaultServer entry(String host, {bool removed = false}) => VaultServer(
      host: host,
      port: 5001,
      displayName: host == 'gone.example' ? 'Old club' : host,
      fingerprint: 'AB',
      identityKey: _filled(7),
      updatedAtMs: 1,
      accountId: host,
      removed: removed,
    );
    // Removed everywhere, removed and also hidden here, and still listed.
    await container
        .read(appPrefsProvider)
        .setIdentityVaultJson(
          const Vault()
              .withServer(entry('gone.example', removed: true))
              .withServer(entry('both.example', removed: true))
              .withServer(entry('here.example', removed: true))
              .toJson(),
        );
    await container.read(appPrefsProvider).setHiddenServers({
      'hidden.example:5001',
      'both.example:5001',
    });
    container
        .read(serversControllerProvider.notifier)
        .add(
          const ServerProfile(
            id: 'here.example',
            host: 'here.example',
            port: 5001,
            displayName: 'Here',
          ),
        );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: ReplaceIdentityScreen()),
      ),
    );
    await tester.pump();

    expect(
      find.text(
        'Not on this device: both.example:5001, hidden.example:5001, '
        'Old club (gone.example:5001). Your account there would keep the old '
        'identity, and whoever has the stolen device could still use it. If '
        'you still use one, add the server back before you go on.',
      ),
      findsOneWidget,
    );
  });

  test('each way it can stand on a server says what to do', () {
    String say(ReplacementStatus status, [String? code]) =>
        ReplacementProgress.describe(
          status,
          code == null ? null : ApiException(0, code, 'the reason'),
        );
    expect(say(ReplacementStatus.done), contains('shut out'));
    expect(say(ReplacementStatus.unsupported), contains('I lost a device'));
    expect(say(ReplacementStatus.refused), contains('claim code'));
    expect(say(ReplacementStatus.pending), contains('Waiting'));
    expect(
      say(ReplacementStatus.pending, 'authenticator_required'),
      contains('old backup code'),
    );
    expect(say(ReplacementStatus.pending, 'banned'), contains('the reason'));
  });
}
