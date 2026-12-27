# raindrop_crypto_ffi (build hook)

A Dart package with no code of its own. Its [build hook](hook/build.dart) compiles the Rust crate
[`RaindropCrypto/crates/raindrop_crypto_ffi`](../../../RaindropCrypto/crates/raindrop_crypto_ffi)
with cargo during every `flutter build`, `flutter run` and `flutter test`, on every platform the
client targets, and Flutter bundles the library it produces. There is no Podfile, Gradle or CMake
glue, so iOS and macOS can build through Swift Package Manager alone.

The hook uses [`flutter_rust_bridge_hooks`](https://pub.dev/packages/flutter_rust_bridge_hooks)
(over [`native_toolchain_rust`](https://pub.dev/packages/native_toolchain_rust)), at 2.13.0 like the
bridge itself. The Rust toolchain and the targets it can build are pinned in the crate's
`rust-toolchain.toml`.

The Rust code is in `RaindropCrypto/`, deliberately apart from the Dart and C# trees. The path into
it is `_cratePath` in `hook/build.dart`. What a build needs, and what the hook sets for each
platform, is in [the client's crypto page](../../docs/crypto.md#building).
