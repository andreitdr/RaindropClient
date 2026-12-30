#!/bin/sh
# What building the client takes on Debian and Ubuntu, for CI and for a new machine.
set -eu

packages="
  pkg-config cmake ninja-build
  libfontconfig-dev libxkbcommon-dev libxkbcommon-x11-dev libwayland-dev
  libx11-dev libxext-dev libxfixes-dev libxdamage-dev libxrandr-dev libxcomposite-dev libxtst-dev
  libgl1-mesa-dev libdrm-dev libgbm-dev libva-dev libglib2.0-dev
  libasound2-dev libpulse-dev libpipewire-0.3-dev
"
sudo apt-get update
# shellcheck disable=SC2086 # one word each
sudo apt-get install -y $packages

# WebRTC's own C++ library needs Clang 21, and its static library needs LLVM's linker.
if ! sudo apt-get install -y clang-21 lld-21; then
  curl -fsSL https://apt.llvm.org/llvm.sh | sudo bash -s -- 21
fi
sudo ln -sf "$(command -v ld.lld-21)" /usr/local/bin/ld.lld

if [ -n "${GITHUB_ENV:-}" ]; then
  { echo "CC=clang-21"; echo "CXX=clang++-21"; } >> "$GITHUB_ENV"
else
  echo "Now set CC=clang-21 and CXX=clang++-21 for the build."
fi
