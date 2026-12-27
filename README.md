# RaindropClient

The app for **Raindrop**, a decentralised, self-hosted chat platform. It is written in Flutter and runs on
**macOS, Windows, Linux, iOS and Android** (the web is not a target).

- It connects to any number of independent Raindrop servers. Each has its own pinned certificate, its own account
  for the person and its own encrypted store on the device.
- Messages, files and call media are **end-to-end encrypted** with MLS (RFC 9420). The app drives each channel's
  MLS group itself, through a Rust core compiled into the binary.
- There are no passwords. A person has one identity, held by their paired devices.
- A person's paired devices keep each other's message history the same, directly over the network they share, and
  their settings follow too.

## The Raindrop projects

Raindrop is four repositories, checked out side by side in one folder:

| Project | What it is |
|---|---|
| **RaindropClient** (this repo) | The app: servers, channels, chat, attachments, voice, layout and theming |
| [`../RaindropCrypto`](../RaindropCrypto) | The Rust end-to-end encryption core, compiled in by `native/raindrop_crypto_builder` |
| [`../RaindropServer`](../RaindropServer) | The self-hosted .NET backend. This app is its only client, so `lib/core/network/` must track its API exactly |
| [`../RaindropProto`](../RaindropProto) | The wire protocol both sides share. Its generated Dart is committed here, in `lib/core/network/grpc/generated/` |

RaindropCrypto has to be there: the app builds the crypto core from that folder and does not compile without it.
RaindropProto is needed only to [regenerate the protocol code](docs/network-layer.md#regenerating-it).

## Running it

You need:

- the Flutter SDK, with Dart 3.13.2 or newer (CI uses Flutter 3.47.2)
- `rustup` on `PATH`, for the crypto core

iOS and macOS use Swift Package Manager, so there is no CocoaPods. Building for macOS needs an Apple silicon Mac
and Xcode 27.3. **On Windows**, the crypto core's OpenSSL also needs Visual Studio's C++ workload, Strawberry Perl
and NASM, and Flutter needs Developer Mode. [Building on Windows](docs/building-on-windows.md) has the full list with
download links.

Install the pinned Rust toolchain and its targets once:

```bash
(cd ../RaindropCrypto/crates/raindrop_crypto_ffi && rustup toolchain install)
```

Then fetch the packages and run the app. Use `windows`, `linux`, or a device id from `flutter devices` in place of
`macos` on other platforms:

```bash
flutter pub get
flutter run -d macos
```

The first build takes a few minutes while SQLCipher and OpenMLS compile. For what each platform needs, see
[Crypto](docs/crypto.md#building) and, for phones, [Android and iOS](docs/mobile.md#building).

The app needs a server to connect to. To run one yourself, start it from `../RaindropServer`. It listens on
`https://localhost:5001`, and the app pins its self-signed certificate on the first connection:

```bash
dotnet run --project ServerCli
```

## Testing it

```bash
flutter analyze --fatal-infos --fatal-warnings
flutter test
```

CI runs the same two commands, and any warning fails it. Tests that need the real Rust library skip themselves until
it is built, which you do in `../RaindropCrypto`:

```bash
cargo build -p raindrop_crypto_ffi
```

The integration tests need that library and a live server with a fresh database, and skip themselves otherwise. Name
the server by host and port:

```bash
RAINDROP_TEST_SERVER=localhost:5097 flutter test test/integration
```

They run on a Mac only for now. Some of them each need a fresh database of their own; see
[Running the integration tests](docs/crypto.md#running-the-integration-tests).

## Documentation

[`docs/`](docs/README.md) has a page for each area of the app, and its index links to all of them. Good places to
start:

- [Architecture overview](docs/architecture-overview.md): the split between `core/` and `features/`
- [Roadmap](docs/roadmap.md): what is implemented, what is not, and what is not planned
- [Connecting to a server](docs/connecting-to-a-server.md) and
  [Servers & sessions](docs/servers-and-sessions.md)
- [Crypto](docs/crypto.md): the Rust core, the bridge, and what building it needs
- [Device sync](docs/device-sync.md): history for a newly paired device, and keeping devices the same
- [CI & releases](docs/ci-and-releases.md): the workflows and the packages they make

Changing a feature means changing its page in the same commit: a new screen, a changed controller, a new provider, a
new dependency, or a change to how the client talks to the server. If the change touches the server's API contract or
a crypto byte format, update that project's docs too.
