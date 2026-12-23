// What a device does with the vault it hears: the first run after an
// update, what it asks before it erases, and the settings that follow.
// The device and its network are `SyncHarness`'s (test/support/sync_harness.dart).

import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/core/crypto/crypto_engine.dart';
import 'package:raindrop_client/core/crypto/identity_crypto.dart';
import 'package:raindrop_client/core/models/server_profile.dart';
import 'package:raindrop_client/core/storage/identity_store.dart';
import 'package:raindrop_client/core/theme/app_colors.dart';
import 'package:raindrop_client/core/theme/theme_controller.dart';
import 'package:raindrop_client/core/theme/theme_definition.dart';
import 'package:raindrop_client/features/chat/controllers/message_janitor.dart';
import 'package:raindrop_client/features/identity/controllers/device_sync.dart';
import 'package:raindrop_client/features/identity/controllers/identity_controller.dart';
import 'package:raindrop_client/features/identity/controllers/identity_replacement.dart';
import 'package:raindrop_client/features/identity/controllers/vault_follower.dart';
import 'package:raindrop_client/features/identity/controllers/vault_questions.dart';
import 'package:raindrop_client/features/identity/controllers/vault_sync.dart';
import 'package:raindrop_client/features/identity/models/identity_backup.dart';
import 'package:raindrop_client/features/identity/models/vault.dart';
import 'package:raindrop_client/features/servers/controllers/server_removal.dart';
import 'package:raindrop_client/features/servers/controllers/servers_controller.dart';
import 'package:raindrop_client/features/servers/controllers/session_controller.dart';
import 'package:raindrop_client/features/voice/controllers/member_media_controller.dart';

import '../../support/crypto_library.dart';
import '../../support/sync_harness.dart';

void main() {
  final h = SyncHarness()..register();

  group('the first run after the update', () {
    VaultController vault() => h.container.read(vaultProvider.notifier);
    VaultSetting? setting(String name) =>
        h.container.read(vaultProvider).settings[name];

    /// Starts the follower with what the device had before the update.
    Future<void> starts({int? keeping}) async {
      await h.inUse();
      await h.prefs.setActiveThemeId('dark');
      await h.container.read(keepMessagesProvider.notifier).set(keeping);
      h.container.read(vaultFollowerProvider);
      await until(() => setting('theme.active') != null);
    }

    Future<void> hears(Vault other) async {
      await vault().takeFromDevice(other.toBytes(), root: h.root);
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }

    Vault keepFrom(int days, int at) =>
        const Vault().withSetting('chat.keep_days', VaultSetting(days, at));

    test('records no keep time, while the theme is recorded', () async {
      await starts(keeping: 30);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(setting('theme.active')!.updatedAtMs, VaultSetting.unknownTime);
      expect(setting('chat.keep_days'), isNull);
    }, skip: needsCryptoLibrary);

    test('a device that keeps for ever does not take 30 from time 1', () async {
      await starts();
      await hears(keepFrom(30, VaultSetting.unknownTime));
      expect(h.container.read(keepMessagesProvider), isNull);
      expect(h.prefs.keepMessagesDays, isNull);
    }, skip: needsCryptoLibrary);

    test('two devices with 365 and 90 keep their own', () async {
      await starts(keeping: 365);
      await hears(keepFrom(90, VaultSetting.unknownTime));
      expect(h.container.read(keepMessagesProvider), 365);
    }, skip: needsCryptoLibrary);

    test('a choice made afterwards is asked about on a device on for '
        'ever', () async {
      await starts();
      await hears(keepFrom(60, DateTime.now().millisecondsSinceEpoch));
      expect(h.container.read(keepMessagesProvider), isNull);
      expect(await h.asked(), ['keep 60 days']);
      await h.answers(yes: true);
      expect(h.container.read(keepMessagesProvider), 60);
      expect(h.prefs.keepMessagesDays, 60);
    }, skip: needsCryptoLibrary);

    test('a choice made afterwards beats an old value kept here, once the '
        'person says so', () async {
      await starts(keeping: 365);
      final at = DateTime.now().millisecondsSinceEpoch;
      await hears(keepFrom(60, at));
      expect(h.container.read(keepMessagesProvider), 365);
      await h.answers(yes: true);
      expect(h.container.read(keepMessagesProvider), 60);
      expect(await h.asked(), isEmpty);
      // Following it is not a change of the person's: with a newer time, the
      // devices that said no would ask again.
      await Future<void>.delayed(const Duration(milliseconds: 1300));
      expect(setting('chat.keep_days')!.value, 60);
      expect(setting('chat.keep_days')!.updatedAtMs, at);
    }, skip: needsCryptoLibrary);

    test('a choice made here afterwards is recorded to travel', () async {
      await starts(keeping: 365);
      await h.container.read(keepMessagesProvider.notifier).set(90);
      await until(() => setting('chat.keep_days') != null);
      expect(setting('chat.keep_days')!.value, 90);
      expect(setting('chat.keep_days')!.updatedAtMs, greaterThan(1));
    }, skip: needsCryptoLibrary);
  });

  group('the vault while it waits', () {
    VaultController vault() => h.container.read(vaultProvider.notifier);

    test(
      'keeps a setting and a removal recorded while current() waits',
      () async {
        vault().addedHere(
          const ServerProfile(
            id: testAccount,
            host: 'one.example',
            port: 5001,
            displayName: 'Home',
          ),
          fingerprint: 'AA',
          identityKey: Uint8List(65),
        );
        // Nothing is read from the keystore for the server now, so the
        // installation's id is what current() waits for.
        final hold = h.keystore.hold('read', 'client.install_id');
        final pending = vault().current();
        await hold.reached;
        vault().recordSettings({'chat.keep_days': 90});
        expect(
          await vault().markServerRemoved(
            'one.example:5001',
            accountId: testAccount,
          ),
          isTrue,
        );
        hold.release();
        await pending;

        final now = h.container.read(vaultProvider);
        expect(now.settings['chat.keep_days']?.value, 90);
        expect(now.servers['one.example:5001']?.removed, isTrue);
      },
      skip: needsCryptoLibrary,
    );
  });

  group('the vault', () {
    setUp(() {
      if (needsCryptoLibrary != null) return;
      h.container.read(vaultFollowerProvider);
    });

    VaultController vault() => h.container.read(vaultProvider.notifier);
    VaultSetting? setting(String name) =>
        h.container.read(vaultProvider).settings[name];

    Future<void> hears(Vault other) async {
      await vault().takeFromDevice(other.toBytes(), root: h.root);
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }

    test('records what the person changes here, once it settles', () async {
      // Let the first run finish: what is chosen before it is from before.
      await Future<void>.delayed(const Duration(milliseconds: 200));
      final members = h.container.read(memberAudioProvider.notifier);
      for (final volume in [0.9, 0.7, 0.5]) {
        members.setVolume(testAccount, 'bob', volume);
      }
      await h.container.read(keepMessagesProvider.notifier).set(90);
      await until(() => setting('chat.keep_days') != null);
      expect(setting('chat.keep_days')!.value, 90);
      expect(
        (setting('member.$testAccount/bob')!.value! as Map)['volume'],
        0.5,
      );

      // Back to how it was is a change too.
      members.setVolume(testAccount, 'bob', 1);
      await until(() => setting('member.$testAccount/bob')!.value == null);
    }, skip: needsCryptoLibrary);

    test(
      'makes this device as another one is, and leaves it at that',
      () async {
        await h.inUse();
        final at = DateTime.now().millisecondsSinceEpoch;
        await hears(
          const Vault()
              .withSetting('theme.active', VaultSetting('dark', at))
              .withSetting('chat.keep_days', VaultSetting(30, at))
              .withSetting(
                'member.$testAccount/bob',
                VaultSetting(const {'muted': true}, at),
              )
              .withSetting('from.the.future', VaultSetting(const ['x'], at)),
        );
        expect(h.container.read(activeThemeIdProvider), 'dark');
        expect(h.prefs.activeThemeId, 'dark');
        // Keeping less erases messages, so that alone is asked first.
        expect(h.container.read(keepMessagesProvider), isNull);
        expect(await h.asked(), ['keep 30 days']);
        expect(
          h.container.read(memberAudioProvider)['$testAccount/bob']!.muted,
          isTrue,
        );
        await Future<void>.delayed(const Duration(milliseconds: 1300));
        expect(setting('theme.active')!.updatedAtMs, at);
        expect(setting('member.$testAccount/bob')!.updatedAtMs, at);
        expect(setting('from.the.future')!.value, ['x']);

        // The newer change stands.
        await hears(
          const Vault().withSetting(
            'theme.active',
            VaultSetting('light', at - 5),
          ),
        );
        expect(h.container.read(activeThemeIdProvider), 'dark');
      },
      skip: needsCryptoLibrary,
    );

    group('a theme from the vault', () {
      final at = DateTime.now().millisecondsSinceEpoch;

      AppThemeDefinition theme(
        String id, {
        String name = 'Ocean',
        Brightness brightness = Brightness.dark,
      }) => AppThemeDefinition(
        id: id,
        name: name,
        brightness: brightness,
        seedColor: const Color(0xFF2A6F97),
        surfaces: const AppSurfaces(
          rail: Color(0xFF15222C),
          sidebar: Color(0xFF1C2E3A),
          chat: Color(0xFF0F1A22),
          raised: Color(0xFF243B4A),
          onlineIndicator: Color(0xFF5BD68A),
          attention: Color(0xFFFFB347),
        ),
      );

      List<AppThemeDefinition> catalog() =>
          h.container.read(themeCatalogProvider);

      /// The shipped themes, as a device has them, followed from the start.
      Future<void> withShipped() async {
        h.shipped = [
          theme(
            'light',
            name: 'Light',
            brightness: Brightness.light,
          ).copyWith(isBuiltIn: true),
          theme('dark', name: 'Dark').copyWith(isBuiltIn: true),
        ];
        await h.restarts();
      }

      test('a setting for a shipped id is ignored, whatever it says', () async {
        await withShipped();
        await hears(
          Vault()
              .withSetting(
                'theme.custom.light',
                VaultSetting(theme('light', name: 'Hacked').toJson(), at),
              )
              .withSetting('theme.custom.dark', VaultSetting(null, at)),
        );
        final light = catalog().singleWhere((t) => t.id == 'light');
        expect(light.name, 'Light');
        expect(light.isBuiltIn, isTrue);
        final dark = catalog().singleWhere((t) => t.id == 'dark');
        expect(dark.isBuiltIn, isTrue);
        expect(catalog().map((t) => t.id), ['light', 'dark']);
        expect(h.prefs.customThemesJson, isEmpty);
      }, skip: needsCryptoLibrary);

      test('a theme that names another id is ignored', () async {
        await hears(
          Vault().withSetting(
            'theme.custom.abc',
            VaultSetting(theme('xyz').toJson(), at),
          ),
        );
        expect(catalog().map((t) => t.id), isNot(contains('abc')));
        expect(catalog().map((t) => t.id), isNot(contains('xyz')));
        expect(h.prefs.customThemesJson, isEmpty);
      }, skip: needsCryptoLibrary);

      test(
        'a person\'s own theme comes in, and goes when deleted there',
        () async {
          await hears(
            Vault().withSetting(
              'theme.custom.abc',
              VaultSetting(theme('abc', name: 'Ocean').toJson(), at),
            ),
          );
          final came = catalog().singleWhere((t) => t.id == 'abc');
          expect(came.name, 'Ocean');
          expect(came.isBuiltIn, isFalse);

          await hears(
            Vault().withSetting(
              'theme.custom.abc',
              VaultSetting(null, at + 1000),
            ),
          );
          expect(catalog().map((t) => t.id), isNot(contains('abc')));
        },
        skip: needsCryptoLibrary,
      );
    });

    group('at pairing', () {
      final at = DateTime.now().millisecondsSinceEpoch - 5000;
      Vault payload() =>
          const Vault().withSetting('chat.keep_days', VaultSetting(30, at));

      test('a device with no server takes "Keep messages for" without a '
          'question', () async {
        h.storesAreHere();
        await h.container
            .read(serversControllerProvider.notifier)
            .remove(testAccount, hide: false);
        await Future<void>.delayed(const Duration(milliseconds: 200));

        await takeKeepDaysUnasked(h.container.read, payload());
        expect(h.container.read(keepMessagesProvider), 30);
        expect(h.prefs.keepMessagesDays, 30);

        // The vault arrives afterwards, as with the servers of the payload.
        await hears(payload());
        expect(await h.asked(), isEmpty);
        await Future<void>.delayed(const Duration(milliseconds: 1300));
        expect(setting('chat.keep_days')!.updatedAtMs, at, reason: 'not new');
        expect(h.container.read(keepMessagesProvider), 30);
      }, skip: needsCryptoLibrary);

      test('a device that holds messages is asked', () async {
        await h.inUse();
        await Future<void>.delayed(const Duration(milliseconds: 200));
        await takeKeepDaysUnasked(h.container.read, payload());
        expect(h.container.read(keepMessagesProvider), isNull);
        await hears(payload());
        expect(await h.asked(), ['keep 30 days']);
        expect(h.container.read(keepMessagesProvider), isNull);
      }, skip: needsCryptoLibrary);

      test('a device with servers but no messages yet takes it without a '
          'question', () async {
        await Future<void>.delayed(const Duration(milliseconds: 200));
        await takeKeepDaysUnasked(h.container.read, payload());
        expect(h.container.read(keepMessagesProvider), 30);
        await hears(payload());
        expect(await h.asked(), isEmpty);
        await Future<void>.delayed(const Duration(milliseconds: 1300));
        expect(setting('chat.keep_days')!.updatedAtMs, at, reason: 'not new');
      }, skip: needsCryptoLibrary);

      test('what nobody chose, or is out of range, is not taken', () async {
        h.storesAreHere();
        await h.container
            .read(serversControllerProvider.notifier)
            .remove(testAccount, hide: false);
        for (final (days, time) in [
          (30, VaultSetting.unknownTime),
          (1, at),
          (100000, at),
        ]) {
          await takeKeepDaysUnasked(
            h.container.read,
            const Vault().withSetting(
              'chat.keep_days',
              VaultSetting(days, time),
            ),
          );
          expect(
            h.container.read(keepMessagesProvider),
            isNull,
            reason: '$days',
          );
        }
      }, skip: needsCryptoLibrary);
    });

    VaultDevice removedAt(int at, [String id = 'laptop']) => VaultDevice(
      installId: id,
      name: 'Laptop',
      platform: 'macos',
      updatedAtMs: at,
      removed: true,
    );

    test('a removal heard cancels the tickets given out before it', () async {
      await h.say(h.store, 'm', 1);
      await h.paired();
      // Whatever was paired but has not connected is no peer here. The
      // time is far ahead of this clock, as another device's may be.
      final far = DateTime.now().add(const Duration(days: 1));
      await hears(
        const Vault().withDevice(
          removedAt(far.millisecondsSinceEpoch, 'phone'),
        ),
      );
      h.sync().startSearching();
      await until(() => h.network.port != null);
      final refused = await h.laptopConnects();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(refused.messages, 0);
      expect(h.container.read(deviceSyncProvider).approved, isEmpty);
    }, skip: needsCryptoLibrary);

    test('a ticket given out after a removal heard works', () async {
      await h.say(h.store, 'm', 1);
      await h.paired();
      await hears(
        const Vault().withDevice(
          removedAt(DateTime.now().millisecondsSinceEpoch),
        ),
      );
      h.sync().startSearching();
      await until(() => h.network.port != null);
      final refused = await h.laptopConnects();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(refused.messages, 0);
      await refused.close();

      // Paired again, and an unrelated change of the vault is no reason to
      // cancel it once more for the same removal.
      await Future<void>.delayed(const Duration(milliseconds: 5));
      h.laptop.ticketToShow = (await h.sync().invite())!.ticket;
      await hears(
        Vault().withSetting(
          'chat.keep_days',
          VaultSetting(30, DateTime.now().millisecondsSinceEpoch),
        ),
      );
      await h.laptopConnects();
      await until(
        () =>
            h.container.read(deviceSyncProvider).approved.containsKey('laptop'),
        'the new ticket to work',
      );
    }, skip: needsCryptoLibrary);

    test('what this device writes over an entry timed ahead is newer', () async {
      final ahead = DateTime.now().millisecondsSinceEpoch + 23 * 60 * 60 * 1000;
      final own = await h.container.read(installIdProvider.future);
      VaultDevice entry(String id) => VaultDevice(
        installId: id,
        name: 'Not its name',
        platform: 'macos',
        updatedAtMs: ahead,
      );
      final forged = const Vault()
          .withDevice(entry(own))
          .withDevice(entry('laptop'))
          .withServer(
            VaultServer(
              host: 'two.example',
              port: 5001,
              displayName: 'Two',
              fingerprint: 'AA',
              identityKey: Uint8List(65),
              updatedAtMs: ahead,
            ),
          );
      await hears(forged);
      // Its own name, a device the person removes, and an account written down.
      await vault().current();
      await vault().markRemoved('laptop');
      final complete = await vault().withAccountIds(forged, h.root);
      expect(complete.servers.values.single.updatedAtMs, ahead + 1);
      await hears(forged);
      final devices = h.container.read(vaultProvider).devices;
      expect(devices[own]!.name, isNot('Not its name'));
      expect(devices[own]!.updatedAtMs, ahead + 1);
      expect(devices['laptop']!.removed, isTrue);
    }, skip: needsCryptoLibrary);

    test('a server removed at a time nobody has can be added again', () async {
      final known = (await vault().current()).servers.values.single;
      // The thief's, kept by this device since before times were held.
      await h.prefs.setIdentityVaultJson(
        const Vault()
            .withServer(
              known.copyWith(removed: true, updatedAtMs: 9223372036854775807),
            )
            .toJson(),
      );
      await h.restarts();
      expect(await h.asked(), isEmpty, reason: 'that removal is nobody\'s');
      vault().addedHere(
        h.container.read(serversControllerProvider).single,
        fingerprint: 'AA',
        identityKey: Uint8List(65),
      );
      await hears(
        const Vault().withServer(
          known.copyWith(removed: true, updatedAtMs: 9223372036854775807),
        ),
      );
      final entry = h.container.read(vaultProvider).servers.values.single;
      expect(entry.removed, isFalse);
      expect(
        entry.updatedAtMs,
        closeTo(DateTime.now().millisecondsSinceEpoch, 60000),
      );
    }, skip: needsCryptoLibrary);

    test('takes off what was removed from all devices once the person says '
        'so here', () async {
      h.storesAreHere();
      Sessions.forgotten.clear();
      await vault().current();
      final known = h.container.read(vaultProvider).servers.values.single;
      await hears(
        const Vault().withServer(
          known.copyWith(removed: true, updatedAtMs: known.updatedAtMs + 5),
        ),
      );
      // Nothing is erased before the answer.
      expect(await h.asked(), ['remove Home']);
      expect(h.container.read(serversControllerProvider), hasLength(1));
      expect(h.keystore.values, contains('server.$testAccount.identity'));
      expect(Sessions.forgotten, isEmpty);

      await h.answers(yes: true);
      expect(h.container.read(serversControllerProvider), isEmpty);
      expect(
        h.keystore.values,
        isNot(contains('server.$testAccount.identity')),
      );
      expect(Sessions.forgotten, [testAccount]);
      expect(await h.asked(), isEmpty);
      // Nothing brings it back, and it is not hidden for good either.
      await vault().current();
      expect(h.container.read(vaultProvider).activeServers, isEmpty);
      expect(h.prefs.hiddenServers, isEmpty);

      // The person adds it again: it is back for the other devices too.
      const profile = ServerProfile(
        id: testAccount,
        host: 'one.example',
        port: 5001,
        displayName: 'Home',
      );
      vault().addedHere(profile, fingerprint: 'AA', identityKey: Uint8List(65));
      h.container.read(serversControllerProvider.notifier).add(profile);
      expect(h.container.read(vaultProvider).activeServers.length, 1);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(h.container.read(serversControllerProvider), hasLength(1));
    }, skip: needsCryptoLibrary);

    test('removing from all devices is what the others are told', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (_) async => h.dir.path,
          );
      Sessions.forgotten.clear();
      await vault().current();
      final server = h.container.read(serversControllerProvider).single;
      // As from the server's own row, which is gone once the server is.
      T fromItsRow<T>(ProviderListenable<T> provider) =>
          h.container.read(serversControllerProvider).isEmpty
          ? throw StateError('the row is gone')
          : h.container.read(provider);
      final leaving = Sessions.leaving = Completer();
      final removing = removeServer(
        fromItsRow,
        server,
        ServerRemoval.everywhere,
      );
      await until(() => Sessions.forgotten.isNotEmpty);
      expect(h.container.read(vaultProvider).activeServers, isEmpty);
      expect(h.container.read(serversControllerProvider), hasLength(1));
      expect(await h.asked(), isEmpty, reason: 'it is being removed here');
      leaving.complete();
      await removing;
      expect(h.container.read(serversControllerProvider), isEmpty);
      expect(await h.asked(), isEmpty);
      final told = Vault.tryFromBytes(
        (await vault().forDevice(root: h.root))!,
      )!;
      expect(told.servers.values.single.removed, isTrue);
      expect(h.prefs.hiddenServers, isEmpty);
    }, skip: needsCryptoLibrary);

    group('removing the server there is, from all devices', () {
      final serverKey = Uint8List(65);
      const key = 'one.example:5001';
      late VaultApi api;

      setUp(() async {
        if (needsCryptoLibrary != null) return;
        h.storesAreHere();
        Sessions.forgotten.clear();
        h.rigged = OwnDevice(
          DeviceKeys(
            userId: testAccount,
            deviceId: 'd0000000-0000-4000-8000-0000000000d1',
            userIdentityKey: await IdentityCrypto.identityKey(
              h.root,
              serverKey,
            ),
            deviceSignatureKey: Uint8List(32),
            certificate: Uint8List(0),
          ),
        );
        api = VaultApi();
        await vault().current();
      });

      ServerProfile home() =>
          h.container.read(serversControllerProvider).single;

      /// The app has signed in by the time anyone removes a server.
      Future<void> opens(ServerProfile profile, VaultApi api) async {
        Sessions.open[profile.id] = OpenSession(profile, api);
        await h.container.read(serverSessionProvider(profile.id).future);
      }

      Future<Vault> written(int index) async => Vault.tryFromBytes(
        await IdentityCrypto.openVault(
          root: h.root,
          serverKey: serverKey,
          blob: api.puts[index],
        ),
      )!;

      test('writes it to that server before signing out of it', () async {
        await opens(home(), api);
        var untold = 0;
        await removeServer(
          h.container.read,
          home(),
          ServerRemoval.everywhere,
          onNotTold: () => untold++,
        );
        expect(api.puts, hasLength(1));
        expect(api.leftAtPut, [0], reason: 'not signed out of it yet');
        expect(Sessions.forgotten, [testAccount]);
        expect((await written(0)).servers[key]!.removed, isTrue);
        expect(h.container.read(vaultProvider).servers[key]!.removed, isTrue);
        expect(untold, 0);
      }, skip: needsCryptoLibrary);

      test('is not undone by what the server holds', () async {
        // Its copy is older, and still has the server.
        final old = h.container.read(vaultProvider);
        final entry = old.servers[key]!;
        final before = old.withServer(
          entry.copyWith(updatedAtMs: entry.updatedAtMs - 1000),
        );
        api.held = (
          lookupId: 'old',
          vault: await IdentityCrypto.sealVault(
            root: h.root,
            serverKey: serverKey,
            plaintext: before.toBytes(),
          ),
        );
        await opens(home(), api);
        await removeServer(h.container.read, home(), ServerRemoval.everywhere);
        expect((await written(0)).servers[key]!.removed, isTrue);
        expect(h.container.read(vaultProvider).servers[key]!.removed, isTrue);
        // And it is not taken on again.
        expect(h.container.read(serversControllerProvider), isEmpty);
        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect(h.container.read(serversControllerProvider), isEmpty);
      }, skip: needsCryptoLibrary);

      test('does not wait longer than it is given for a server that does not '
          'answer', () async {
        api.silent = Completer();
        await opens(home(), api);
        var untold = 0;
        final watch = Stopwatch()..start();
        await removeServer(
          h.container.read,
          home(),
          ServerRemoval.everywhere,
          tellFor: const Duration(milliseconds: 200),
          onNotTold: () => untold++,
        );
        expect(watch.elapsedMilliseconds, lessThan(3000));
        expect(Sessions.forgotten, [testAccount]);
        expect(h.container.read(serversControllerProvider), isEmpty);
        expect(h.container.read(vaultProvider).servers[key]!.removed, isTrue);
        expect(untold, 1, reason: 'nobody could be told');
        api.silent!.complete();
        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect(h.container.read(serversControllerProvider), isEmpty);
      }, skip: needsCryptoLibrary);

      test('says so when no server is open, for all devices only', () async {
        var untold = 0;
        await removeServer(
          h.container.read,
          home(),
          ServerRemoval.everywhere,
          onNotTold: () => untold++,
        );
        expect(untold, 1);
        expect(api.puts, isEmpty);
      }, skip: needsCryptoLibrary);

      test('does not say so for this device only', () async {
        var untold = 0;
        await removeServer(
          h.container.read,
          home(),
          ServerRemoval.here,
          onNotTold: () => untold++,
        );
        expect(untold, 0);
      }, skip: needsCryptoLibrary);

      test('does not say so while another server is open', () async {
        const other = ServerProfile(
          id: 'a11ce000-0000-4000-8000-000000000002',
          host: 'two.example',
          port: 5001,
          displayName: 'Work',
        );
        h.container.read(serversControllerProvider.notifier).add(other);
        await opens(other, VaultApi());
        var untold = 0;
        await removeServer(
          h.container.read,
          h.container.read(serversControllerProvider).first,
          ServerRemoval.everywhere,
          onNotTold: () => untold++,
        );
        expect(untold, 0);
      }, skip: needsCryptoLibrary);
    });

    group('a server reinstalled at the same address', () {
      const fresh = 'a11ce000-0000-4000-8000-0000000000f2';
      const key = 'one.example:5001';

      /// The entry for [accountId] (or none), as another device wrote it.
      VaultServer entry({String? accountId, bool removed = false}) =>
          VaultServer(
            host: 'one.example',
            port: 5001,
            displayName: 'Home',
            fingerprint: 'AA',
            identityKey: Uint8List(65),
            updatedAtMs: DateTime.now().millisecondsSinceEpoch + 60000,
            accountId: accountId,
            removed: removed,
          );

      ServerProfile profileOf(String id) => ServerProfile(
        id: id,
        host: 'one.example',
        port: 5001,
        displayName: 'Home',
      );

      /// The reinstalled server's account is listed too; unless [added] is
      /// false, the person added it here last, so the vault names it.
      Future<void> listsFresh({bool added = true}) async {
        h.keystore.values['server.$fresh.fingerprint'] = 'BB';
        h.keystore.values['server.$fresh.identity'] = base64.encode(
          filled(2, 65),
        );
        h.container
            .read(serversControllerProvider.notifier)
            .add(
              const ServerProfile(
                id: fresh,
                host: 'one.example',
                port: 5001,
                displayName: 'Home',
              ),
            );
        await vault().current();
        if (added) {
          vault().addedHere(
            profileOf(fresh),
            fingerprint: 'BB',
            identityKey: filled(2, 65),
          );
        }
      }

      test('removing the old one everywhere leaves the live one', () async {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              const MethodChannel('plugins.flutter.io/path_provider'),
              (_) async => h.dir.path,
            );
        await listsFresh();
        expect(h.container.read(vaultProvider).servers[key]!.accountId, fresh);
        final old = h.container.read(serversControllerProvider).first;
        expect(old.id, testAccount);
        await removeServer(h.container.read, old, ServerRemoval.everywhere);

        final named = h.container.read(vaultProvider).servers[key]!;
        expect(named.removed, isFalse);
        expect(named.accountId, fresh);
        expect(h.container.read(serversControllerProvider).map((s) => s.id), [
          fresh,
        ]);
        expect(h.keystore.values['server.$fresh.fingerprint'], 'BB');
        expect(
          h.keystore.values,
          isNot(contains('server.$testAccount.identity')),
        );
        expect(h.prefs.hiddenServers, isEmpty);
        // Nor does this device take the live one off when it next follows.
        await vault().current();
        await Future<void>.delayed(const Duration(milliseconds: 200));
        expect(h.container.read(serversControllerProvider), hasLength(1));
        expect(await h.asked(), isEmpty);
      }, skip: needsCryptoLibrary);

      test('two accounts at one address leave the vault as it is', () async {
        await listsFresh(added: false);
        final first = h.container.read(vaultProvider).servers[key]!;
        await vault().current();
        await vault().current();
        expect(h.container.read(vaultProvider).servers[key]!.toJson(), {
          ...first.toJson(),
        });
        expect(
          Vault.tryFromBytes((await vault().forDevice(root: h.root))!)!
              .servers[key]!
              .updatedAtMs,
          first.updatedAtMs,
          reason: 'it is not rewritten for each account in turn',
        );
        // The other account is only on this device.
        expect(h.container.read(serversControllerProvider), hasLength(2));
      }, skip: needsCryptoLibrary);

      test('both listed again leave the vault naming the same one', () async {
        await listsFresh(added: false);
        final before = h.container.read(vaultProvider).servers[key]!;
        expect(before.accountId, testAccount);
        expect(
          await vault().markServerRemoved(key, accountId: testAccount),
          isTrue,
        );
        await vault().addListedAgain();
        final after = h.container.read(vaultProvider).servers[key]!;
        expect(after.accountId, testAccount);
        expect(after.fingerprint, 'AA');
        expect(after.removed, isFalse);
      }, skip: needsCryptoLibrary);

      test('two devices that each hold both settle on one entry', () async {
        await listsFresh(added: false);
        final mine = h.container.read(vaultProvider).servers[key]!;
        expect(mine.accountId, testAccount);
        // The other device added the other account last.
        await hears(
          const Vault().withServer(
            entry(accountId: fresh).copyWith(updatedAtMs: mine.updatedAtMs + 5),
          ),
        );
        expect(h.container.read(vaultProvider).servers[key]!.accountId, fresh);
        final settled = h.container.read(vaultProvider).servers[key]!;
        for (var i = 0; i < 3; i++) {
          await vault().current();
          await hears(const Vault().withServer(settled));
        }
        final now = h.container.read(vaultProvider).servers[key]!;
        expect(now.accountId, fresh);
        expect(now.updatedAtMs, settled.updatedAtMs);
        expect(h.container.read(serversControllerProvider), hasLength(2));
      }, skip: needsCryptoLibrary);

      test('an entry of an older build is completed once', () async {
        final legacy = await IdentityCrypto.accountId(h.root, Uint8List(65));
        h.keystore.values['server.$legacy.fingerprint'] = 'AA';
        h.keystore.values['server.$legacy.identity'] = base64.encode(
          Uint8List(65),
        );
        h.container
            .read(serversControllerProvider.notifier)
            .add(profileOf(legacy));
        await hears(const Vault().withServer(entry()));
        await vault().current();
        final done = h.container.read(vaultProvider).servers[key]!;
        expect(done.accountId, legacy);
        await vault().current();
        await vault().current();
        expect(
          h.container.read(vaultProvider).servers[key]!.updatedAtMs,
          done.updatedAtMs,
        );
      }, skip: needsCryptoLibrary);

      test('a server added here stays when an older removal arrives, and is '
          'sent on', () async {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              const MethodChannel('plugins.flutter.io/path_provider'),
              (_) async => h.dir.path,
            );
        vault().addedHere(
          profileOf(testAccount),
          fingerprint: 'AA',
          identityKey: Uint8List(65),
        );
        final added = h.container.read(vaultProvider).servers[key]!;
        expect(added.removed, isFalse);
        // Made on another device before, and only heard of now.
        await hears(
          const Vault().withServer(
            entry(
              accountId: testAccount,
              removed: true,
            ).copyWith(updatedAtMs: added.updatedAtMs - 5000),
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 200));
        expect(
          h.container.read(serversControllerProvider).single.id,
          testAccount,
        );
        expect(await h.asked(), isEmpty);
        final told = Vault.tryFromBytes(
          (await vault().forDevice(root: h.root))!,
        )!;
        expect(told.servers[key]!.removed, isFalse);
        expect(told.servers[key]!.updatedAtMs, added.updatedAtMs);
      }, skip: needsCryptoLibrary);

      test('a removal made after the adding still takes it off, after '
          'asking', () async {
        h.storesAreHere();
        vault().addedHere(
          profileOf(testAccount),
          fingerprint: 'AA',
          identityKey: Uint8List(65),
        );
        final added = h.container.read(vaultProvider).servers[key]!;
        await hears(
          const Vault().withServer(
            entry(
              accountId: testAccount,
              removed: true,
            ).copyWith(updatedAtMs: added.updatedAtMs + 5),
          ),
        );
        expect(h.container.read(serversControllerProvider), hasLength(1));
        expect(await h.asked(), ['remove Home']);
        await h.answers(yes: true);
        expect(h.container.read(serversControllerProvider), isEmpty);
      }, skip: needsCryptoLibrary);

      test('adding the new account where the old one was removed puts the '
          'new one in the vault', () async {
        await listsFresh(added: false);
        expect(
          await vault().markServerRemoved(key, accountId: testAccount),
          isTrue,
        );
        vault().addedHere(
          profileOf(fresh),
          fingerprint: 'BB',
          identityKey: filled(2, 65),
        );
        final named = h.container.read(vaultProvider).servers[key]!;
        expect(named.accountId, fresh);
        expect(named.removed, isFalse);
        await vault().current();
        expect(h.container.read(vaultProvider).servers[key]!.accountId, fresh);
        expect(h.container.read(vaultProvider).activeServers, hasLength(1));
      }, skip: needsCryptoLibrary);

      test(
        'recovering from a server the vault calls removed keeps it',
        () async {
          // As the recover screen does: the server first, then the vault that
          // came with the root.
          final ident = (await const IdentityStore().read())!;
          vault().addedHere(
            profileOf(testAccount),
            fingerprint: 'AA',
            identityKey: Uint8List(65),
          );
          final added = h.container.read(vaultProvider).servers[key]!;
          await vault().adoptServers(
            const Vault().withServer(
              entry(
                accountId: testAccount,
                removed: true,
              ).copyWith(updatedAtMs: added.updatedAtMs - 1000),
            ),
            ident,
          );
          await Future<void>.delayed(const Duration(milliseconds: 200));
          expect(
            h.container.read(vaultProvider).servers[key]!.removed,
            isFalse,
          );
          expect(
            h.container.read(serversControllerProvider).single.id,
            testAccount,
          );
          expect(await h.asked(), isEmpty);
        },
        skip: needsCryptoLibrary,
      );

      test('marks only an entry of the account it is given', () async {
        await vault().current();
        expect(await vault().markServerRemoved(key, accountId: fresh), isFalse);
        expect(h.container.read(vaultProvider).servers[key]!.removed, isFalse);
        expect(
          await vault().markServerRemoved(key, accountId: testAccount),
          isTrue,
        );
        expect(h.container.read(vaultProvider).servers[key]!.removed, isTrue);
      }, skip: needsCryptoLibrary);

      test('an entry removed for another account keeps this server', () async {
        await hears(
          const Vault().withServer(entry(accountId: fresh, removed: true)),
        );
        await Future<void>.delayed(const Duration(milliseconds: 200));
        expect(
          h.container.read(serversControllerProvider).single.id,
          testAccount,
        );
        expect(await h.asked(), isEmpty);
      }, skip: needsCryptoLibrary);

      test('the same entry for this account is asked about', () async {
        h.storesAreHere();
        await hears(
          const Vault().withServer(
            entry(accountId: testAccount, removed: true),
          ),
        );
        expect(h.container.read(serversControllerProvider), hasLength(1));
        expect(await h.asked(), ['remove Home']);
        await h.answers(yes: true);
        expect(h.container.read(serversControllerProvider), isEmpty);
      }, skip: needsCryptoLibrary);

      test(
        'an entry without an account id is the server it is about',
        () async {
          h.storesAreHere();
          final legacy = await IdentityCrypto.accountId(h.root, Uint8List(65));
          h.keystore.values['server.$legacy.fingerprint'] = 'AA';
          h.keystore.values['server.$legacy.identity'] = base64.encode(
            Uint8List(65),
          );
          // Both at the address; the entry is the legacy one's, by its key.
          h.container
              .read(serversControllerProvider.notifier)
              .add(
                ServerProfile(
                  id: legacy,
                  host: 'one.example',
                  port: 5001,
                  displayName: 'Home',
                ),
              );
          await hears(const Vault().withServer(entry(removed: true)));
          expect(await h.asked(), ['remove Home']);
          await h.answers(yes: true);
          expect(
            h.container.read(serversControllerProvider).single.id,
            testAccount,
          );
        },
        skip: needsCryptoLibrary,
      );
    });

    group('a server removed on another device and kept here', () {
      const key = 'one.example:5001';
      VaultServer entry() => h.container.read(vaultProvider).servers[key]!;

      /// Another device's word on it, made [later] than the last.
      Future<void> says({bool removed = true, String? name, int later = 5}) =>
          hears(
            const Vault().withServer(
              VaultServer(
                host: 'one.example',
                port: 5001,
                displayName: name ?? 'Home',
                fingerprint: 'AA',
                identityKey: Uint8List(65),
                updatedAtMs: entry().updatedAtMs + later,
                accountId: testAccount,
                removed: removed,
              ),
            ),
          );

      setUp(() async {
        if (needsCryptoLibrary != null) return;
        h.storesAreHere();
        Sessions.forgotten.clear();
        await vault().current();
        await says();
      });

      test('is still asked about after a restart', () async {
        await h.restarts();
        expect(h.container.read(serversControllerProvider), hasLength(1));
        expect(await h.asked(), ['remove Home']);
      }, skip: needsCryptoLibrary);

      test('stays, also after a restart, and stays removed in the '
          'vault', () async {
        final before = entry().toJson();
        await h.answers(yes: false);
        expect(await h.asked(), isEmpty);
        await h.restarts();
        await vault().current();
        await hears(const Vault());
        expect(await h.asked(), isEmpty);
        expect(h.container.read(serversControllerProvider), hasLength(1));
        expect(h.keystore.values, contains('server.$testAccount.identity'));
        expect(Sessions.forgotten, isEmpty);
        // The devices it was removed from do not get it back.
        final told = Vault.tryFromBytes(
          (await vault().forDevice(root: h.root))!,
        )!;
        expect(told.servers[key]!.toJson(), before);
        expect(h.prefs.hiddenServers, isEmpty);
      }, skip: needsCryptoLibrary);

      test('is asked about again when it is removed again', () async {
        await h.answers(yes: false);
        await says(name: 'Elsewhere');
        expect(await h.asked(), ['remove Home'], reason: 'not renamed either');
        await h.answers(yes: false);
        expect(await h.asked(), isEmpty);
        expect(h.container.read(serversControllerProvider), hasLength(1));
      }, skip: needsCryptoLibrary);

      test('is like any other once it is added again elsewhere', () async {
        expect(await h.asked(), ['remove Home']);
        await says(removed: false, name: 'The garden');
        expect(await h.asked(), isEmpty);
        expect(
          h.container.read(serversControllerProvider).single.displayName,
          'The garden',
        );
      }, skip: needsCryptoLibrary);

      test('an answer to what is no question any more does nothing', () async {
        final question = (await h.container.read(vaultQuestionsProvider.future))
            .single;
        await says(removed: false);
        await answerVaultQuestion(h.container.read, question, yes: true);
        expect(h.container.read(serversControllerProvider), hasLength(1));
        expect(h.prefs.declinedRemovals, isEmpty);
      }, skip: needsCryptoLibrary);

      test('has its no forgotten once it is removed here, or added '
          'again', () async {
        await h.answers(yes: false);
        expect(h.prefs.declinedRemovals, {testAccount: entry().updatedAtMs});
        final server = h.container.read(serversControllerProvider).single;
        vault().addedHere(
          server,
          fingerprint: 'AA',
          identityKey: Uint8List(65),
        );
        expect(h.prefs.declinedRemovals, isEmpty);

        await says();
        await h.answers(yes: false);
        final removedAt = entry().updatedAtMs;
        expect(h.prefs.declinedRemovals, {testAccount: removedAt});
        await removeServer(h.container.read, server, ServerRemoval.everywhere);
        expect(h.prefs.declinedRemovals, isEmpty);
        // The other devices that kept it are asked again.
        expect(entry().removed, isTrue);
        expect(entry().updatedAtMs, greaterThan(removedAt));
      }, skip: needsCryptoLibrary);

      /// The person replaces their identity, having kept the server or not.
      for (final kept in [true, false]) {
        test('is theirs again in the vault once the identity is replaced '
            '(${kept ? 'kept' : 'not answered'})', () async {
          await h.inUse();
          await h.container.read(keepMessagesProvider.notifier).set(365);
          await hears(
            const Vault().withSetting(
              'chat.keep_days',
              VaultSetting(30, DateTime.now().millisecondsSinceEpoch + 60000),
            ),
          );
          if (kept) {
            await h.answers(yes: false);
            await h.answers(yes: false);
          }
          final removedAt = entry().updatedAtMs;
          final next = ClientIdentity(
            root: await IdentityCrypto.newRoot(),
            recoverySeed: filled(7),
          );
          await h.container
              .read(identityReplacementProvider.notifier)
              .begin(
                words: 'the old words',
                next: next,
                backupCodes: const [],
                oldRoot: h.root,
                vault: h.container.read(vaultProvider),
              );
          expect((await h.container.read(identityProvider.future))!.root, [
            ...next.root,
          ]);
          final replacement = await h.container.read(
            identityReplacementProvider.future,
          );
          expect(replacement!.servers.keys, [testAccount]);
          expect(entry().removed, isFalse);
          expect(entry().accountId, testAccount);
          expect(entry().fingerprint, 'AA');
          expect(entry().updatedAtMs, greaterThan(removedAt));
          // Nor is a device paired after this told to keep less.
          expect(setting('chat.keep_days')!.value, 365);
          expect(h.prefs.declinedRemovals, isEmpty);
          expect(h.prefs.declinedKeepDaysAt, isNull);
          expect(await h.asked(), isEmpty);
        }, skip: needsCryptoLibrary);
      }

      test('with no server left, the identity is not replaced and nothing '
          'changes', () async {
        await h.answers(yes: true);
        h.cloud.bytes = IdentityBackup(
          root: h.root,
          recoverySeed: Uint8List(32),
        ).toBytes();
        final copy = h.cloud.bytes;
        final before = h.container.read(vaultProvider).toJson();
        final replacing = h.container
            .read(identityReplacementProvider.notifier)
            .begin(
              words: 'the old words',
              next: ClientIdentity(
                root: await IdentityCrypto.newRoot(),
                recoverySeed: filled(7),
              ),
              backupCodes: const [],
              oldRoot: h.root,
              // With something in it that this device's does not have.
              vault: h.container
                  .read(vaultProvider)
                  .withSetting('from.there', const VaultSetting(1, 5)),
            );
        await expectLater(replacing, throwsA(isA<NoServerToReplaceOn>()));
        expect((await const IdentityStore().read())!.root, h.root);
        expect((await h.container.read(identityProvider.future))!.root, h.root);
        expect(await const IdentityStore().replacement(), isNull);
        expect(
          await h.container.read(identityReplacementProvider.future),
          isNull,
        );
        expect(h.cloud.bytes, same(copy));
        expect(h.container.read(vaultProvider).toJson(), before);
        expect(h.prefs.identityReplacedAt, isNull);
      }, skip: needsCryptoLibrary);
    });

    group('of another identity', () {
      const second = 'a11ce000-0000-4000-8000-000000000002';
      late Vault theirs;

      setUp(() {
        final at = DateTime.now().millisecondsSinceEpoch;
        theirs = const Vault()
            .withServer(
              VaultServer(
                host: 'two.example',
                port: 5001,
                displayName: 'Second',
                fingerprint: 'BB',
                identityKey: filled(2, 65),
                updatedAtMs: at,
                accountId: second,
              ),
            )
            .withSetting('from.there', VaultSetting(1, at))
            .withRecovery(filled(66), at + 60 * 60 * 1000);
      });

      Future<Uint8List> seed() async =>
          (await const IdentityStore().read())!.recoverySeed;

      test('is neither taken nor given', () async {
        final other = await IdentityCrypto.newRoot();
        final before = h.container.read(vaultProvider).toJson();
        expect(
          await vault().takeFromDevice(theirs.toBytes(), root: other),
          isFalse,
        );
        expect(await vault().forDevice(root: other), isNull);
        expect(h.container.read(vaultProvider).toJson(), before);
        expect(h.container.read(serversControllerProvider), hasLength(1));
        expect(await seed(), filled(0));
      }, skip: needsCryptoLibrary);

      // Before its own vault is merged with it, and before a server it brings
      // is added.
      for (final account in [testAccount, second]) {
        test('is not taken any further once this device has another, while it '
            'reads what it knows of $account', () async {
          final next = ClientIdentity(
            root: await IdentityCrypto.newRoot(),
            recoverySeed: filled(7),
          );
          final hold = h.keystore.hold('read', 'server.$account.fingerprint');
          final taking = vault().takeFromDevice(theirs.toBytes(), root: h.root);
          await hold.reached;
          await h.container.read(identityProvider.notifier).replace(next);
          final giving = vault().forDevice(root: h.root);
          hold.release();
          expect(await taking, isFalse);
          expect(await giving, isNull);
          expect(
            setting('from.there'),
            account == testAccount ? isNull : isNotNull,
          );
          expect(h.container.read(serversControllerProvider), hasLength(1));
          expect(await seed(), next.recoverySeed);
        }, skip: needsCryptoLibrary);
      }

      test('is not taken any further once told to stop', () async {
        var wanted = true;
        final hold = h.keystore.hold('read', 'server.$second.fingerprint');
        final taking = vault().takeFromDevice(
          theirs.toBytes(),
          root: h.root,
          still: () => wanted,
        );
        await hold.reached;
        wanted = false;
        hold.release();
        expect(await taking, isFalse);
        expect(h.container.read(serversControllerProvider), hasLength(1));
      }, skip: needsCryptoLibrary);
    });

    group('adopting a server while the keystore waits', () {
      const second = 'a11ce000-0000-4000-8000-000000000002';
      const other = 'a11ce000-0000-4000-8000-000000000003';
      const address = 'two.example:5001';
      late Vault theirs;

      setUp(() {
        theirs = const Vault().withServer(
          VaultServer(
            host: 'two.example',
            port: 5001,
            displayName: 'Second',
            fingerprint: 'BB',
            identityKey: filled(2, 65),
            updatedAtMs: DateTime.now().millisecondsSinceEpoch,
            accountId: second,
          ),
        );
      });

      /// Adopts [theirs], and does [meanwhile] once it waits for the keystore.
      Future<void> adoptsWhile(FutureOr<void> Function() meanwhile) async {
        final hold = h.keystore.hold('read', 'server.$second.fingerprint');
        final adopting = vault().adoptServers(
          theirs,
          (await const IdentityStore().read())!,
        );
        await hold.reached;
        await meanwhile();
        hold.release();
        await adopting;
      }

      List<String> listed() => [
        for (final s in h.container.read(serversControllerProvider)) s.id,
      ];

      test('adds a server nobody touches', () async {
        await adoptsWhile(() {});
        expect(listed(), [testAccount, second]);
        expect(h.prefs.hiddenServers, isEmpty);
      }, skip: needsCryptoLibrary);

      test('does not add one removed from all devices meanwhile', () async {
        await adoptsWhile(() async {
          expect(
            await vault().markServerRemoved(address, accountId: second),
            isTrue,
          );
        });
        expect(listed(), [testAccount]);
        expect(h.prefs.hiddenServers, isEmpty);
        expect(
          h.container.read(vaultProvider).servers[address]!.removed,
          isTrue,
        );
      }, skip: needsCryptoLibrary);

      test('does not add one hidden here meanwhile, nor unhide it', () async {
        await adoptsWhile(() => h.prefs.setHiddenServers({address}));
        expect(listed(), [testAccount]);
        expect(h.prefs.hiddenServers, {address});
      }, skip: needsCryptoLibrary);

      test('does not add one the person added by hand meanwhile', () async {
        await adoptsWhile(
          () => h.container
              .read(serversControllerProvider.notifier)
              .add(
                const ServerProfile(
                  id: other,
                  host: 'two.example',
                  port: 5001,
                  displayName: 'By hand',
                ),
              ),
        );
        expect(listed(), [testAccount, other]);
      }, skip: needsCryptoLibrary);
    });

    test('gives a server the name it has on the other device', () async {
      await vault().current();
      await hears(
        const Vault().withServer(
          VaultServer(
            host: 'one.example',
            port: 5001,
            displayName: 'The garden',
            fingerprint: 'AA',
            identityKey: Uint8List(65),
            updatedAtMs: DateTime.now().millisecondsSinceEpoch + 5,
            accountId: testAccount,
          ),
        ),
      );
      expect(
        h.container.read(serversControllerProvider).single.displayName,
        'The garden',
      );
      await vault().current();
      expect(
        h.container.read(vaultProvider).servers.values.single.displayName,
        'The garden',
        reason: 'it is not named back',
      );
    }, skip: needsCryptoLibrary);
  });
}
