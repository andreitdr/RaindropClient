# RaindropClient

The app for **Raindrop**, a chat platform that people host themselves. It runs on **macOS, Windows, Linux, iOS and Android**.

- It connects to any number of independent servers, each with its own pinned certificate and its own account.
- Messages, files and calls are **encrypted end to end** with MLS (RFC 9420). A server cannot read them.
- There are no passwords. A person has one identity, held by their devices.
- A person's devices keep each other's messages the same, directly over the network they share.

The app is one core in Rust with a native UI on each system: SwiftUI on Apple's, Jetpack Compose on Android, and Slint on
Windows and Linux.

| Repository | What it is |
|---|---|
| **RaindropClient** | The app |
| [RaindropCrypto](../RaindropCrypto) | The encryption, and the camera effects. The app does not build without it beside this folder |
| [RaindropServer](../RaindropServer) | The server |
| [RaindropProto](../RaindropProto) | What the two say to each other. The Rust made from it is committed here |

## Running it

With RaindropCrypto beside this folder, and [rustup](https://rustup.rs):

```bash
rustup toolchain install
```

| System | |
|---|---|
| macOS, iOS | `cd apps/apple && xcodegen generate && open Raindrop.xcodeproj` |
| Android | `cd apps/android && ./gradlew installDebug` |
| Windows, Linux | `cargo build -p raindrop_media`, then `cargo run -p raindrop_desktop` |

[Building](docs/building.md) says what each system needs. A server to connect to starts with
`dotnet run --project ServerCli` in RaindropServer, and listens on `https://localhost:5001`.

## Testing it

```bash
tool/test-server.sh   # once, and after the server changes: builds ../RaindropServer for the tests
cargo build -p raindrop_media
cargo test
cargo clippy --workspace --all-targets
```

Any warning is an error. The [architecture page](docs/architecture.md#tests-against-real-servers) says how the UIs are
tested, and [`docs/`](docs/README.md) has a page for everything else.
