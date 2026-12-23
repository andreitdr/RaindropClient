# CI & releases

Two GitHub Actions workflows live in [`.github/workflows/`](../.github/workflows), plus the packaging
scripts in [`packaging/`](../packaging) that the release workflow calls.

## The side-by-side checkout CI has to reproduce

The app compiles the Rust crypto core from the **sibling** repository through
[`native/raindrop_crypto_builder`](crypto.md#building), whose paths point at `../RaindropCrypto`. Both
workflows therefore check out two repositories into one workspace — `RaindropClient/` next to
`RaindropCrypto/` — and run every step with `working-directory: RaindropClient`, mirroring a local
clone of all three projects in one folder.

RaindropCrypto is checked out at the **current commit of a branch**, not at a matching tag, even in
a release: `main` for `main` and release tags, `internal` otherwise (including beta tags). A manual
run can name another ref in its `crypto_ref` input. If that repository is private, a repository
secret `CRYPTO_REPO_TOKEN` (a fine-grained token with read-only Contents access to it) is required,
since the default `GITHUB_TOKEN` cannot read another repository; `release.yml` passes it on with
`secrets: inherit`.

## `ci.yml` — build and test

Runs on every push to `main` and `internal`, and as the first stage of `release.yml`. A newer push
cancels a run still in progress. It can also be started by hand on any branch, to prove a branch
builds on every platform before it reaches `internal`:

```bash
gh workflow run ci.yml --ref <branch>
```

For a change that spans RaindropCrypto too, add `-f crypto_ref=<branch>`.

| Job | Runners | Does |
|---|---|---|
| `build` | `linux` (`ubuntu-latest`), `macos` (`xcode-27`), `windows` (`windows-latest`), `android` (`ubuntu-latest`), `ios` (`macos-latest`); `fail-fast: false` | `flutter pub get`, `flutter analyze` (on Linux only — it is platform-independent), then `flutter build <platform> --release` (`apk` for Android, `ios --no-codesign` for iOS) |
| `test` | `ubuntu-latest`, after `build` | `cargo build` of `raindrop_crypto_ffi` in RaindropCrypto (cached), then `flutter test` — the unit tests, with those of the crypto core, device sync and the camera effects, which need [that library](#the-rust-library-for-the-tests). The integration tests skip themselves because `RAINDROP_TEST_SERVER` is unset |

**Warnings are errors, on every platform.** A release cannot be published while any platform has a
compilation error or a warning: `release.yml` runs this workflow first and packages nothing unless every
`build` job succeeds, and each of them fails on a warning in this repository's own code:

| Code | Where the rule is set |
|---|---|
| Dart | `flutter analyze --fatal-infos --fatal-warnings` in the Linux job (infos — lints, deprecations — fail too) |
| Rust (the crypto core and camera effects) | `RaindropCrypto`'s `[workspace.lints.rust] warnings = "deny"`, which holds inside the build hook's cargo build for all five targets |
| Swift, iOS (Runner, RaindropBroadcast, RaindropLiveActivity) | `SWIFT_TREAT_WARNINGS_AS_ERRORS` in [`ios/Flutter/Warnings.xcconfig`](../ios/Flutter/Warnings.xcconfig), included by `Debug`/`Release.xcconfig`, `Broadcast.xcconfig` and `LiveActivity.xcconfig` |
| Swift, macOS (Runner, RaindropLiveActivity) | the same in [`macos/Runner/Configs/Warnings.xcconfig`](../macos/Runner/Configs/Warnings.xcconfig) |
| Objective-C, camera-effects plugin | `.treatAllWarnings(as: .error)` in both `Package.swift` files (tools 6.2, hence the newest stable Xcode on the Apple runners) |
| macOS Live Activity | Building macOS needs Xcode 27.3 (the macOS 27.3 SDK; the 27.2 SDK marks ActivityKit unavailable on macOS). `ci.yml` and `release.yml` build macOS on GitHub's `xcode-27` runner with Xcode 27.3, because `macos-latest` has nothing newer than 26.6; iOS stays on `macos-latest`. Their ad-hoc signing step also drops the empty `keychain-access-groups` entitlement, which Xcode 27.3 refuses to sign without a provisioning profile |
| Kotlin / Java, Android app | `allWarningsAsErrors` and `-Xlint:all -Werror` in `android/app/build.gradle.kts` |
| Java, the two local plugins | `-Xlint:all -Werror` in their `android/build.gradle` |
| C++, Windows and Linux runners | `/W4 /WX` and `-Wall -Werror` in `apply_standard_settings` (Flutter's template); this covers each runner's `raindrop_shell` too |

Third-party plugins build under their own settings and still print warnings (OpenGL ES
deprecations in `media_kit_video`, Java 8 targets, the Kotlin Gradle plugin deprecation); those are
theirs to fix and do not fail the build. That is also why Runner does not set
`GCC_TREAT_WARNINGS_AS_ERRORS`: clang would apply it while precompiling plugins' generated Swift
headers for Runner to import, and `media_kit_video`'s and `mobile_scanner`'s warn. So does the Gradle script deprecation on `android {}` in
`app/build.gradle.kts`, which goes away only with `android.newDsl=true` — and that waits on the
plugins that still apply the Kotlin Gradle plugin themselves (`desktop_drop`, `flutter_webrtc`,
`livekit_client`). Everything that is ours is fixed when it warns, never suppressed.

**Flutter is pinned** (`FLUTTER_VERSION` at the top of both workflows) to the release the app is
developed with, rather than following the latest stable. A new Flutter can deprecate things, and
`flutter analyze` treats its deprecation notices as failures. Flutter 3.50 deprecated importing
`package:flutter/material.dart` and `cupertino.dart`, which failed the Linux job on 45 notices while
nothing in the repository had changed. To move CI forward, upgrade Flutter locally first, fix what
`flutter analyze` reports, and then change the pin.

**Android's licences** are accepted with `(yes || true) | sdkmanager --licenses`. The steps run with
`pipefail`, and `yes` fails with "Broken pipe" once `sdkmanager` stops reading, which on its own failed
the job before anything was built.

**The Rust toolchain is pinned for the app.** The build hook needs the exact toolchain and targets in
RaindropCrypto's `crates/raindrop_crypto_ffi/rust-toolchain.toml`, so every job that builds or tests
the client runs `rustup toolchain install` (step "Rust toolchain for the app") before it. Only builds
started inside that folder see the pin, which is why the `test` job builds the tests' library there too;
RaindropCrypto's own CI still uses stable.

**Android needs room.** It builds the Rust core three times (one per ABI), each in release with fat
LTO and one codegen unit, with OpenSSL and SQLCipher from source, next to the NDK and Gradle. On a
stock runner the runner was shut down partway through the first ABI. So the job first deletes large
toolchains it never uses (.NET, GHC, Boost, CodeQL, Swift, PowerShell, cached Docker images) and adds
8 GB of swap on `/mnt`. While it builds, it logs disk and memory use once a minute (`[resources]`
lines), so if it is shut down again, the log shows which one ran out.

Three workarounds in the build. The first two are runner-only and undone with the checkout:

- **macOS signing.** The project signs with the developer's own Apple Development certificate, which
  CI does not have, so `project.pbxproj` is rewritten to ad-hoc signing (and the step fails if any
  `Apple Development` identity survives).
- **Windows OpenSSL.** `rusqlite`'s bundled SQLCipher builds OpenSSL from source, which needs
  Strawberry Perl and NASM; Git Bash otherwise puts Git's cut-down Perl first on `PATH`, and
  OpenSSL's `Configure` fails on it.
- **Windows path length.** OpenSSL's build tree under the default build folder exceeds the
  260-character limit. The Rust build hook sets `CARGO_TARGET_DIR=%LOCALAPPDATA%\rdcargo` on every
  Windows machine (hooks run with a filtered environment, so an override from outside would not reach
  it). See
  [Building on Windows](building-on-windows.md#path-length).

### The Rust library for the tests

About 200 unit tests in 14 files run the real Rust core: the crypto facade and file encryption
(`test/core/crypto/`), device sync (`test/core/sync/`, `test/features/identity/`), erasing a server
(`test/features/servers/servers_erasure_test.dart`) and the camera effects
(`test/core/video/camera_effects_test.dart`; the segmentation model is committed in RaindropCrypto, so they
need nothing more). They open the library from `../RaindropCrypto/target/debug/`, which neither `flutter build`
nor `flutter test` produces — the build hook builds into its own tree — and **skip themselves when it is not
there**. So the `test` job builds it first:

- `cargo build --locked` runs inside `crates/raindrop_crypto_ffi`, and so with the app's pinned toolchain. The
  step then checks that `libraindrop_crypto_ffi.so` is where the tests look, since they would otherwise skip
  without failing anything.
- `Swatinem/rust-cache` keeps RaindropCrypto's `target/` between runs. Without a cache the build takes several
  minutes, with one less than a minute. GitHub lets a tag use only the caches of the default branch (`main`),
  so a beta's run may build from scratch. The build hook's own tree is not cached.

Locally, run `cargo build -p raindrop_crypto_ffi` in `RaindropCrypto/` before `flutter test`, and again after
changing the Rust code.

These tests run on Linux in CI and mostly on a Mac locally, so they must not count on either. A socket closed
with something unread is reset on Linux and closed quietly on macOS, and Linux grows its receive buffers much
further; `test/support/socket_options.dart` makes the two alike where it matters. Wait for a state with `until`
rather than for a fixed time, and for both ends when both are compared.

### What CI does not cover

- **Integration tests are not run**: they need a live server with a fresh database. Run them locally — see
  [Crypto](crypto.md#tests) for the full set and the `RAINDROP_TEST_SERVER` form.
- **Android and iOS are compiled in CI but never run**, so the Android half of
  [`native/raindrop_camera_effects`](voice.md#camera-effects) — the JNI binding in particular, which
  resolves by name at the first frame rather than at compile time — is only verified by running the
  app on a device.

## `release.yml` — package and publish

Triggered by a pushed version tag matching `v[0-9]+.[0-9]+.[0-9]+` (a release, tagged on `main`) or
`v[0-9]+.[0-9]+.[0-9]+-beta.[0-9]+` (a [beta](#betas), tagged on `internal`).

1. **`ci`** — reruns `ci.yml` against the tagged commit, so nothing is published that did not build
   on every platform without an error or a warning, analyse clean and pass its tests.
2. **`package`** — builds `flutter build <platform> --release --build-name YY.M.P` and
   `--build-number YY*10000 + M*100 + P` (Android's `versionCode`, which has to rise with every
   release: `v26.11.3` is 261103), and wraps the bundle:

   A beta is built with its base version: `v26.12.0-beta.1` gets build name `26.12.0` and build number
   261200 (Apple and Windows take only numbers), the same as every other beta of it and the final
   release. The artefact names keep the `-beta.N`, and the `.deb` and `.rpm` package version is
   `26.12.0~beta.1`, which sorts before `26.12.0`.

   | Platform | Runner | Artefact |
   |---|---|---|
   | Linux | `ubuntu-22.04` (deliberately the oldest supported: a bundle runs on the glibc it was built with or newer) | AppImage, `.deb` and `.rpm`, via [`packaging/linux/bundle-libs.sh`](../packaging/linux/bundle-libs.sh) (which copies in libmpv) and [`build-packages.sh`](../packaging/linux/build-packages.sh) |
   | macOS | `xcode-27` | `.dmg` with the app and an Applications shortcut (`ditto` keeps symlinks and signatures). Apple silicon only — see below |
   | Windows x64 | `windows-latest` | `RaindropClient-<version>-windows-x64.zip` with the Visual C++ runtime DLLs copied in beside the exe, so a clean PC can run it |
   | Windows ARM64 | `windows-11-arm` (Flutter builds for the machine it runs on) | `RaindropClient-<version>-windows-arm64.zip`, the same with the ARM64 runtime. Flutter comes from a clone of its release tag (subosito/flutter-action installs only x64 on Windows), clang from Visual Studio for tract-linalg, and OpenSSL builds without NASM |
   | Android | `ubuntu-latest` | `RaindropClient-<version>-android.apk`, signed with the release key when the `ANDROID_*` secrets are set and a throwaway debug key otherwise ([Android](mobile.md#android-1)) |

   The Linux packages **recommend**, and do not depend on, the tray icon's library: `libayatana-appindicator3-1`
   in the `.deb`, `libayatana-appindicator-gtk3` in the `.rpm` (`build-packages.sh`). The runner opens it
   with `dlopen` at runtime, so **no new build dependency** was added (nor a Dart package), and the
   AppImage uses the host's copy when there is one. They also recommend Avahi (`avahi-daemon`, `avahi`), which the device sync's discovery uses on Linux ([Device sync](device-sync.md)). The Windows and Linux tray code first really builds in
   this workflow.

3. **`release`** — reads the changelog from the annotated tag (its message minus the subject line,
   written there by `release.sh`) and runs `gh release create <tag> dist/* --verify-tag
   --notes-file notes.md`, so the changelog becomes the release notes. A lightweight tag pushed by
   hand carries none, and the release falls back to `--generate-notes`.

Each project is tagged in its own repository, and the workflow comments point at a `release.sh` in
the folder that holds all three checkouts. That script is not part of this repository. Every release
it makes carries a changelog: drafted from the commit subjects since the previous tag (editable before
tagging) or taken from `--notes-dir DIR/<Repo>.md`. Tagging by hand
(`git tag vYY.M.P && git push origin vYY.M.P`, or a `-beta.N` tag) triggers the same workflow; use an annotated tag
(`git tag -a vYY.M.P --cleanup=verbatim -F notes`) to keep the changelog.

Versions are dates, **YY.M.P**, tagged `vYY.M.P`: the year's last two digits, the month (January is
1) and a patch number counting that month's releases from 0. The first release in November 2026 is
`v26.11.0`, the next `v26.11.1`, the first in January 2027 `v27.1.0`. `release.sh` works the version
out from the date and gives every repository the same one. The releases and tags from before this
scheme (`v1.0.0` to `v2.2.1`, and `v0.2.2.2`) were deleted.

## Betas

`internal` is the base branch: changes go there, and `main` only receives `internal` when releasing.
`release.sh` picks the kind of release from the branch the checkouts are on:

| On | Tag | GitHub release |
|---|---|---|
| `internal` | `vYY.M.P-beta.N` | Pre-release "YY.M.P Beta N", for testers only |
| `main` (after merging `internal`) | `vYY.M.P` | The release |

A beta is of the next version. `N` counts from 1 and starts again after each release, or when the
month changes; beta tags do not use up a patch number. The workflow publishes it as a pre-release
that is never marked as the latest release, with a warning above the notes that it is for testers
only and not ready for production. A beta's drafted changelog starts from the previous release or
beta, a release's from the previous release.

All the repositories, including RaindropProto (which is not tagged), must be on the same branch,
clean and in sync with origin, so a beta cannot be tagged until `internal` is pushed.

## What CI does not do

- **No store builds.** A release has an Android `.apk` ([how it is signed](mobile.md#android-1)), but no `.aab`
  for Google Play, and nothing for iPhone or iPad: `ci.yml` only compiles iOS, and there is no TestFlight
  build. See [Roadmap](roadmap.md).
- **No real code signing or notarisation.** macOS builds are ad-hoc signed, Windows unsigned.
- **No Intel Mac build.** The macOS app is arm64 only: `ARCHS = arm64` in
  [`macos/Runner/Configs/Architectures.xcconfig`](../macos/Runner/Configs/Architectures.xcconfig), and
  the Rust build hook refuses an x86_64 macOS build, so the Rust core is arm64 alone. An x86_64 slice would link tract-linalg's x86 kernels (the camera
  effects' inference), whose `.align 16` is 64 KiB on Mach-O, so `ld` warns while linking
  `raindrop_crypto_ffi` — and a warning fails the release.
- **No integration tests**, for want of a server.
- No PR trigger: `push` to `main` and `internal`, and by hand (`workflow_dispatch`) anywhere else.

## Related

- [Crypto](crypto.md#building) — what the Rust build needs locally, and the `flutter_rust_bridge`
  version pin that must match in three places.
- The other projects' pipelines: [RaindropServer](../../RaindropServer/docs/ci-and-releases.md),
  [RaindropCrypto](../../RaindropCrypto/docs/ci-and-releases.md).
