import 'package:flutter/services.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/core/storage/login_keychain.dart';

/// The login keychain as the plugin shows it to an ad-hoc signed app: it
/// refuses the data protection keychain, synchronizable items, and deleting.
class _Keychain extends FlutterSecureStoragePlatform {
  final items = <String, String>{};
  bool refuses = false;

  void _check(Map<String, String> options) {
    if (refuses ||
        options['usesDataProtectionKeychain'] != 'false' ||
        options['synchronizable'] != 'false') {
      throw PlatformException(code: '-34018');
    }
  }

  @override
  Future<String?> read({
    required String key,
    required Map<String, String> options,
  }) async {
    _check(options);
    return items[key];
  }

  @override
  Future<void> write({
    required String key,
    required String value,
    required Map<String, String> options,
  }) async {
    _check(options);
    await Future<void>.delayed(Duration.zero);
    items[key] = value;
  }

  @override
  Future<bool> containsKey({
    required String key,
    required Map<String, String> options,
  }) => throw UnimplementedError();

  @override
  Future<Map<String, String>> readAll({required Map<String, String> options}) =>
      throw UnimplementedError();

  @override
  Future<void> delete({
    required String key,
    required Map<String, String> options,
  }) => throw PlatformException(code: '-34018');

  @override
  Future<void> deleteAll({required Map<String, String> options}) =>
      throw PlatformException(code: '-34018');
}

void main() {
  const options = {
    'usesDataProtectionKeychain': 'true',
    'synchronizable': 'false',
  };
  late _Keychain keychain;
  late LoginKeychain store;

  setUp(() {
    keychain = _Keychain();
    store = LoginKeychain(keychain);
  });

  test('secrets share one item and survive a restart', () async {
    await store.write(key: 'a', value: '1', options: options);
    await store.write(key: 'b', value: '2', options: options);
    await store.write(key: 'a', value: '3', options: options);

    expect(keychain.items.keys, [LoginKeychain.itemKey]);
    final restarted = LoginKeychain(keychain);
    expect(await restarted.readAll(options: options), {'a': '3', 'b': '2'});
  });

  test('deleting works, also for a secret that is not there', () async {
    await store.delete(key: 'missing', options: options);
    await store.write(key: 'a', value: '1', options: options);
    await store.delete(key: 'a', options: options);

    final restarted = LoginKeychain(keychain);
    expect(await restarted.read(key: 'a', options: options), isNull);
    expect(await restarted.containsKey(key: 'a', options: options), isFalse);
  });

  test('writes at the same time all stay', () async {
    await Future.wait([
      for (var i = 0; i < 5; i++)
        store.write(key: '$i', value: '$i', options: options),
    ]);
    expect(await LoginKeychain(keychain).readAll(options: options), {
      for (var i = 0; i < 5; i++) '$i': '$i',
    });
  });

  test('a refused read fails, and nothing is written over', () async {
    await store.write(key: 'root', value: 'secret', options: options);
    final restarted = LoginKeychain(keychain);
    keychain.refuses = true;
    await expectLater(
      restarted.read(key: 'root', options: options),
      throwsA(isA<PlatformException>()),
    );
    await expectLater(
      restarted.write(key: 'other', value: 'x', options: options),
      throwsA(isA<PlatformException>()),
    );

    keychain.refuses = false;
    await restarted.write(key: 'other', value: 'x', options: options);
    expect(await LoginKeychain(keychain).readAll(options: options), {
      'root': 'secret',
      'other': 'x',
    });
  });

  test('a write that fails is not taken for saved', () async {
    await store.write(key: 'a', value: '1', options: options);
    keychain.refuses = true;
    await expectLater(
      store.write(key: 'a', value: '2', options: options),
      throwsA(isA<PlatformException>()),
    );
    expect(await store.read(key: 'a', options: options), '1');
  });
}
