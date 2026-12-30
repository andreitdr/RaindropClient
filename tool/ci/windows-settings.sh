#!/bin/bash
# What the Windows runners need set before the client builds. Run by CI, in Git's Bash.
set -euo pipefail

# OpenSSL's folders are deep, and Windows stops at 260 characters.
echo "CARGO_TARGET_DIR=C:\\rd" >> "$GITHUB_ENV"

# OpenSSL is configured with Perl, and the one Git puts first on the PATH is cut down and fails.
perl="$(ls -d /c/hostedtoolcache/windows/strawberry-perl/*/*/perl/bin/perl.exe | sort | tail -n 1)"
echo "OPENSSL_SRC_PERL=$(cygpath -w "$perl")" >> "$GITHUB_ENV"

# ARM64: OpenSSL has no assembly without NASM, which is for x86, and other crates assemble with Clang.
if [ "$RUNNER_ARCH" = ARM64 ]; then
  echo "OPENSSL_RUST_USE_NASM=0" >> "$GITHUB_ENV"
  if ! command -v clang > /dev/null; then
    where="/c/Program Files (x86)/Microsoft Visual Studio/Installer/vswhere.exe"
    studio="$("$where" -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Llvm.Clang \
      -property installationPath | tr -d '\r')"
    for folder in "$studio/VC/Tools/Llvm/ARM64/bin" "$studio/VC/Tools/Llvm/bin" "C:/Program Files/LLVM/bin"; do
      if [ -x "$(cygpath -u "$folder")/clang.exe" ]; then
        cygpath -w "$folder" >> "$GITHUB_PATH"
        exit 0
      fi
    done
    echo "Clang is not installed" >&2
    exit 1
  fi
fi
