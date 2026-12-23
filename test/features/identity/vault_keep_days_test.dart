// What a device does with the days Keep messages for that the vault says.
// The device and its network are `SyncHarness`'s (test/support/sync_harness.dart).

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/core/storage/app_prefs.dart';
import 'package:raindrop_client/core/theme/theme_controller.dart';
import 'package:raindrop_client/features/chat/controllers/message_janitor.dart';
import 'package:raindrop_client/features/identity/controllers/vault_follower.dart';
import 'package:raindrop_client/features/identity/controllers/vault_questions.dart';
import 'package:raindrop_client/features/identity/controllers/vault_sync.dart';
import 'package:raindrop_client/features/identity/models/vault.dart';
import 'package:raindrop_client/features/security/controllers/device_setup_controller.dart';
import 'package:raindrop_client/features/voice/controllers/member_media_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/crypto_library.dart';
import '../../support/sync_harness.dart';

void main() {
  final h = SyncHarness()..register();

  group('the days Keep messages for may be', () {
    VaultSetting? setting(String name) =>
        h.container.read(vaultProvider).settings[name];

    /// Starts the follower with the device keeping [keeping] (null for ever),
    /// holding a message unless it is [empty].
    Future<void> starts(int? keeping, {bool empty = false}) async {
      if (!empty) await h.inUse();
      await h.container.read(keepMessagesProvider.notifier).set(keeping);
      h.container.read(vaultFollowerProvider);
      // Let the first run finish: what is chosen before it is from before.
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }

    /// The vault brings [days] as another device's choice, made now.
    Future<void> hears(Object? days) async {
      final at = DateTime.now().millisecondsSinceEpoch;
      await h.container
          .read(vaultProvider.notifier)
          .takeFromDevice(
            Vault()
                .withSetting('chat.keep_days', VaultSetting(days, at))
                .toBytes(),
            root: h.root,
          );
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }

    // Out of range: fewer days erase nearly everything, more overflow the date
    // arithmetic, and a string is not a number at all.
    for (final days in <Object?>[1, 29, 36501, 9007199254740991, '1']) {
      test('a vault that brings $days leaves this device as it is', () async {
        await starts(365);
        await hears(days);
        await Future<void>.delayed(const Duration(milliseconds: 1300));
        expect(h.container.read(keepMessagesProvider), 365);
        expect(h.prefs.keepMessagesDays, 365);
        // Nor does this device's 365 go over the vault's value.
        expect(setting('chat.keep_days')!.value, days);
        expect(await h.asked(), isEmpty, reason: 'it is nothing to ask about');
      }, skip: needsCryptoLibrary);
    }

    test('a vault that brings 30 is taken, after asking', () async {
      await starts(365);
      await hears(30);
      expect(h.container.read(keepMessagesProvider), 365);
      await h.answers(yes: true);
      expect(h.container.read(keepMessagesProvider), 30);
      expect(h.prefs.keepMessagesDays, 30);
    }, skip: needsCryptoLibrary);

    test('a device that holds no messages yet takes 90 without a question, '
        'and does not make it its own choice', () async {
      await starts(null, empty: true);
      await hears(90);
      final said = setting('chat.keep_days')!;
      expect(h.container.read(keepMessagesProvider), 90);
      expect(h.prefs.keepMessagesDays, 90);
      expect(await h.asked(), isEmpty);
      // Not a newer choice of this device's: the devices that said no to it
      // would ask again.
      await Future<void>.delayed(const Duration(milliseconds: 1300));
      expect(setting('chat.keep_days')!.updatedAtMs, said.updatedAtMs);

      // Once it holds a message, a still shorter time is a question again.
      await h.inUse();
      await hears(30);
      expect(h.container.read(keepMessagesProvider), 90);
      expect(await h.asked(), ['keep 30 days']);
    }, skip: needsCryptoLibrary);

    test('a device whose store cannot be opened is asked', () async {
      final locked = ProviderContainer(
        overrides: [
          appPrefsProvider.overrideWithValue(h.prefs),
          cryptoEngineProvider.overrideWith(
            (ref, id) => throw StateError('locked'),
          ),
        ],
      );
      addTearDown(locked.dispose);
      expect(await holdsMessages(locked.read), isTrue);
      expect(await holdsMessages(h.container.read), isFalse);
      await h.inUse();
      expect(await holdsMessages(h.container.read), isTrue);
    }, skip: needsCryptoLibrary);

    // Nothing goes that would not have gone already.
    for (final days in [365, 366, 36500, null]) {
      test('a vault that brings $days is taken without asking', () async {
        await starts(365);
        await hears(days);
        expect(h.container.read(keepMessagesProvider), days);
        expect(h.prefs.keepMessagesDays, days);
        expect(await h.asked(), isEmpty);
      }, skip: needsCryptoLibrary);
    }

    test('a no keeps this device as it is, also after a restart, and leaves '
        'the vault', () async {
      await starts(365);
      await hears(30);
      final said = setting('chat.keep_days')!;
      await h.answers(yes: false);
      expect(await h.asked(), isEmpty);

      await h.restarts();
      // Something else is changed here, so everything that differs is written.
      h.container
          .read(memberAudioProvider.notifier)
          .setVolume(testAccount, 'bob', 0.5);
      await until(() => setting('member.$testAccount/bob') != null);
      expect(h.container.read(keepMessagesProvider), 365);
      expect(h.prefs.keepMessagesDays, 365);
      expect(await h.asked(), isEmpty);
      expect(setting('chat.keep_days')!.value, 30);
      expect(setting('chat.keep_days')!.updatedAtMs, said.updatedAtMs);
    }, skip: needsCryptoLibrary);

    test('without an answer it is asked again after a restart', () async {
      await starts(null);
      await hears(30);
      await h.restarts();
      expect(h.container.read(keepMessagesProvider), isNull);
      expect(await h.asked(), ['keep 30 days']);
      expect(setting('chat.keep_days')!.value, 30);
    }, skip: needsCryptoLibrary);

    test('after a no, a later choice elsewhere is asked about, and one made '
        'here travels', () async {
      await starts(365);
      await hears(30);
      await h.answers(yes: false);
      final first = setting('chat.keep_days')!.updatedAtMs;

      await hears(90);
      expect(h.container.read(keepMessagesProvider), 365);
      expect(await h.asked(), ['keep 90 days']);
      await h.answers(yes: false);

      // Longer than the vault says: it is never for a moment a question.
      var questions = 0;
      h.container.listen(vaultQuestionsProvider, (_, now) {
        questions += now.valueOrNull?.length ?? 0;
      });
      await h.container.read(keepMessagesProvider.notifier).set(null);
      await until(() => setting('chat.keep_days')!.value == null);
      expect(setting('chat.keep_days')!.updatedAtMs, greaterThan(first));
      await h.container.read(keepMessagesProvider.notifier).set(90);
      await until(() => setting('chat.keep_days')!.value == 90);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(h.container.read(keepMessagesProvider), 90);
      expect(await h.asked(), isEmpty);
      expect(questions, 0);
    }, skip: needsCryptoLibrary);

    test('a stored 1 reads as for ever, and stays stored', () async {
      await h.prefs.setKeepMessagesDays(1);
      expect(h.prefs.keepMessagesDays, isNull);
      expect(h.container.read(keepMessagesProvider), isNull);
      final raw = await SharedPreferences.getInstance();
      expect(raw.getInt('chat.keep_messages_days'), 1);
    }, skip: needsCryptoLibrary);

    test(
      'set refuses a value out of range, and keeps the one it had',
      () async {
        await h.container.read(keepMessagesProvider.notifier).set(365);
        for (final days in [0, 1, 29, 36501, 9007199254740991]) {
          await expectLater(
            h.container.read(keepMessagesProvider.notifier).set(days),
            throwsArgumentError,
          );
        }
        expect(h.container.read(keepMessagesProvider), 365);
        expect(h.prefs.keepMessagesDays, 365);
      },
      skip: needsCryptoLibrary,
    );

    test('every choice Settings offers is in range', () {
      for (final days in KeepMessagesController.choices) {
        expect(isValidKeepDays(days), isTrue, reason: '$days days');
      }
    }, skip: needsCryptoLibrary);
  });
}
