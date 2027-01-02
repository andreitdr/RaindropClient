#!/bin/sh
# Checks the parts of the desktop app that only Windows and Linux compile, from any computer.
set -eu
cd "$(dirname "$0")/.."

for target in x86_64-pc-windows-msvc x86_64-unknown-linux-gnu; do
  cargo clippy --quiet --all-targets -p raindrop_system -p raindrop_window_sound -p raindrop_browsers --target "$target" --target-dir target/lint
  echo "$target is clean."
done
