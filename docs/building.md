# Building

RaindropCrypto has to be beside this repository, on the same branch: the app compiles it in. The scripts in the folder above
(`build.sh`, `build-linux.sh`, `build-windows.cmd`) install what is missing and build everything. This page is for building
by hand.

```bash
git clone https://github.com/andreitdr/RaindropClient.git
git clone https://github.com/andreitdr/RaindropCrypto.git
cd RaindropClient && rustup toolchain install
```

[rustup](https://rustup.rs) installs the exact Rust that [`rust-toolchain.toml`](../rust-toolchain.toml) names, and what it
needs for phones. The first build takes some minutes, as OpenSSL, SQLCipher and MLS are compiled. LiveKit downloads WebRTC.

## macOS and iOS

Xcode 27.3 or later, whose macOS SDK the Mac's Live Activity needs, and XcodeGen (`brew install xcodegen`). A Mac with Apple
silicon: the app is for those only.

```bash
cd apps/apple && xcodegen generate && open Raindrop.xcodeproj
```

The project is made from [`project.yml`](../apps/apple/project.yml) and not committed. So run `xcodegen` again when that has
changed, and change settings there and not in Xcode. Xcode builds the core by itself
([`build-core.sh`](../apps/apple/tool/build-core.sh)).

**The Mac app is signed by nobody**, so no Apple account is needed. That has a price: it keeps its secrets in the login
keychain, which asks for the person's password after each build ([storage](storage.md#the-keystore)).

**If macOS 27.3 does not draw the Live Activity**, it may remember a copy of the app in a folder that is gone, and look for
the extension there. `log show` then has `Ignoring restricted or unknown extension` from `chronod`. `build.sh` makes it
forget such copies. By hand, with `lsregister` from the LaunchServices framework: `-u` for each path that is gone, then `-f`
for the app.

**On an iPhone** the team in [`Raindrop.xcconfig`](../apps/apple/Config/Raindrop.xcconfig) signs. Xcode has to be signed in to
it (*Settings > Accounts*), and the phone paired with the Mac once. Then choose the phone in Xcode and run, or:

```bash
xcodebuild -scheme Raindrop -configuration Release -destination generic/platform=iOS -derivedDataPath build -allowProvisioningUpdates build
```

```bash
xcrun devicectl device install app --device <its id> build/Build/Products/Release-iphoneos/Raindrop.app
```

`xcrun devicectl list devices` names the phones. With a free team the app has to be installed again after seven days, and the
phone's owner has to trust it once, in *Settings > General > VPN & Device Management*. Another team, and
[pushes](notifications.md#pushes-to-phones), go into `Config/Push.local.xcconfig`, which Git ignores:

```
DEVELOPMENT_TEAM[sdk=iphoneos*] = <team>
RAINDROP_IOS_PUSH = YES
```

The app and its three extensions each have an id of their own. The app, the one that shares the screen and the one that opens
pushes share the App Group `group.com.raindrop.raindropClient`.

## Android

Android Studio's SDK with the NDK that [`build.gradle.kts`](../apps/android/app/build.gradle.kts) names, Java 17 or later, and
`cargo install --locked cargo-ndk`.

```bash
cd apps/android && ./gradlew installDebug
```

Gradle builds the core for three kinds of processor. `-Praindrop.abi=arm64-v8a` builds only one, which is much quicker.

- **Signing.** A release is signed with the key that `apps/android/key.properties` names (`storeFile`, `storePassword`,
  `keyAlias`, `keyPassword`), which Git ignores. Without that file it is this computer's debug key.
- **Pushes** need a [Firebase project](notifications.md#pushes-to-phones), given to the build.

## Linux

A compiler, Clang 21 with its linker, and the libraries in
[`linux-dependencies.sh`](../tool/ci/linux-dependencies.sh), which installs all of it on Debian and Ubuntu.

```bash
CC=clang-21 CXX=clang++-21 cargo build --release -p raindrop_desktop -p raindrop_media
```

`target/release/raindrop` looks for `libraindrop_media.so`, the [call engine](architecture.md#the-call-engine-is-a-library-of-its-own),
beside it. Sounds and videos need libmpv (`libmpv2`).

## Windows

| What | Why |
|---|---|
| Visual Studio 2022 or its Build Tools, with *Desktop development with C++* | Rust links with it |
| Strawberry Perl | OpenSSL's build. The one that comes with Git lacks a part |
| NASM, in the `PATH`; not on ARM64 | OpenSSL's assembly |
| On ARM64: *C++ Clang Compiler for Windows*, in Visual Studio's installer, in the `PATH` | Other assembly |

```powershell
$env:CARGO_TARGET_DIR = "$env:LOCALAPPDATA\rdcargo"
cargo build --release -p raindrop_desktop
cargo build --release -p raindrop_media --config crates/raindrop_media/windows.toml
```

**The short folder matters.** OpenSSL's folders are deep, and Windows stops at 260 letters. **The engine is built apart**,
with [settings of its own](../crates/raindrop_media/windows.toml). On ARM64 also set `OPENSSL_RUST_USE_NASM` to `0`.

`raindrop.exe` needs `raindrop_media.dll` beside it. Another PC also needs the Visual C++ runtime, which the released zip
contains.

| Error | What helps |
|---|---|
| `Can't locate Locale/Maketext/Simple.pm`, `perl reported failure` | Set `OPENSSL_SRC_PERL` to Strawberry's `perl.exe` |
| `NASM not found` | Put `C:\Program Files\NASM` in the `PATH`, and open another terminal |
| `No such file or directory` from OpenSSL's `Configure` | The path is too long: the short folder |
| `failed to find tool "clang"` | The component in the table |
| `MSVCP140.dll` is missing on another PC | The Visual C++ Redistributable |

## Trying it without a server

`cargo run -p raindrop_company` runs one with somebody on it who answers
([tests against real servers](architecture.md#tests-against-real-servers)). On a Mac, `cargo run -p raindrop_desktop` starts
the UI of Windows and Linux.
