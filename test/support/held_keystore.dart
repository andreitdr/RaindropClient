import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// The platform's keystore with [values] in it, which can be made to take its
/// time over an entry: what waits for it is then held exactly there.
///
/// For a file of its own tests: `FlutterSecureStorage.setMockInitialValues`
/// takes the place of this one for good.
class HeldKeystore {
  HeldKeystore(this.values) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
          _answer,
        );
  }

  final Map<String, String> values;
  final _holds = <String, KeystoreHold>{};

  /// Every `read`, `write` or `delete` ([method]) of [key] waits from now on.
  KeystoreHold hold(String method, String key) =>
      _holds['$method $key'] = KeystoreHold._();

  Future<Object?> _answer(MethodCall call) async {
    final arguments = (call.arguments as Map).cast<String, Object?>();
    final key = arguments['key'] as String?;
    if (_holds['${call.method} $key'] case final hold?) {
      if (!hold._reached.isCompleted) hold._reached.complete();
      await hold._released.future;
    }
    switch (call.method) {
      case 'read':
        return values[key];
      case 'readAll':
        return values;
      case 'containsKey':
        return values.containsKey(key);
      case 'write':
        values[key!] = arguments['value']! as String;
      case 'delete':
        values.remove(key);
      case 'deleteAll':
        values.clear();
    }
    return null;
  }
}

class KeystoreHold {
  KeystoreHold._() {
    _released.future.ignore();
  }

  final _reached = Completer<void>();
  final _released = Completer<void>();

  /// Done when something waits for the entry.
  Future<void> get reached => _reached.future;

  void release() => _released.complete();

  /// The keystore says no, to what waits and to whoever asks again.
  void fail() => _released.completeError(
    PlatformException(code: 'refused', message: 'the keystore is locked'),
  );
}
