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
# Apart from other builds, whose settings would have each of the two compile everything again.
export CARGO_TARGET_DIR=target/apple
# The functions' names are read from it below. Xcode strips the app.
set -- --config 'profile.release.strip="none"' --target "$target" -p raindrop_ffi --lib
[ "$profile" = debug ] || set -- "$@" --release
cargo build "$@"
library="$CARGO_TARGET_DIR/$target/$profile/libraindrop_ffi.a"
cp "$library" "$BUILT_PRODUCTS_DIR/"

out="$SRCROOT/Generated"
new="$out/new"
mkdir -p "$new"
cargo run -q -p raindrop_bindgen -- generate "$library" \
  --language swift --no-format --out-dir "$new"
# Only what changed, or Xcode compiles it again every time.
for file in "$new"/*; do
  name=$(basename "$file")
  [ "$name" = raindrop_appFFI.modulemap ] && name=module.modulemap
  cmp -s "$file" "$out/$name" || cp "$file" "$out/$name"
done
rm -r "$new"
