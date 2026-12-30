import 'dart:convert';

import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';

import '../platform/platform_info.dart';

/// Keeps every secret in one item of the Mac's login keychain.
///
/// A stopgap for the released Mac app, which is signed ad hoc. The data
/// protection keychain, where flutter_secure_storage otherwise keeps things,
/// opens only for an app signed by a team and refuses this one with
/// errSecMissingEntitlement (-34018). The login keychain takes any app.
///
/// One item, because macOS takes each ad-hoc signed version for a different
/// app and asks for the person's password before handing over an item another
/// version wrote. An item per secret would ask a dozen times after every
/// update. It also means nothing is ever deleted: the plugin fails with the
/// same -34018 on deleting an item that is not there.
class LoginKeychain extends FlutterSecureStoragePlatform {
  LoginKeychain(this._keychain);

  /// Has the whole app use the login keychain, when it was built to
  /// ([usesLoginKeychain]). Before anything reads a secret.
  static void installIfNeeded() {
    if (!usesLoginKeychain) return;
    FlutterSecureStoragePlatform.instance = LoginKeychain(
      FlutterSecureStoragePlatform.instance,
    );
  }

  static const itemKey = 'raindrop.keystore';

  final FlutterSecureStoragePlatform _keychain;

  /// What the item holds, once read. Null until then, and still null after a
  /// read that failed (the person refused, say), so that a write can never
  /// replace secrets it did not see.
  Map<String, String>? _secrets;

  /// The last operation queued. They run one at a time: each write replaces
  /// the whole item, so two at once would lose one's change.
  Future<void> _last = Future.value();

  Future<T> _inTurn<T>(Future<T> Function() operation) {
    final result = _last.then((_) => operation());
    _last = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Map<String, String> _local(Map<String, String> options) => {
    ...options,
    'usesDataProtectionKeychain': 'false',
    // A synchronizable item goes to the data protection keychain regardless.
    'synchronizable': 'false',
  };

  Future<Map<String, String>> _load(Map<String, String> options) async {
    final loaded = _secrets;
    if (loaded != null) return loaded;
    final stored = await _keychain.read(key: itemKey, options: _local(options));
    return _secrets = stored == null
        ? {}
        : (jsonDecode(stored) as Map<String, dynamic>).cast<String, String>();
  }

  Future<void> _change(
    Map<String, String> options,
    void Function(Map<String, String> secrets) change,
  ) => _inTurn(() async {
    final before = await _load(options);
    final after = {...before};
    change(after);
    if (after.length == before.length &&
        after.entries.every((e) => before[e.key] == e.value)) {
      return;
    }
    await _keychain.write(
      key: itemKey,
      value: jsonEncode(after),
      options: _local(options),
    );
    _secrets = after;
  });

  @override
  Future<String?> read({
    required String key,
    required Map<String, String> options,
  }) => _inTurn(() async => (await _load(options))[key]);

  @override
  Future<bool> containsKey({
    required String key,
    required Map<String, String> options,
  }) => _inTurn(() async => (await _load(options)).containsKey(key));

  @override
  Future<Map<String, String>> readAll({required Map<String, String> options}) =>
      _inTurn(() async => {...await _load(options)});

  @override
  Future<void> write({
    required String key,
    required String value,
    required Map<String, String> options,
  }) => _change(options, (secrets) => secrets[key] = value);

  @override
  Future<void> delete({
    required String key,
    required Map<String, String> options,
  }) => _change(options, (secrets) => secrets.remove(key));

  @override
  Future<void> deleteAll({required Map<String, String> options}) =>
      _change(options, (secrets) => secrets.clear());
}
