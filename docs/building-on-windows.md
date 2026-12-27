# Building on Windows

How to build and run RaindropClient on a Windows 10 or 11 machine from a fresh checkout. The same list, in
short, is at the top of [`windows/CMakeLists.txt`](../windows/CMakeLists.txt). CI builds Windows, x64 and ARM64,
on every push to `main` and `internal` ([CI and releases](ci-and-releases.md)), so if a local build fails where CI
does not, compare against what `ci.yml` sets up.

## Contents

- [What to install](#what-to-install)
  - [With winget](#with-winget)
  - [Setting it up](#setting-it-up)
  - [Checking it](#checking-it)
- [Getting the code](#getting-the-code)
- [Building and running](#building-and-running)
  - [ARM64 Windows](#arm64-windows)
  - [Running the build on another PC](#running-the-build-on-another-pc)
- [Path length](#path-length)
- [What works differently on Windows](#what-works-differently-on-windows)
- [When it fails](#when-it-fails)

## What to install

| # | What | Why | Download |
|---|---|---|---|
| 1 | **Visual Studio 2022** (Community is fine) with the **Desktop development with C++** workload | Flutter's Windows runner and every native plugin are C++, and Rust links with the MSVC linker | <https://visualstudio.microsoft.com/downloads/> |
| 2 | **Git for Windows** | Cloning, and Flutter itself needs Git | <https://git-scm.com/downloads/win> |
| 3 | **Flutter SDK**, stable channel, on `PATH` | The app | <https://docs.flutter.dev/get-started/install/windows/desktop> |
| 4 | **Rust** through **rustup**, with the default MSVC toolchain (`x86_64-pc-windows-msvc`) | The end-to-end encryption core (`../RaindropCrypto`) is Rust | <https://rustup.rs/> |
| 5 | **Strawberry Perl** | SQLCipher builds a vendored OpenSSL from source, and OpenSSL's `Configure` needs a full Perl | <https://strawberryperl.com/> |
| 6 | **NASM**, with its folder added to `PATH` | OpenSSL's assembly is built with it | <https://www.nasm.us/pub/nasm/releasebuilds/> |
| 7 | **Developer Mode** on | Flutter links plugins with symlinks, which Windows only allows in Developer Mode | <https://learn.microsoft.com/windows/apps/get-started/enable-your-device-for-development> |

- **Visual Studio.** The workload includes the MSVC v143 compiler, a Windows 10/11 SDK and CMake, and **C++ ATL**
  among its recommended components. Keep ATL ticked; Build Tools installs need it added. VS Code is not enough.
  An ARM64 PC needs [more components](#arm64-windows).
- **Flutter.** `pubspec.yaml` needs Dart 3.13.2 or newer, so use a current stable. CI is pinned to Flutter 3.47.2.
- **Rust.** A Dart build hook compiles the core during `flutter build`. After installing rustup, run
  `rustup toolchain install` inside `..\RaindropCrypto\crates\raindrop_crypto_ffi` once. It installs the exact
  toolchain pinned there (`rust-toolchain.toml`) and its targets.
- **Perl.** Git's bundled Perl fails with `Locale::Maketext::Simple` missing.
- **NASM.** The installer puts it in `C:\Program Files\NASM` but does not add it to `PATH`, so add it yourself.
- **Developer Mode.** Without it, `flutter pub get` stops with "Building with plugins requires symlink support".

### With winget

With `winget`, the installs (not the Visual Studio workload, Flutter or `PATH`) are:

```powershell
winget install Git.Git Rustlang.Rustup StrawberryPerl.StrawberryPerl NASM.NASM Microsoft.VisualStudio.2022.Community
```

### Setting it up

- **Add the C++ workload.** Open the Visual Studio Installer → *Modify* → tick **Desktop development with C++**.
- **Add NASM to `PATH`.** Run `setx PATH "%PATH%;C:\Program Files\NASM"`, or use *System → About → Advanced system
  settings → Environment Variables*. Open a new terminal afterwards.
- **Switch on Developer Mode.** Run `start ms-settings:developers` and turn on *Developer Mode*.

### Checking it

From a **new** terminal:

```powershell
flutter doctor
rustc --version
perl -v
nasm -v
```

`flutter doctor` should show a tick for *Visual Studio – develop Windows apps*. `perl -v` should say
**Strawberry Perl**. If it names another Perl, move `C:\Strawberry\perl\bin` ahead of it on `PATH`. The build hook
runs with a filtered environment, so Perl, NASM (and clang on ARM64) reach the build only through `PATH`; setting
`OPENSSL_SRC_PERL` does not help the app's build.

## Getting the code

The build hook compiles `../RaindropCrypto`, so the two repositories must sit side by side in the same folder:

```powershell
mkdir C:\src\Raindrop
cd C:\src\Raindrop
git clone https://github.com/andreitdr/RaindropClient.git
git clone https://github.com/andreitdr/RaindropCrypto.git
```

RaindropCrypto is a separate repository, so your GitHub account needs access to it. Check out the same branch in
both: changes land on `internal` first, and CI builds one repository's `internal` against the other's.

Keep the parent folder short (`C:\src\Raindrop`, not somewhere deep under `Documents`). The Rust build is already
moved out of the way (see [Path length](#path-length)), but the rest of the build is under `RaindropClient\build`.

## Building and running

```powershell
cd C:\src\Raindrop\RaindropClient
flutter pub get
flutter run -d windows
```

`flutter run -d windows` builds a debug build and starts it. For a release build:

```powershell
flutter build windows --release
```

The release build lands in `build\windows\x64\runner\Release\`.

The first build is slow, typically several minutes. OpenSSL, SQLCipher and OpenMLS compile from source, and
flutter_webrtc downloads prebuilt WebRTC (and video_player_win downloads Microsoft's WIL headers through NuGet), so
it also needs internet access. Later builds only recompile what changed.

### ARM64 Windows

ARM64 Windows builds natively, into `build\windows\arm64\runner\Release\`. Flutter builds for the machine it runs
on, so it cannot build x64 from ARM64.

Visual Studio also needs the ARM64 build tools, ATL for ARM64 and the **C++ Clang Compiler for Windows** component,
since tract-linalg, in the Rust core, assembles its ARM64 kernels with clang. NASM is an x86 assembler and is not
used: the build hook sets `OPENSSL_RUST_USE_NASM=0`, and OpenSSL builds without assembly.

Video and audio attachments play through Media Foundation on every Windows build, not through media_kit, whose
Windows libraries are x64 only ([Attachments](attachments.md#platform-notes)).

### Running the build on another PC

`raindrop_client.exe` needs the whole `Release\` folder next to it, and the PC needs the Visual C++ runtime. Either
install the **Visual C++ Redistributable (x64)** there
(<https://learn.microsoft.com/cpp/windows/latest-supported-vc-redist>), or copy the runtime DLLs (`msvcp140*.dll`,
`vcruntime140*.dll`) next to the exe from:

```
C:\Program Files\Microsoft Visual Studio\2022\<edition>\VC\Redist\MSVC\<version>\x64\Microsoft.VC143.CRT\
```

[`release.yml`](../.github/workflows/release.yml) does the second for the published `.zip`.

## Path length

OpenSSL's build tree is deep. In a default build folder its longest paths pass Windows' 260-character limit, and
OpenSSL's Perl `Configure` fails with `No such file or directory`. So on Windows the
[build hook](../native/raindrop_crypto_builder/hook/build.dart) sets `CARGO_TARGET_DIR` and builds the Rust code in
**`%LOCALAPPDATA%\rdcargo`**. This is not configurable: hooks run with a filtered environment, so a variable set in
your shell would not reach it. Deleting the folder forces a full Rust rebuild, and nothing else is lost.

Turning on Windows' long-path support is optional, but it doesn't hurt:

```powershell
git config --global core.longpaths true
```

```powershell
New-ItemProperty -Path HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem -Name LongPathsEnabled -Value 1 -PropertyType DWORD -Force
```

The second command needs an administrator PowerShell. It doesn't replace the short folder: MSBuild and Perl don't
all honour long paths.

## What works differently on Windows

- **Camera effects** (background blur and replacement) are not available. Windows has no processor chain to insert
  them into, so the effect picker is hidden. See [Voice → Camera effects](voice.md#camera-effects).
- **Scanning a pairing QR code** is not available, because `mobile_scanner` has no Windows implementation. Type the
  pairing code instead.
- **Sharing a window's sound** needs Windows 11, and is refused for any window that belongs to Raindrop itself. See
  [Voice → Screen sharing](voice.md#screen-sharing).
- **Secrets** are kept in the **Windows Credential Manager** (`flutter_secure_storage`).
- **Only one Raindrop runs at a time**: opening it again brings the running one's window back. See
  [Background and live calls](background-and-live-calls.md).

## When it fails

| Error | Fix |
|---|---|
| `Building with plugins requires symlink support` | Turn on Developer Mode, then open a new terminal. |
| `Unable to find suitable Visual Studio toolchain` / `flutter doctor` has no Visual Studio tick | Install the *Desktop development with C++* workload. |
| `Cannot open include file: 'atlstr.h'` (flutter_secure_storage_windows) | Add **C++ ATL** (ATL for ARM64 on an ARM64 PC) in the Visual Studio Installer. |
| `failed to find tool "clang"` (tract-linalg, ARM64 only) | Add the **C++ Clang Compiler for Windows** component. |
| `perl reported failure` or `Can't locate Locale/Maketext/Simple.pm` | The wrong Perl ran. Put Strawberry Perl first on `PATH` (`OPENSSL_SRC_PERL` does not reach the app's build). |
| `'nasm' is not recognized` or `NASM not found` | Add `C:\Program Files\NASM` to `PATH` and open a new terminal. |
| `No such file or directory` from OpenSSL's `Configure` | Path too long. The hook already builds in `%LOCALAPPDATA%\rdcargo`; move the checkout to a shorter path. |
| `could not find ...\RaindropCrypto\crates\raindrop_crypto_ffi` | RaindropCrypto is not cloned next to RaindropClient. |
| `cargo` / `rustup` not found during the build | Rust is not on the `PATH` the build sees. Open a new terminal after installing rustup. |
| The exe starts on your PC but not on another one (missing `MSVCP140.dll` / `VCRUNTIME140.dll`) | Install the Visual C++ Redistributable there, or copy the DLLs next to the exe. |
| `error STL1011: The /await compiler option ...` or `error C3773: Use of 'return' in this context` in `local_auth_windows_plugin` | The published `local_auth_windows` was built instead of the patched copy. Check the `dependency_overrides` in `pubspec.yaml` and run `flutter pub get`. See [`PATCHED.md`](../native/local_auth_windows/PATCHED.md). |
