# CI & releases

RaindropClient has two GitHub Actions workflows in [`.github/workflows/`](../.github/workflows): `ci.yml` builds
and tests, and `release.yml` packages and publishes, with the scripts in [`packaging/`](../packaging). This page
covers both, the warnings rule they enforce, and how versions and betas are numbered.

## Contents

- [The side-by-side checkout](#the-side-by-side-checkout)
- [Build and test: `ci.yml`](#build-and-test-ciyml)
  - [Jobs](#jobs)
  - [Warnings are errors](#warnings-are-errors)
  - [Pinned toolchains](#pinned-toolchains)
  - [Building macOS with Xcode 27.3](#building-macos-with-xcode-273)
  - [Building Android on a runner](#building-android-on-a-runner)
  - [Workarounds in the build](#workarounds-in-the-build)
  - [The Rust library for the tests](#the-rust-library-for-the-tests)
- [Package and publish: `release.yml`](#package-and-publish-releaseyml)
  - [Artefacts](#artefacts)
  - [Release notes](#release-notes)
- [Making a release](#making-a-release)
  - [Versions and build numbers](#versions-and-build-numbers)
  - [Betas](#betas)
- [What CI does not do](#what-ci-does-not-do)
- [Related](#related)

## The side-by-side checkout

The app compiles the Rust crypto core from the sibling repository through
[`native/raindrop_crypto_builder`](crypto.md#building), whose path points at `../RaindropCrypto`. Both workflows
therefore check out two repositories into one workspace, `RaindropClient/` next to `RaindropCrypto/`, and run their
steps with `working-directory: RaindropClient`, like a local folder that holds the projects side by side.

RaindropCrypto is checked out at the current commit of a branch, not at a matching tag, even in a release: `main`
for `main` and release tags, `internal` otherwise (including beta tags). A manual run can name another ref in its
`crypto_ref` input.

If that repository is private, a repository secret `CRYPTO_REPO_TOKEN` is required (a fine-grained token with
read-only Contents access to it), since the default `GITHUB_TOKEN` cannot read another repository. `release.yml`
passes it on with `secrets: inherit`.

## Build and test: `ci.yml`

It runs on every push to `main` and `internal`, and as the first stage of `release.yml`. There is no pull request
trigger. A newer push cancels a run still in progress.

It can also be started by hand on any branch (`workflow_dispatch`), to prove that the branch builds on every
platform before it reaches `internal`:

```bash
gh workflow run ci.yml --ref <branch>
```

For a change that spans RaindropCrypto too, add `-f crypto_ref=<branch>`.

### Jobs

`build` runs once per platform, with `fail-fast: false`, so one failure does not hide the others' results:

| Platform | Runner | Compiles with |
|---|---|---|
| `linux` | `ubuntu-latest` | `flutter build linux --release` |
| `macos` | `xcode-27` | `flutter build macos --release` |
| `windows` | `windows-latest` | `flutter build windows --release` |
| `windows-arm64` | `windows-11-arm` | `flutter build windows --release` |
| `android` | `ubuntu-latest` | `flutter build apk --release` |
| `ios` | `macos-latest` | `flutter build ios --release --no-codesign` |

Each runs `flutter pub get` first. The Linux job also runs `flutter analyze`; it is platform-independent, so once is
enough.

`test` runs on `ubuntu-latest` after `build`. It runs `cargo build` for `raindrop_crypto_ffi` in RaindropCrypto
(cached), then `flutter test`: the unit tests, including those of the crypto core, device sync and the camera
effects, which need [that library](#the-rust-library-for-the-tests). The integration tests skip themselves because
`RAINDROP_TEST_SERVER` is unset.

### Warnings are errors

A release cannot be published while any platform has a compilation error or a warning. `release.yml` runs this
workflow first and packages nothing unless it succeeds, and each `build` job fails on a warning in this
repository's own code:

| Code | Where the rule is set |
|---|---|
| Dart | `flutter analyze --fatal-infos --fatal-warnings` in the Linux job (infos, meaning lints and deprecations, fail too) |
| Rust (the crypto core and camera effects) | `RaindropCrypto`'s `[workspace.lints.rust] warnings = "deny"`, which holds inside the build hook's cargo build on every platform |
| Swift, iOS (Runner and its three extensions) | `SWIFT_TREAT_WARNINGS_AS_ERRORS` in [`ios/Flutter/Warnings.xcconfig`](../ios/Flutter/Warnings.xcconfig) |
| Swift, macOS (Runner, RaindropLiveActivity) | The same in [`macos/Runner/Configs/Warnings.xcconfig`](../macos/Runner/Configs/Warnings.xcconfig) |
| Objective-C, camera-effects plugin | `.treatAllWarnings(as: .error)` in both `Package.swift` files |
| Kotlin / Java, Android app | `allWarningsAsErrors` and `-Xlint:all -Werror` in `android/app/build.gradle.kts` |
| Java, camera-effects plugin | `-Xlint:all -Werror` in its `android/build.gradle` |
| C++, Windows and Linux runners | `/W4 /WX` and `-Wall -Werror` in `apply_standard_settings` (Flutter's template), which covers each runner's `raindrop_shell` too |

On iOS, `Debug.xcconfig` and `Release.xcconfig` include `Warnings.xcconfig`, and so do the extensions'
`Broadcast.xcconfig`, `LiveActivity.xcconfig` and `NotificationService.xcconfig`. The camera-effects `Package.swift`
files need Swift tools 6.2, so the Apple jobs choose their Xcode instead of taking the image's default: the newest
stable one for iOS, and [27.3](#building-macos-with-xcode-273) for macOS.

Third-party plugins build under their own settings and still print warnings (OpenGL ES deprecations in
`media_kit_video`, Java 8 targets, the Kotlin Gradle plugin deprecation). Those are theirs to fix and do not fail the
build. Two settings follow from that:

- Runner does not set `GCC_TREAT_WARNINGS_AS_ERRORS`. clang would apply it while precompiling the plugins' generated
  Swift headers for Runner to import, and `media_kit_video`'s and `mobile_scanner`'s warn. For the same headers, both
  `Warnings.xcconfig` files keep one clang diagnostic, `ignored-attributes`, a warning.
- The Gradle script deprecation on `android {}` in `app/build.gradle.kts` goes away only with `android.newDsl=true`,
  which waits on the plugins that still apply the Kotlin Gradle plugin themselves (`desktop_drop`,
  `flutter_webrtc`, `livekit_client`).

Everything that is ours is fixed when it warns, never suppressed.

### Pinned toolchains

**Flutter** is pinned (`FLUTTER_VERSION`, 3.47.2, at the top of both workflows) to the release the app is developed
with, instead of following the latest stable. A new Flutter can deprecate things, and `flutter analyze` treats its
deprecation notices as failures. Flutter 3.50 deprecated importing `package:flutter/material.dart` and
`cupertino.dart`, which failed the Linux job on 45 notices while nothing in the repository had changed. To move CI
forward, upgrade Flutter locally first, fix what `flutter analyze` reports, and then change the pin.

**Rust** is pinned for the app. The build hook needs the exact toolchain and targets in RaindropCrypto's
`crates/raindrop_crypto_ffi/rust-toolchain.toml`, so every job that builds or tests the client runs
`rustup toolchain install` (step "Rust toolchain for the app") before it. Only builds started inside that folder see
the pin, which is why the `test` job builds the tests' library there too. RaindropCrypto's own CI still uses stable.

### Building macOS with Xcode 27.3

The macOS [Live Activity](background-and-live-calls.md) needs the macOS 27.3 SDK, since the 27.2 SDK marks
ActivityKit unavailable on macOS. Both workflows build macOS on GitHub's `xcode-27` runner with Xcode 27.3, because
`macos-latest` has nothing newer than 26.6. iOS stays on `macos-latest`.

### Building Android on a runner

Android builds the Rust core three times (one per ABI), each in release with fat LTO and one codegen unit, with
OpenSSL and SQLCipher from source, next to the NDK and Gradle. A stock runner was shut down partway through the
first ABI. So the job first deletes large toolchains it never uses (.NET, GHC, Boost, CodeQL, Swift, PowerShell,
cached Docker images) and adds 8 GB of swap on `/mnt`. While it builds, `ci.yml` logs disk and memory use once a
minute (`[resources]` lines), so if the runner is shut down again, the log shows which one ran out.

The licences are accepted with `(yes || true) | sdkmanager --licenses`. The steps run with `pipefail`, and `yes` fails
with "Broken pipe" once `sdkmanager` stops reading, which on its own failed the job before anything was built.

When packaging a release, Gradle's downloads are cached between runs (`gradle/actions/setup-gradle`), since Maven
Central has refused a runner with HTTP 429 before.

### Workarounds in the build

The first two exist only on the runner and go away with its checkout.

- **macOS signing.** The project signs with the developer's own Apple Development certificate, which CI does not
  have, so `project.pbxproj` is rewritten to ad-hoc signing, and the step fails if any `Apple Development` identity
  survives. It also drops the empty `keychain-access-groups` entitlement, which Xcode 27.3 refuses to sign without a
  provisioning profile. macOS keeps an app with no team out of the data protection keychain (error -34018), so the same
  step has the app built with `--dart-define=RAINDROP_LOGIN_KEYCHAIN=true`, which keeps its secrets in the
  [login keychain](identity.md#the-login-keychain-on-released-macs) instead.
- **Windows OpenSSL.** `rusqlite`'s bundled SQLCipher builds OpenSSL from source, which needs Strawberry Perl and, on
  x64, NASM. Git Bash otherwise puts Git's cut-down Perl first on `PATH`, and OpenSSL's `Configure` fails on it.
- **Windows path length.** OpenSSL's build tree under the default build folder exceeds the 260-character limit, so
  the build hook sets `CARGO_TARGET_DIR=%LOCALAPPDATA%\rdcargo` on every Windows machine. Hooks run with a filtered
  environment, so an override from outside would not reach it. See
  [Building on Windows](building-on-windows.md#path-length).

### The Rust library for the tests

About 200 unit tests in 14 files run the real Rust core: the crypto facade and file encryption
(`test/core/crypto/`), device sync (`test/core/sync/`, `test/features/identity/`), erasing a server
(`test/features/servers/servers_erasure_test.dart`) and the camera effects
(`test/core/video/camera_effects_test.dart`; the segmentation model is committed in RaindropCrypto, so they need
nothing more).

They open the library from `../RaindropCrypto/target/debug/`, which neither `flutter build` nor `flutter test`
produces, because the build hook builds into its own tree. **They skip themselves when it is not there.** So the
`test` job builds it first:

- `cargo build --locked` runs inside `crates/raindrop_crypto_ffi`, and so with the app's pinned toolchain. The step
  then checks that `libraindrop_crypto_ffi.so` is where the tests look, since they would otherwise skip without
  failing anything.
- `Swatinem/rust-cache` keeps RaindropCrypto's `target/` between runs. Without a cache the build takes several
  minutes, with one less than a minute. GitHub lets a tag use only the caches of the default branch (`main`), so a
  beta's run may build from scratch. The build hook's own tree is not cached.

Locally, run `cargo build -p raindrop_crypto_ffi` in `RaindropCrypto/` before `flutter test`, and again after
changing the Rust code.

These tests run on Linux in CI and mostly on a Mac locally, so they must not count on either. A socket closed with
something unread is reset on Linux and closed quietly on macOS, and Linux grows its receive buffers much further.
`test/support/socket_options.dart` makes the two alike where it matters. Wait for a state with `until`, not for a
fixed time, and for both ends when both are compared.

## Package and publish: `release.yml`

It is triggered by a pushed version tag matching `v[0-9]+.[0-9]+.[0-9]+` (a release, tagged on `main`) or
`v[0-9]+.[0-9]+.[0-9]+-beta.[0-9]+` (a [beta](#betas), tagged on `internal`). It has three stages:

1. `ci` reruns `ci.yml` against the tagged commit, so nothing is published that did not build on every platform
   without an error or a warning, analyse clean and pass its tests.
2. `package` runs `flutter build <platform> --release` with the [version from the tag](#versions-and-build-numbers)
   and wraps the bundle.
3. `release` publishes the GitHub release with every artefact attached.

### Artefacts

| Platform | Runner | Artefact |
|---|---|---|
| Linux | `ubuntu-22.04` | AppImage, `.deb` and `.rpm` |
| macOS | `xcode-27` | `.dmg` with the app and an Applications shortcut, Apple silicon only |
| Windows x64 | `windows-latest` | `RaindropClient-<version>-windows-x64.zip` |
| Windows ARM64 | `windows-11-arm` | `RaindropClient-<version>-windows-arm64.zip` |
| Android | `ubuntu-latest` | `RaindropClient-<version>-android.apk` |

- **Linux** is built on the oldest supported Ubuntu on purpose: a bundle runs on the glibc it was built with or
  newer. [`bundle-libs.sh`](../packaging/linux/bundle-libs.sh) copies in libmpv and the other libraries a stock
  desktop may not have, and [`build-packages.sh`](../packaging/linux/build-packages.sh) makes the packages.
- **The `.deb` and `.rpm` recommend**, and do not depend on, two things. One is the tray icon's library:
  `libayatana-appindicator3-1` in the `.deb`, `libayatana-appindicator-gtk3` in the `.rpm`. The runner opens it with
  `dlopen` at runtime, so it is neither a build dependency nor a Dart package, and the AppImage uses the host's copy
  when there is one. The other is Avahi (`avahi-daemon`, `avahi`), which the device sync's discovery uses on Linux
  ([Device sync](device-sync.md)).
- **macOS** is copied with `ditto`, which keeps symlinks and signatures.
- **Windows** has the Visual C++ runtime DLLs copied in beside the exe, so a clean PC can run it.
- **Windows ARM64** has its own runner because Flutter builds for the machine it runs on. Flutter comes from a clone
  of its release tag (subosito/flutter-action installs only x64 on Windows), clang comes from Visual Studio for
  tract-linalg, and OpenSSL builds without NASM. `ci.yml` does the same.
- **Android** is signed with the release key when the `ANDROID_*` secrets are set and with a throwaway debug key
  otherwise ([Android](mobile.md#android-1)).

### Release notes

`release` reads the changelog from the annotated tag (its message minus the subject line, written there by
`release.sh`) and runs `gh release create <tag> dist/* --verify-tag --notes-file notes.md`, so the changelog becomes
the release notes. A lightweight tag pushed by hand carries none, and the release falls back to `--generate-notes`.

## Making a release

`release.sh` makes the tags. It is in the folder that holds the checkouts, not in this repository, and each project
is tagged in its own repository. Every release it makes carries a changelog, either drafted from the commit subjects
since the previous tag (editable before tagging) or taken from `--notes-dir DIR/<Repo>.md`.

Tagging by hand (`git tag vYY.M.P && git push origin vYY.M.P`, or a `-beta.N` tag) triggers the same workflow. Use an
annotated tag (`git tag -a vYY.M.P --cleanup=verbatim -F notes`) to keep the changelog.

### Versions and build numbers

Versions are dates, **YY.M.P**, tagged `vYY.M.P`: the year's last two digits, the month (January is 1) and a patch
number counting that month's releases from 0. The first release in November 2026 is `v26.11.0`, the next `v26.11.1`,
the first in January 2027 `v27.1.0`. `release.sh` works the version out from the date and gives every repository the
same one. The releases and tags from before this scheme (`v1.0.0` to `v2.2.1`, and `v0.2.2.2`) were deleted.

The app is built with `--build-name YY.M.P` and `--build-number YY*10000 + M*100 + P`. The build number is Android's
`versionCode`, which has to rise with every release: `v26.11.3` is 261103. So the patch number must stay below 100.

A beta is built with its base version, because Apple and Windows take only numbers: `v26.12.0-beta.1` gets build name
`26.12.0` and build number 261200, the same as every other beta of it and the final release. The artefact names keep
the `-beta.N`. The `.deb` and `.rpm` package version is `26.12.0~beta.1`, which sorts before `26.12.0`.

### Betas

`internal` is the base branch: changes go there, and `main` only receives `internal` when releasing. `release.sh`
picks the kind of release from the branch the checkouts are on:

| On | Tag | GitHub release |
|---|---|---|
| `internal` | `vYY.M.P-beta.N` | Pre-release "YY.M.P Beta N", for testers only |
| `main` (after merging `internal`) | `vYY.M.P` | The release |

A beta is of the next version. `N` counts from 1 and starts again after each release, or when the month changes. Beta
tags do not use up a patch number. The workflow publishes a beta as a pre-release that is never marked as the latest
release, with a warning above the notes that it is for testers only and not ready for production. A beta's drafted
changelog starts from the previous release or beta, a release's from the previous release.

All the repositories, including RaindropProto (which is not tagged), must be on the same branch, clean and in sync
with origin, so a beta cannot be tagged until `internal` is pushed.

## What CI does not do

- **No store builds.** A release has an Android `.apk` ([how it is signed](mobile.md#android-1)) but no `.aab` for
  Google Play, and nothing for iPhone or iPad: `ci.yml` only compiles iOS, and there is no TestFlight build. See
  [Roadmap](roadmap.md).
- **No real code signing or notarisation.** macOS builds are ad-hoc signed, and Windows builds are unsigned.
- **No Intel Mac build.** The macOS app is arm64 only: `ARCHS = arm64` in
  [`macos/Runner/Configs/Architectures.xcconfig`](../macos/Runner/Configs/Architectures.xcconfig), and the Rust build
  hook refuses an x86_64 macOS build. An x86_64 slice would link tract-linalg's x86 kernels (the camera effects'
  inference), whose `.align 16` is 64 KiB on Mach-O, so `ld` warns while linking `raindrop_crypto_ffi`, and a warning
  fails the release.
- **No integration tests.** They need a live server with a fresh database. Run them locally: [Crypto](crypto.md#tests)
  has the full set and the `RAINDROP_TEST_SERVER` form.
- **Android and iOS are compiled but never run.** So the Android half of
  [`native/raindrop_camera_effects`](voice.md#camera-effects) is only verified by running the app on a device, its JNI
  binding in particular, which resolves by name at the first frame and not at compile time.

## Related

- [Crypto](crypto.md#building): what the Rust build needs locally, and the `flutter_rust_bridge` version pin that must
  match in three places.
- [Building on Windows](building-on-windows.md): the same build on your own PC.
- The other projects' pipelines: [RaindropServer](../../RaindropServer/docs/ci-and-releases.md),
  [RaindropCrypto](../../RaindropCrypto/docs/ci-and-releases.md).
