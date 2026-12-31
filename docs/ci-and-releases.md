# CI and releases

[`ci.yml`](../.github/workflows/ci.yml) builds and tests, and makes the packages when it is given a version.
[`release.yml`](../.github/workflows/release.yml) runs it for a tag, and publishes what it made. So what is released is what was
checked.

## When it runs

On every push to `main` and `internal`, for each version tag, and by hand on any branch, to see that it builds everywhere before
it is merged:

```bash
gh workflow run ci.yml --ref <branch>
```

`-f version=v0.0.1` makes the packages too, which stay with the run for a week and are not released. `-f crypto_ref=<branch>`
builds against another branch of RaindropCrypto. A newer push stops the run before it.

**The repositories lie side by side** on a runner as they do here. `main` and releases are built against the others' `main`,
everything else against their `internal`. So a change to several of them lands on `internal` in each, the server's part
first. If RaindropCrypto is private, the secret `CRYPTO_REPO_TOKEN` has to be able to read it.

## What it builds

| Job | Runner | Package |
|---|---|---|
| Linux | Ubuntu 22.04 | AppImage, `.deb`, `.rpm` |
| macOS | `xcode-27`, for the SDK of macOS 27.3 | `.dmg`, for Apple silicon |
| Windows x64, ARM64 | `windows-latest`, `windows-11-arm` | `.zip` |
| Android | `ubuntu-latest` | `.apk` |
| iOS | `xcode-27` | None: it is compiled and not signed |

- **Linux** is built on the oldest Ubuntu there is a runner of, because a program needs the C library it was linked with or a
  newer one. [`bundle.sh`](../packaging/linux/bundle.sh) puts what a desktop may lack beside it, such as libmpv, and prints what
  it expects the system to have. [`build-packages.sh`](../packaging/linux/build-packages.sh) makes the three packages.
- **Windows** comes with the Visual C++ runtime, which a PC may lack. OpenSSL is built in a short folder
  ([why](building.md#windows)).
- **macOS** is signed by nobody, so the first start needs *Open Anyway* in the system's settings.
- **Android** is signed with the publisher's key when the repository has the secrets `ANDROID_KEYSTORE_BASE64`,
  `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS` and `ANDROID_KEY_PASSWORD`. Otherwise with one that is thrown away, and
  whoever has the app must uninstall it before the next release.

**Tests** run on Linux and Windows, against a real server and a real media server
([tests](architecture.md#tests-against-real-servers)). They skip themselves where those are missing, so CI fails when it cannot
get them. What the desktop app looked like is kept as `pictures-linux` and `pictures-windows`.

## Warnings are errors

A release is only published when every system compiles without an error **and without a warning**.

| Code | Where that is set |
|---|---|
| Rust, and Slint's `ui/` | `[workspace.lints]` in [`Cargo.toml`](../Cargo.toml), and `cargo clippy` and `cargo fmt --check` in the Linux test job |
| Swift | [`Raindrop.xcconfig`](../apps/apple/Config/Raindrop.xcconfig) |
| Kotlin and Java | [`build.gradle.kts`](../apps/android/app/build.gradle.kts) |

Fix the cause. Never silence one, or take a setting away, to get something built. Only other people's code may warn, as it is not
ours to fix.

Rust is pinned to one version ([`rust-toolchain.toml`](../rust-toolchain.toml)), so that a new one cannot fail a build that
nobody changed. To move on, change it there and in RaindropCrypto, and fix what it finds.

## Making a release

`release.sh`, in the folder that holds the repositories, makes the tags and writes the changelog into them. The branch decides
which kind:

| On | Tag | On GitHub |
|---|---|---|
| `internal` | `vYY.M.P-beta.N` | A pre-release for testers |
| `main`, after merging `internal` | `vYY.M.P` | The release |

**A version is a date**: the year, the month, and how many there were that month before, from 0. `v26.11.3` is the fourth of
November 2026. A beta is one of the next version.

Apple, Windows and Android take only numbers, so each is told the version without `-beta.N`, and a build number of
`YY × 10000 + M × 100 + P` (`RAINDROP_VERSION`, `RAINDROP_BUILD`). Android takes no update with a number that is not higher. The
`.deb` and `.rpm` say `26.12.0~beta.1`, which sorts before `26.12.0`.

## What it does not do

- **Stores.** There is no bundle for Google Play and nothing for iPhones.
- **Signing by a team**, and Apple's notarisation. See the [roadmap](roadmap.md#packaging).
- **Running the apps** on a Mac or a phone. The Mac's and the iPhone's [walks](architecture.md#tests-against-real-servers) run
  on the computer of whoever changes them.
