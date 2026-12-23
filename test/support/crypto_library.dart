import 'dart:io';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated_io.dart';
import 'package:raindrop_client/core/crypto/bridge/frb_generated.dart';

/// The Rust core as `cargo build -p raindrop_crypto_ffi` leaves it, or null
/// when it was not built.
final String? cryptoLibrary = () {
  const base = '../RaindropCrypto/target/debug/';
  for (final name in [
    'libraindrop_crypto_ffi.dylib',
    'libraindrop_crypto_ffi.so',
    'raindrop_crypto_ffi.dll',
  ]) {
    if (File('$base$name').existsSync()) {
      return File('$base$name').absolute.path;
    }
  }
  return null;
}();

/// Why a test that needs the Rust core cannot run, or null when it can.
final String? needsCryptoLibrary = cryptoLibrary == null
    ? 'build RaindropCrypto first'
    : null;

Future<void> loadCryptoLibrary() async {
  if (cryptoLibrary case final library?) {
    await RustLib.init(externalLibrary: ExternalLibrary.open(library));
  }
}
