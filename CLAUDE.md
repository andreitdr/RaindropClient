# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

RaindropClient is the app for [RaindropServer](../RaindropServer/CLAUDE.md), a self-hosted chat server: one core in Rust with
a SwiftUI app for macOS and iOS, a Compose app for Android, and a Slint app for Windows and Linux. It is the server's only
client, so what a call means has to match the server's docs exactly.

## Branches: `internal` first

`internal` is the base branch: all changes go there, and new branches start from it and merge back into it. Never commit or
merge work straight into `main`, which only receives `internal` when releasing. CI builds `internal` against the other
repositories' `internal`, and `main` against their `main`, so a change spanning several lands on `internal` in each.

## Documentation

[`docs/`](docs/README.md) has a page for each part of the app. **Whoever changes a feature changes its page in the same
commit.** Read the page before changing something: it says why things are as they are. When nothing fits, add a page and a line
in `docs/README.md`. If the server's API or a byte format changes, change that repository's docs too.

Pages are short: plain sentences, a table where it helps, and the reasons rather than what the code says by itself.

## Commands

RaindropCrypto and RaindropServer have to be beside this folder. [Building](docs/building.md) says what each system needs.

```bash
rustup toolchain install                     # once: the pinned Rust and all targets
tool/test-server.sh                          # once, and after the server changes: the tests' server
cargo build -p raindrop_media                # before anything that makes calls, and after changing the engine
cargo test -p raindrop_core                  # the logic
cargo test -p raindrop_app                   # every screen, without a UI
cargo test -p raindrop_desktop               # a walk through the Windows and Linux UI
cargo clippy --workspace --all-targets       # warnings are errors
cargo fmt                                    # never with --all, which formats RaindropCrypto as well
cargo run -p raindrop_desktop                # the Windows and Linux UI, on a Mac too
tool/check-system.sh                         # raindrop_system for Windows and Linux, on a Mac
cd apps/apple && xcodegen generate           # after changing project.yml; then Xcode or xcodebuild
cd apps/android && ./gradlew installDebug    # -Praindrop.abi=arm64-v8a builds one processor's core only
```

- **Tests that need a server or `livekit-server` skip themselves without it.** So look whether they ran.
- `cargo run -p raindrop_company` is a server with somebody on it who answers, to try an app with. The Mac's and the iPhone's
  walks use it ([how](docs/architecture.md#tests-against-real-servers)).
- After a change in RaindropProto run `tool/gen_protos.sh` and commit what it wrote. The same goes for `tool/icons/gen_icons.sh`
  after a change to the icon. Nothing generated is changed by hand.
- **Never run the real Mac app to try something out**: it uses the person's own keychain and identity. The tests keep their
  secrets in memory.

## Warnings are errors; no release with either

A release cannot be published while any system has a compilation error or a warning. Each language is set to fail on its own
([where](docs/ci-and-releases.md#warnings-are-errors)). Fix the cause in the same change. Never silence a warning, with
`#[allow]`, `@Suppress`, a pragma or a removed setting, to get a build through. Only third-party code is exempt.

What only one system compiles is only checked there, so build it there or let CI do it before calling it clean:
`gh workflow run ci.yml --ref <branch>`.

## How it is put together

[Architecture](docs/architecture.md) has the whole. In short:

| Crate | What belongs there |
|---|---|
| `raindrop_core` | All logic: servers, identity, encryption, messages, calls. It knows nothing of screens |
| `raindrop_app` | What every screen shows and does: wording, sorting, permissions, navigation |
| `raindrop_media` | The call engine, a library of its own. `raindrop_media_api` is what it and the core say to each other |
| `raindrop_system`, `raindrop_discovery`, `raindrop_window_sound`, `raindrop_browsers` | What Windows and Linux need of the system |
| `raindrop_proto` | Generated from RaindropProto |
| `apps/*` | They draw what `raindrop_app` hands them, and pass on what the person does |

**Rules that hold everywhere:**

- **Decide in Rust, draw in the UI.** If a UI compares, sorts, words or permits something, it belongs into `raindrop_app`. A
  new screen is a `Page` there, and no UI changes.
- **A new kind of row, or a new view, is drawn three times**: SwiftUI, Compose and Slint, in the same change.
- **An event is a notification, not the truth.** Make the `Updates` before the first read, and read again on every `Resync`.
- **Messages are read oldest first**, whichever channel is open. The key of a skipped message is gone for good.
- **Nothing that comes from the vault or from another device erases messages without the person's answer on this device.**
- **The pinned certificate holds for every connection.** The call engine opens none itself.
- **A call sends and plays nothing unencrypted**, where the server has encrypted calls. Pictures are VP8 and nothing else,
  because LiveKit leaves AV1 in the clear.
- **A notification or a push never says what was written.**
- **A lock's guard is never held across an `.await`**, and what may take long on a disk goes through `App::blocking`.
- What must not stop half way when a screen closes goes through `App::through`.
- The look is made of a few things: `Gap`, `Corner`, `Motion` and the palette. A drop is always a server, a ripple always
  somebody speaking, and the lamp's colour only what wants the person ([theming](docs/theming.md)).

**Three traps:**

- LiveKit and the encrypted store bring two cryptography libraries that corrupt each other in one program on Windows, Linux and
  Android. So nothing there may link `raindrop_media` ([why](docs/architecture.md#the-call-engine-is-a-library-of-its-own)).
- The vault and other formats are compared byte by byte between devices. `crates/raindrop_core/tests/samples` has what the
  client before this one wrote, and must stay readable and reproducible.
- Ids that are written to disk, such as those of the layout, the preferences and the keystore, are never renamed.

## What is missing

[Roadmap](docs/roadmap.md). Update it in the change that closes a gap, and the [parity list](docs/parity.md) when something was
seen working on a system for the first time.
