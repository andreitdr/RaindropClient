// Taking a server off the device erases its messages and keys, and what an
// interrupted removal left is erased at the next start.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/core/crypto/crypto_store.dart';
import 'package:raindrop_client/core/models/server_profile.dart';
import 'package:raindrop_client/core/storage/app_prefs.dart';
import 'package:raindrop_client/core/theme/theme_controller.dart';
import 'package:raindrop_client/features/security/controllers/device_setup_controller.dart';
import 'package:raindrop_client/features/servers/controllers/servers_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/crypto_library.dart';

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

/// The real stores, except that deleting fails while [fails] is set, and can
/// be held back until [gate] completes.
class _Stores extends CryptoStores {
  _Stores();

  bool fails = false;
  bool keyFails = false;
  Future<void>? gate;

  @override
  Future<void> deleteKey(String serverId) async {
    if (keyFails) throw const FileSystemException('keystore gone');
    await super.deleteKey(serverId);
  }

  @override
  Future<void> delete(String serverId) async {
    await gate;
    if (fails) throw const FileSystemException('disk gone');
    await super.delete(serverId);
  }
}

void main() {
  late Directory dir;
  late SharedPreferences raw;
  late _Stores stores;
  final containers = <ProviderContainer>[];

  File storeOf(ServerProfile s) =>
      File('${dir.path}/crypto/raindrop-${s.id}.db');
  String keyOf(ServerProfile s) => 'server.${s.id}.dbkey';

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await loadCryptoLibrary();
  });

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('raindrop_erasure');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => dir.path,
        );
    FlutterSecureStorage.setMockInitialValues({
      for (final s in [_home, _garden]) ...{
        'server.${s.id}.fingerprint': 'AA',
        'server.${s.id}.identity': base64.encode(Uint8List(65)),
      },
    });
    SharedPreferences.setMockInitialValues({
      'servers.list': jsonEncode([_home.toJson(), _garden.toJson()]),
    });
    raw = await SharedPreferences.getInstance();
    stores = _Stores();
    for (final s in [_home, _garden]) {
      storeOf(s)
        ..createSync(recursive: true)
        ..writeAsStringSync('decrypted messages');
    }
  });

  tearDown(() {
    for (final c in containers) {
      c.dispose();
    }
    containers.clear();
    dir.deleteSync(recursive: true);
  });

  /// One run of the app, on what the last one left in the preferences.
  ProviderContainer starts() {
    final container = ProviderContainer(
      overrides: [
        appPrefsProvider.overrideWithValue(AppPrefs(raw)),
        cryptoStoresProvider.overrideWithValue(stores),
      ],
    );
    containers.add(container);
    return container;
  }

  AppPrefs prefsOf(ProviderContainer c) => c.read(appPrefsProvider);

  test('a normal removal erases everything and leaves nothing to do', () async {
    final c = starts();
    await c.read(serversControllerProvider.notifier).remove(_home.id);

    expect(storeOf(_home).existsSync(), isFalse);
    expect(storeOf(_garden).existsSync(), isTrue);
    expect(prefsOf(c).serversToErase, isEmpty);
    expect(c.read(serversControllerProvider), [_garden]);
  });

  test('the account is written down before the list changes', () async {
    final c = starts();
    final gate = Completer<void>();
    stores.gate = gate.future;
    final removal = c.read(serversControllerProvider.notifier).remove(_home.id);
    await Future<void>.delayed(Duration.zero);

    // The app could be closed here.
    expect(prefsOf(c).serversToErase, {_home.id});
    expect(prefsOf(c).serverProfilesJson, hasLength(1));
    gate.complete();
    await removal;
    expect(prefsOf(c).serversToErase, isEmpty);
  });

  test('a removal whose store cannot be deleted is finished at the next '
      'start', () async {
    stores.fails = true;
    final first = starts();
    await first.read(serversControllerProvider.notifier).remove(_home.id);

    expect(storeOf(_home).existsSync(), isTrue, reason: 'the disk failed');
    expect(prefsOf(first).serversToErase, {_home.id});
    // The other steps were still tried.
    expect(prefsOf(first).serverProfilesJson, hasLength(1));
    first.dispose();
    containers.clear();

    stores.fails = false;
    final second = starts();
    second.read(serversControllerProvider);
    await second.read(serversControllerProvider.notifier).erasureOf(_home.id);

    expect(storeOf(_home).existsSync(), isFalse);
    expect(storeOf(_garden).existsSync(), isTrue);
    expect(prefsOf(second).serversToErase, isEmpty);
  });

  test('an error at the start stays listed for the next one', () async {
    raw.setStringList('servers.to_erase', [_home.id]);
    raw.setString('servers.list', jsonEncode([_garden.toJson()]));
    stores.fails = true;
    final c = starts();
    await c.read(serversControllerProvider.notifier).erasureOf(_home.id);
    await c.read(serversControllerProvider.notifier).erasureOf(_home.id);

    expect(storeOf(_home).existsSync(), isTrue);
    expect(prefsOf(c).serversToErase, {_home.id});
  });

  Future<Uint8List?> keyIn(ProviderContainer c, ServerProfile s) async {
    final base64Key = await FlutterSecureStorage().read(key: keyOf(s));
    return base64Key == null ? null : base64.decode(base64Key);
  }

  bool holdsOldMessages(ServerProfile s) =>
      storeOf(s).existsSync() &&
      latin1.decode(storeOf(s).readAsBytesSync()).contains('decrypted');

  test('a server that is listed is not erased at the start, but when its store '
      'is opened', () async {
    raw.setStringList('servers.to_erase', [_home.id]);
    final c = starts();
    await c.read(serversControllerProvider.notifier).erasureOf(_home.id);

    expect(holdsOldMessages(_home), isTrue);
    expect(c.read(serversControllerProvider), hasLength(2));

    await c.read(cryptoEngineProvider(_home.id).future);
    expect(holdsOldMessages(_home), isFalse);
    expect(await keyIn(c, _home), isNotNull);
    expect(prefsOf(c).serversToErase, isEmpty);
  }, skip: needsCryptoLibrary);

  test('a server added again while it is being erased gets a new store and '
      'keeps its pins', () async {
    final c = starts();
    final controller = c.read(serversControllerProvider.notifier);
    final gate = Completer<void>();
    stores.gate = gate.future;
    final removal = controller.remove(_home.id);
    await Future<void>.delayed(Duration.zero);

    // Connecting again: the pins first, then the list.
    await FlutterSecureStorage().write(
      key: 'server.${_home.id}.fingerprint',
      value: 'BB',
    );
    controller.add(_home);
    final opened = c.read(cryptoEngineProvider(_home.id).future);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(holdsOldMessages(_home), isTrue, reason: 'it waits for the erasing');
    gate.complete();
    await removal;
    await opened;

    expect(holdsOldMessages(_home), isFalse);
    expect(storeOf(_home).existsSync(), isTrue);
    expect(
      await FlutterSecureStorage().read(key: 'server.${_home.id}.fingerprint'),
      'BB',
    );
    expect(prefsOf(c).serversToErase, isEmpty);
  }, skip: needsCryptoLibrary);

  test('the connect flow\'s order after a failed erasure keeps the new store, '
      'also after a restart', () async {
    stores.fails = true;
    final first = starts();
    await first.read(serversControllerProvider.notifier).remove(_home.id);
    expect(prefsOf(first).serversToErase, {_home.id});
    stores.fails = false;

    // Open the store, then list the server.
    await first.read(cryptoEngineProvider(_home.id).future);
    final key = await keyIn(first, _home);
    expect(key, isNotNull);
    expect(holdsOldMessages(_home), isFalse);
    final size = storeOf(_home).lengthSync();
    first.read(serversControllerProvider.notifier).add(_home);
    await Future<void>.delayed(const Duration(milliseconds: 200));

    expect(await keyIn(first, _home), key, reason: 'the new key stays');
    expect(storeOf(_home).lengthSync(), size, reason: 'the new store stays');
    expect(prefsOf(first).serversToErase, isEmpty);
    first.dispose();
    containers.clear();

    final second = starts();
    second.read(serversControllerProvider);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    await second.read(cryptoEngineProvider(_home.id).future);
    expect(await keyIn(second, _home), key);
    expect(holdsOldMessages(_home), isFalse);
  }, skip: needsCryptoLibrary);

  test('adding a server and opening its store at once, with an erasure '
      'pending or under way, does not wait for ever', () async {
    stores.fails = true;
    final c = starts();
    final controller = c.read(serversControllerProvider.notifier);
    await controller.remove(_home.id);
    stores.fails = false;

    controller.add(_home);
    await c
        .read(cryptoEngineProvider(_home.id).future)
        .timeout(const Duration(seconds: 3));
    expect(holdsOldMessages(_home), isFalse);

    // And under way: removed and added at once, the store opened at once.
    final removal = controller.remove(_garden.id);
    controller.add(_garden);
    await c
        .read(cryptoEngineProvider(_garden.id).future)
        .timeout(const Duration(seconds: 3));
    await removal.timeout(const Duration(seconds: 3));
  }, skip: needsCryptoLibrary);

  test('removing a server while its store is still opening finishes', () async {
    final c = starts();
    final opening = c.read(cryptoEngineProvider(_home.id).future);
    await c
        .read(serversControllerProvider.notifier)
        .remove(_home.id)
        .timeout(const Duration(seconds: 3));
    await opening.then<void>((_) {}, onError: (Object _) {});

    expect(storeOf(_home).existsSync(), isFalse);
    expect(await keyIn(c, _home), isNull);
    expect(prefsOf(c).serversToErase, isEmpty);
    expect(c.read(serversControllerProvider), [_garden]);
  }, skip: needsCryptoLibrary);

  test('a store whose old key cannot be deleted is not opened, so the old '
      'messages do not come back', () async {
    stores.fails = true;
    stores.keyFails = true;
    final c = starts();
    final controller = c.read(serversControllerProvider.notifier);
    await controller.remove(_home.id);
    controller.add(_home);

    await expectLater(
      c.read(cryptoEngineProvider(_home.id).future),
      throwsA(isA<FileSystemException>()),
    );
    expect(holdsOldMessages(_home), isTrue);
    expect(prefsOf(c).serversToErase, {_home.id});
  }, skip: needsCryptoLibrary);

  test(
    'the store opens when only its file cannot be deleted, with a new key',
    () async {
      final key = base64.encode(Uint8List.fromList(List.filled(32, 7)));
      FlutterSecureStorage.setMockInitialValues({keyOf(_home): key});
      stores.fails = true;
      final c = starts();
      final controller = c.read(serversControllerProvider.notifier);
      await controller.remove(_home.id);
      controller.add(_home);
      await c.read(cryptoEngineProvider(_home.id).future);

      expect(await keyIn(c, _home), isNot(base64.decode(key)));
      expect(holdsOldMessages(_home), isFalse);
    },
    skip: needsCryptoLibrary,
  );

  test('the key goes even when the store cannot be deleted', () async {
    FlutterSecureStorage.setMockInitialValues({
      keyOf(_home): base64.encode(Uint8List(32)),
    });
    stores.fails = true;
    final c = starts();
    await c.read(serversControllerProvider.notifier).remove(_home.id);

    expect(await FlutterSecureStorage().read(key: keyOf(_home)), isNull);
  });
}
