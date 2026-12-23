// What another of the person's devices did that would erase messages here is
// asked about in the main view: what the question says, that only an answer
// closes it, and that nothing goes before one. What the answers then do to the
// vault is in test/features/identity/device_sync_test.dart.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/core/layout/layout_controller.dart';
import 'package:raindrop_client/core/layout/layout_store.dart';
import 'package:raindrop_client/core/models/server_profile.dart';
import 'package:raindrop_client/core/storage/app_prefs.dart';
import 'package:raindrop_client/core/storage/secure_store.dart';
import 'package:raindrop_client/core/theme/app_colors.dart';
import 'package:raindrop_client/core/theme/theme_controller.dart';
import 'package:raindrop_client/features/chat/controllers/message_janitor.dart';
import 'package:raindrop_client/features/home/layout/main_layout.dart';
import 'package:raindrop_client/features/home/screens/home_shell.dart';
import 'package:raindrop_client/features/identity/controllers/app_lock.dart';
import 'package:raindrop_client/features/identity/controllers/device_sync.dart';
import 'package:raindrop_client/features/identity/controllers/vault_follower.dart';
import 'package:raindrop_client/features/identity/controllers/vault_sync.dart';
import 'package:raindrop_client/features/identity/models/vault.dart';
import 'package:raindrop_client/features/servers/controllers/servers_controller.dart';
import 'package:raindrop_client/features/servers/controllers/session_controller.dart';
import 'package:raindrop_client/features/voice/controllers/voice_call_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _home = ServerProfile(
  id: 'a11ce000-0000-4000-8000-000000000001',
  host: 'home.example',
  port: 5001,
  displayName: 'Home',
);
const _garden = ServerProfile(
  id: 'a11ce000-0000-4000-8000-000000000002',
  host: 'garden.example',
  port: 5001,
  displayName: 'Garden',
);

class _Lock extends AppLock {
  @override
  bool build() => true;
}

class _Session extends ServerSessionController {
  @override
  Future<ServerSession?> build(String arg) async => null;

  @override
  Future<void> logout({bool forgetDevice = false}) async {}
}

class _Call extends VoiceCallController {
  @override
  VoiceCallState build() => const VoiceCallState();

  void becomes(VoiceCallStatus status) => state = VoiceCallState(
    serverId: _home.id,
    channelId: 'lounge',
    status: status,
  );
}

class _Sync extends DeviceSyncController {
  @override
  DeviceSyncState build() => const DeviceSyncState();
}

void main() {
  late Directory dir;
  late AppPrefs prefs;
  late ProviderContainer container;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('raindrop_questions');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => dir.path,
        );
    FlutterSecureStorage.setMockInitialValues({
      'client.root': base64.encode(Uint8List(32)),
      'client.recovery_seed': base64.encode(Uint8List(32)),
      'client.install_id': 'this one',
      for (final server in [_home, _garden]) ...{
        'server.${server.id}.fingerprint': 'AA',
        'server.${server.id}.identity': base64.encode(Uint8List(65)),
      },
    });
    SharedPreferences.setMockInitialValues({
      'servers.list': jsonEncode([_home.toJson(), _garden.toJson()]),
    });
    prefs = AppPrefs(await SharedPreferences.getInstance());
  });
  tearDown(() => dir.deleteSync(recursive: true));

  /// What was begun goes on, the parts of it that are not the test's own clock
  /// included. With [until], as long as that takes: erasing a server works on
  /// real files, and a busy machine is slow at it.
  Future<void> settles(WidgetTester tester, {bool Function()? until}) async {
    final waited = Stopwatch()..start();
    for (
      var i = 0;
      i < 12 ||
          (until != null &&
              !until() &&
              waited.elapsed < const Duration(seconds: 20));
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  /// Opens the app with what it kept.
  Future<void> opens(WidgetTester tester) async {
    container = ProviderContainer(
      overrides: [
        appPrefsProvider.overrideWithValue(prefs),
        appLockProvider.overrideWith(_Lock.new),
        deviceSyncProvider.overrideWith(_Sync.new),
        serverSessionProvider.overrideWith(_Session.new),
        voiceCallProvider.overrideWith(_Call.new),
        builtInThemesProvider.overrideWithValue(const []),
        layoutStoreProvider.overrideWithValue(LayoutStore(dir)),
        initialLayoutProvider.overrideWithValue(null),
        layoutRulesProvider.overrideWithValue(mainLayoutRules),
      ],
    );
    final opened = container;
    addTearDown(opened.dispose);
    // As the app's root does.
    container.listen(vaultFollowerProvider, (_, _) {});
    await tester.pumpWidget(
      UncontrolledProviderScope(
        key: UniqueKey(),
        container: container,
        child: MaterialApp(
          theme: ThemeData(extensions: const [AppSurfaces.light]),
          home: const HomeShell(),
        ),
      ),
    );
    await settles(tester);
  }

  /// Closes it again.
  Future<void> closes(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    container.dispose();
    await tester.pump(const Duration(seconds: 10));
  }

  /// Another device's word reaches this one.
  Future<void> hears(
    WidgetTester tester,
    Vault other, {
    bool Function()? until,
  }) async {
    var taken = false;
    final taking = container
        .read(vaultProvider.notifier)
        .takeFromDevice(other.toBytes(), root: Uint8List(32))
        .whenComplete(() => taken = true);
    await settles(tester, until: () => taken);
    await taking;
    await settles(tester, until: until);
  }

  bool Function() shows(Finder finder) =>
      () => finder.evaluate().isNotEmpty;
  bool Function() hides(Finder finder) =>
      () => finder.evaluate().isEmpty;

  final now = DateTime.now().millisecondsSinceEpoch;

  Vault says(
    ServerProfile server, {
    bool removed = true,
    int at = 1,
    Vault also = const Vault(),
  }) => also.withServer(
    VaultServer(
      host: server.host,
      port: server.port,
      displayName: server.displayName,
      fingerprint: 'AA',
      identityKey: Uint8List(65),
      updatedAtMs: now + 60000 + at,
      accountId: server.id,
      removed: removed,
    ),
  );

  Vault keeps(int? days, {int at = 1}) => const Vault().withSetting(
    'chat.keep_days',
    VaultSetting(days, now + 60000 + at),
  );

  List<String> listed() => [
    for (final server in container.read(serversControllerProvider))
      server.displayName,
  ];

  /// Off the list, with everything that was kept for it.
  bool erased(String name) =>
      !listed().contains(name) && prefs.serversToErase.isEmpty;

  final removeHome = find.text('Remove Home here too?');
  final keep30 = find.text('Keep messages for 30 days here too?');

  // One with Material's dialogs and a pointer, one with Apple's, and one with a
  // back button.
  const platforms = TargetPlatformVariant({
    TargetPlatform.linux,
    TargetPlatform.macOS,
    TargetPlatform.android,
  });

  testWidgets(
    'a server removed elsewhere is asked about, and only Remove erases it',
    (tester) async {
      await opens(tester);
      expect(removeHome, findsNothing);
      await hears(tester, says(_home), until: shows(removeHome));
      expect(removeHome, findsOneWidget);
      expect(
        find.text(
          'Home was removed on another of your devices. Removing it here '
          'erases its messages from this device. If that was not you, choose '
          'Keep and replace your identity in Settings.',
        ),
        findsOneWidget,
      );

      // Nothing but an answer closes it.
      await tester.tapAt(const Offset(5, 5));
      await settles(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settles(tester);
      await tester.binding.handlePopRoute();
      await settles(tester, until: shows(removeHome));
      expect(removeHome, findsOneWidget);
      expect(listed(), ['Home', 'Garden']);
      const secure = SecureStore();
      expect(await secure.pinnedFingerprint(_home.id), 'AA');

      await tester.tap(find.text('Remove'));
      await settles(tester, until: () => erased('Home'));
      expect(removeHome, findsNothing);
      expect(listed(), ['Garden']);
      expect(await secure.pinnedFingerprint(_home.id), isNull);
      expect(prefs.hiddenServers, isEmpty);
      expect(tester.takeException(), isNull);
      await closes(tester);
    },
    variant: platforms,
  );

  testWidgets('Keep keeps the server, until it is removed again', (
    tester,
  ) async {
    await opens(tester);
    await hears(tester, says(_home));
    await closes(tester);

    // Not answered yet, it is asked the next time too.
    await opens(tester);
    expect(removeHome, findsOneWidget);
    final vault = jsonEncode(container.read(vaultProvider).toJson());
    await tester.tap(find.text('Keep'));
    await settles(tester, until: hides(removeHome));
    expect(removeHome, findsNothing);
    expect(listed(), ['Home', 'Garden']);
    expect(jsonEncode(container.read(vaultProvider).toJson()), vault);
    await closes(tester);

    await opens(tester);
    expect(removeHome, findsNothing);
    expect(listed(), ['Home', 'Garden']);

    await hears(tester, says(_home, at: 2), until: shows(removeHome));
    expect(removeHome, findsOneWidget);
    expect(listed(), ['Home', 'Garden']);
    expect(tester.takeException(), isNull);
    await closes(tester);
  });

  testWidgets(
    'a shorter time to keep messages is asked about, and a longer one is not',
    (tester) async {
      await prefs.setKeepMessagesDays(90);
      await opens(tester);
      await hears(
        tester,
        keeps(365),
        until: hides(find.textContaining('here too?')),
      );
      expect(find.textContaining('here too?'), findsNothing);
      expect(container.read(keepMessagesProvider), 365);

      await hears(tester, keeps(30, at: 2), until: shows(keep30));
      expect(keep30, findsOneWidget);
      expect(
        find.text(
          'You chose this on another of your devices. Messages older than '
          'that are erased from this device.',
        ),
        findsOneWidget,
      );
      expect(container.read(keepMessagesProvider), 365);
      await tester.tap(find.text('Keep them here'));
      await settles(tester, until: hides(keep30));
      expect(keep30, findsNothing);
      expect(prefs.keepMessagesDays, 365);

      await hears(tester, keeps(30, at: 3), until: shows(keep30));
      expect(keep30, findsOneWidget);
      await tester.tap(find.text('Erase older messages'));
      await settles(tester, until: hides(keep30));
      expect(keep30, findsNothing);
      expect(prefs.keepMessagesDays, 30);
      expect(tester.takeException(), isNull);
      await closes(tester);
    },
    variant: platforms,
  );

  testWidgets('several questions come one after the other', (tester) async {
    await opens(tester);
    await hears(
      tester,
      says(_home, also: says(_garden)).merge(keeps(30)),
      until: shows(find.textContaining('here too?')),
    );
    expect(find.textContaining('here too?'), findsOneWidget);
    expect(removeHome, findsOneWidget);
    await tester.tap(find.text('Remove'));
    await settles(tester, until: shows(find.text('Remove Garden here too?')));

    expect(find.textContaining('here too?'), findsOneWidget);
    expect(find.text('Remove Garden here too?'), findsOneWidget);
    expect(listed(), ['Garden']);
    await tester.tap(find.text('Keep'));
    await settles(tester, until: shows(keep30));

    expect(find.textContaining('here too?'), findsOneWidget);
    expect(keep30, findsOneWidget);
    await tester.tap(find.text('Keep them here'));
    await settles(tester, until: hides(find.textContaining('here too?')));
    expect(find.textContaining('here too?'), findsNothing);
    expect(listed(), ['Garden']);
    expect(container.read(keepMessagesProvider), isNull);
    expect(tester.takeException(), isNull);
    await closes(tester);
  });

  testWidgets('a question waits for the call to end', (tester) async {
    await opens(tester);
    final call = container.read(voiceCallProvider.notifier) as _Call;
    call.becomes(VoiceCallStatus.connected);
    await settles(tester);
    await hears(tester, says(_home), until: hides(removeHome));
    expect(removeHome, findsNothing);
    expect(listed(), ['Home', 'Garden']);

    call.becomes(VoiceCallStatus.idle);
    await settles(tester, until: shows(removeHome));
    expect(removeHome, findsOneWidget);
    await closes(tester);
  });

  testWidgets('a question is never over another dialog, nor under one', (
    tester,
  ) async {
    await opens(tester);
    void somethingElse() => showDialog<void>(
      context: tester.element(find.byType(MainView)),
      builder: (_) => const AlertDialog(title: Text('Something else')),
    );
    somethingElse();
    await settles(tester);
    await hears(tester, says(_home), until: shows(find.text('Something else')));
    expect(find.text('Something else'), findsOneWidget);
    expect(removeHome, findsNothing);
    await tester.tapAt(const Offset(5, 5));
    await settles(tester, until: shows(removeHome));
    expect(removeHome, findsOneWidget);

    // It makes room for something more urgent, and comes back after it.
    somethingElse();
    await settles(tester, until: shows(find.text('Something else')));
    expect(find.text('Something else'), findsOneWidget);
    expect(removeHome, findsNothing);
    expect(listed(), ['Home', 'Garden']);
    await tester.tapAt(const Offset(5, 5));
    await settles(tester, until: hides(find.text('Something else')));
    expect(find.text('Something else'), findsNothing);
    expect(removeHome, findsOneWidget);
    expect(prefs.declinedRemovals, isEmpty);
    expect(tester.takeException(), isNull);
    await closes(tester);
  });

  testWidgets('a question goes once the server was added again elsewhere', (
    tester,
  ) async {
    await opens(tester);
    await hears(tester, says(_home), until: shows(removeHome));
    expect(removeHome, findsOneWidget);
    await hears(
      tester,
      says(_home, removed: false, at: 2),
      until: hides(removeHome),
    );
    expect(removeHome, findsNothing);
    expect(listed(), ['Home', 'Garden']);
    expect(prefs.declinedRemovals, isEmpty);
    expect(tester.takeException(), isNull);
    await closes(tester);
  });
}
