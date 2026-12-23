import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// A short fingerprint of an authenticator secret, for the vault to name it
/// by. One-way, and sixteen hex characters of it: enough to tell two secrets
/// apart, nothing somebody holding the vault can use.
String authenticatorIdOf(Uint8List? secret) =>
    secret == null ? '' : _idOf('raindrop/authenticator-id/v1\n', secret);

/// The same of a recovery seed.
String recoveryIdOf(Uint8List seed) => _idOf('raindrop/recovery-id/v1\n', seed);

/// The same of a root, for what this device keeps that is only good with it.
String rootIdOf(Uint8List root) => _idOf('raindrop/root-id/v1\n', root);

String _idOf(String context, Uint8List secret) => sha256
    .convert([...utf8.encode(context), ...secret])
    .toString()
    .substring(0, 16);
