#!/bin/sh
# Builds the Rust core for what Xcode is building, and the Swift that calls it.
set -eu

# Xcode starts scripts without the shell's settings.
export PATH="$HOME/.cargo/bin:/opt/homebrew/opt/rustup/bin:/opt/homebrew/bin:$PATH"
cd "$SRCROOT/../.."

case "$PLATFORM_NAME" in
  macosx) target=aarch64-apple-darwin; export MACOSX_DEPLOYMENT_TARGET ;;
  iphoneos) target=aarch64-apple-ios; export IPHONEOS_DEPLOYMENT_TARGET ;;
  iphonesimulator) target=aarch64-apple-ios-sim; export IPHONEOS_DEPLOYMENT_TARGET ;;
  *) echo "error: no Rust target for $PLATFORM_NAME"; exit 1 ;;
esac

profile=debug
[ "$CONFIGURATION" = Debug ] || profile=release

# Build scripts of crates run on this Mac, so they need its SDK and not the phone's, which cargo finds itself.
SDKROOT=$(xcrun --sdk macosx --show-sdk-path)
export SDKROOT
set -- --target "$target" -p raindrop_ffi --lib
[ "$profile" = debug ] || set -- "$@" --release
cargo build "$@"
# For a release without debug information: LiveKit's prebuilt parts name files that only its own builders have.
if [ "$profile" = release ]; then
  strip -S -o "$BUILT_PRODUCTS_DIR/libraindrop_ffi.a" "target/$target/release/libraindrop_ffi.a"
else
  cp "target/$target/debug/libraindrop_ffi.a" "$BUILT_PRODUCTS_DIR/"
fi

# The functions' names are read from an unstripped build for this Mac.
cargo build -p raindrop_ffi
out="$SRCROOT/Generated"
new="$out/new"
mkdir -p "$new"
cargo run -q -p raindrop_ffi --bin uniffi-bindgen -- generate target/debug/libraindrop_ffi.dylib \
  --language swift --no-format --out-dir "$new"
# Only what changed, or Xcode compiles it again every time.
for file in "$new"/*; do
  name=$(basename "$file")
  [ "$name" = raindrop_ffiFFI.modulemap ] && name=module.modulemap
  cmp -s "$file" "$out/$name" || cp "$file" "$out/$name"
done
rm -r "$new"
