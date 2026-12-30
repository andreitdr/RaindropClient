# Network layer

How the client talks to a server: the gRPC transport, error handling, certificate pinning and one API wrapper per
service. The code is in [`lib/core/network/`](../lib/core/network/). It is part of `core/`, so it knows nothing
about server rails, chat views or any other feature ([Architecture overview](architecture-overview.md)).

## Contents

- [What goes over the wire](#what-goes-over-the-wire)
- [The generated code](#the-generated-code)
  - [Regenerating it](#regenerating-it)
  - [Importing it](#importing-it)
  - [`Wire`: conversions](#wire-conversions)
- [The connection](#the-connection)
  - [`RaindropChannel`: the transport](#raindropchannel-the-transport)
  - [`ApiException`](#apiexception)
  - [`EventStream`: the push channel](#eventstream-the-push-channel)
- [Trusting a server](#trusting-a-server)
  - [`CertificatePinner`: trust-on-first-use](#certificatepinner-trust-on-first-use)
  - [`ServerTrust`: following a certificate change](#servertrust-following-a-certificate-change)
  - [`PinRegistry`: pins for LiveKit's sockets](#pinregistry-pins-for-livekits-sockets)
- [The per-domain API wrappers](#the-per-domain-api-wrappers)
- [Trying it without the app](#trying-it-without-the-app)
- [Related](#related)

## What goes over the wire

Everything this client says to a server is **gRPC**: HTTP/2 inside TLS, with protobuf messages defined in the
sibling [RaindropProto](../../RaindropProto/README.md) repository (`raindrop.v1`). There is no REST and no JSON.
The one exception is a call's signalling, which is LiveKit's own WebSocket relayed by the server
([Voice](voice.md)). [Wire format](wire-format.md) has the conventions.

## The generated code

[`lib/core/network/grpc/generated/`](../lib/core/network/grpc/generated/) holds the Dart that `protoc` generates
from RaindropProto: one client stub per service, and one class per message. It is **committed**, so `flutter run`
needs no generation step. The analyzer skips that folder.

### Regenerating it

After any change to RaindropProto, run [`tool/gen_protos.sh`](../tool/gen_protos.sh) and commit the result. The
script needs `protoc` and `dart pub global activate protoc_plugin` (25.x, which generates for the `protobuf` 6
runtime this app shares with `livekit_client`). It looks for RaindropProto beside RaindropClient, or where
`RAINDROP_PROTO_DIR` points.

Only Raindrop's own files are generated. The well-known types (`Timestamp`, `Duration`) come from
`package:protobuf`, and the `google.rpc` error details from `package:grpc`.

### Importing it

Import it through [`grpc/protocol.dart`](../lib/core/network/grpc/protocol.dart), always prefixed `as pb`. Several
generated names (`Channel`, `Member`, `Session`, `Role`) are also names of this app's own models.

### `Wire`: conversions

[`grpc/wire.dart`](../lib/core/network/grpc/wire.dart) holds the conversions every wrapper needs:

- times to UTC `DateTime`
- bytes to `Uint8List`
- the protocol's closed enums back to the **names** the app works with (`active`, `online`, `owner`, `file`,
  `uploading`, …)

The models and UI were written against names. An enum value newer than this build still becomes something each
feature can fall back on, usually the name `unknown`.

## The connection

### `RaindropChannel`: the transport

[`raindrop_channel.dart`](../lib/core/network/raindrop_channel.dart) is one gRPC connection to **one** server: TLS
only, with [the pin below](#trusting-a-server), and 10 s to connect. It knows nothing about users, sessions or
channels. The per-domain wrappers build their generated clients on its `channel`.

There are two ways to make one, and which it is decides what a missing pin means:

- `RaindropChannel.forServer({host, port, pinnedFingerprint})` is for a server in the list. `pinnedFingerprint` has to
  be given, and `null` means "only a certificate the system trusts".
- `RaindropChannel.firstContact({host, port})` is for a server the app has never spoken to (adding one, pairing,
  recovering), and for the probe that looks at a changed certificate. It accepts any certificate, and is held to that
  one when it reconnects.

The connections are opened by a small connector of its own (`_PinnedConnector`), through `CertificatePinner.connect`,
and handed to gRPC as an HTTP/2 transport (`package:http2`, which gRPC itself uses). gRPC's own connector only offers
`onBadCertificate`, which is never called for a certificate the system trusts, so the app would not learn which one
that was.

- `call(send, {token, timeout})` runs one unary call:
  - It attaches the session token as `authorization: Bearer <token>` metadata. Nothing else ever goes in metadata,
    and nothing goes in a URL.
  - It sets a deadline (20 s by default; none for streams).
  - It turns any failure into an `ApiException`.
- `stream(s)` does the same for a stream's failure.
- `options({token, timeout})` builds the call options for a streaming call.

### `ApiException`

[`api_exception.dart`](../lib/core/network/api_exception.dart) is what every failure becomes. UI code branches on
`.code` and shows `.message`.

**A refusal from the server** is a gRPC status whose `grpc-status-details-bin` trailer holds a
`google.rpc.ErrorInfo` with domain `raindrop`. Its `reason` becomes `.code` (`username_taken`,
`invalid_credentials`, `stale_epoch`, …; all are listed in RaindropProto's
[errors doc](../../RaindropProto/docs/errors.md)). The status message, written for people, becomes `.message`.

- `.metadata` (a map, empty by default) is the `ErrorInfo.metadata`.
- `.retryAfter` (a `Duration?`) is the `retry_delay` of a `google.rpc.RetryInfo` detail, when the server sent one.
- `.isRateLimited` is true for `rate_limited`: too many calls from this account or address. The server's message
  already says how long to wait ("Wait N seconds and try again"), so send failures and dialogs show it as it is.
  Only the resumed upload waits by itself ([Attachments](attachments.md)).

`RaindropChannel.translate` fills these in through `ApiException.reasonOf`, `metadataOf` and `retryAfterOf`. They
read the details by type name and field number, because package:grpc decodes the trailer with its own copy of
`error_details.proto`, which it does not export.

**A failure with no reason** is the transport's own:

- `certificate_mismatch`: the pinner refused the certificate. gRPC reports this and an unreachable server alike,
  as a failure to connect, so the pinner's `rejected` flag tells them apart.
- `network_error`: the server did not answer.
- `unimplemented`: the server has no such service. The voice roster takes it as "no voice here".
- `unknown_error`: any other status.

`.statusCode` is the gRPC status code, or 0 for a failure that never reached the server. It is for logs; `.code` is
the contract.

### `EventStream`: the push channel

[`event_stream.dart`](../lib/core/network/event_stream.dart) keeps one server's bidirectional
`EventService.Connect` stream open, heartbeating and reconnecting with backoff. It exposes a `Stream<ServerEvent>`
and a status. `ServerEvent` wraps the typed `pb.ServerEvent` and answers `type`, `userId` and `channelId` from
whichever `oneof` case it carries, so a feature filters first and then reads the case it wants. See
[Live updates](live-updates.md).

## Trusting a server

### `CertificatePinner`: trust-on-first-use

[`tls_pinning.dart`](../lib/core/network/tls_pinning.dart) implements the trust-on-first-use model the server
documents, in the style of SSH host keys. `connect` finishes the TLS handshake, looks at the certificate the server
presented, and closes the connection again, with nothing sent over it, when that certificate is not accepted:

| The certificate | Pinned before | Nothing pinned | First contact |
|---|---|---|---|
| The system trusts it | Accepted | Accepted | Accepted |
| It is the pinned one | Accepted | | |
| Anything else | Refused | Refused | Accepted, as the first one |

- **A certificate the system trusts** (from Let's Encrypt, say) is always accepted, so that its owner can renew it. It
  is recorded and pinned like any other. Without a pin, a server would be open to anybody on the network with a
  certificate they made themselves.
- **Nothing pinned is never "accept anything".** Builds before this was fixed did not pin a certificate the system
  trusted, so a server added by one has no pins. It is held to the system's trust, and
  [pinned then](#servertrust-following-a-certificate-change).
- **First contact** (`CertificatePinner.firstContact`) takes the first certificate it sees, and holds the channel to it
  from then on, also before anything is written to `SecureStore`. The channel a server was added over is the session's
  for the rest of the run, so it has to be as strict as one made from a stored pin.

What it records:

- `observedFingerprint` is the certificate last presented, accepted or not.
- `systemTrusts` says whether the system trusted that one by itself.
- `pinnedFingerprint` is the one the channel is held to: the stored pin, or else the first one accepted.
- `rejected` remembers whether the last certificate was refused.

The fingerprint is `sha256(cert.der)`, matching the server's own
`Convert.ToHexString(SHA256.HashData(certificate.RawData))`. It is compared case-insensitively after normalization. The
server's side of this is in its [Transport security doc](../../RaindropServer/docs/transport-security.md).

### `ServerTrust`: following a certificate change

[`server_trust.dart`](../lib/core/network/server_trust.dart) pins the server's long-lived **identity key** next to
the fingerprint, and uses it to follow a certificate the owner replaced on purpose. The server's side is in its
[Transport security doc](../../RaindropServer/docs/transport-security.md#the-server-identity-key-changing-the-certificate-without-breaking-pins).

- `verifyTlsBinding` checks the server's ECDSA P-256 signature (`r‖s`) over
  `"raindrop/tls-binding/v1\n" + fingerprint` with pointycastle. Malformed input returns `false` and never throws.
- `isConsistent(info, presented)` requires that the fingerprint `GetServerInfo` advertises is the certificate the
  handshake presented, and that the identity key signed it.
- `checkFirstContact(info, pinner)` requires that of a server the app meets for the first time, when adding one, pairing
  and recovering. It is not asked of a certificate the system trusts, which may be that of a proxy in front of the
  server.
- `settlePins` brings the stored pins up to what an accepted connection showed. `ConnectServerFlow.persist` calls it
  for a new server, and `ServerSessionController` each time a session opens. It asks the server for its info only when
  there is something to do:
  - With no certificate pinned, it pins the one presented.
  - With no identity key pinned, it pins the server's, if that key signed the certificate the server speaks of.
  - When a certificate the system trusts has taken the pinned one's place (a renewal), it pins the new one, if the
    pinned identity key signed it. Otherwise the pin stays as it is, and the new certificate is accepted only for as
    long as the system trusts it.
- `followCertificateChange` runs when a connection fails with `certificate_mismatch`:
  - It makes one unauthenticated `GetServerInfo` call over a probe channel that accepts any certificate.
  - It re-pins only if the **pinned** identity key signed the certificate that probe was presented.
  - With no identity key pinned, or with any check failing, the mismatch stands.

`ServerSessionController` calls `followCertificateChange`, then retries the restore once.

### `PinRegistry`: pins for LiveKit's sockets

The media of a call does not go through `RaindropChannel`. The voice engine (`core/voice/`) opens its own sockets,
so [`PinRegistry`](../lib/core/network/pin_registry.dart) and `PinnedHttpOverrides` install a process-wide
`HttpOverrides.global`. Where the system does not trust a certificate, it accepts exactly the fingerprints this client
has pinned, and nothing at all for an address without one. LiveKit's signalling socket to the server's relay therefore
gets the same pin as everything else. See [Voice](voice.md#how-a-call-is-carried).

## The per-domain API wrappers

| Wrapper | Service (`.proto`) | Doc |
|---|---|---|
| [`UsersApi`](../lib/core/network/users_api.dart) | `ServerService`, `UserService` (`server.proto`, `users.proto`) | [Connecting to a server](connecting-to-a-server.md), [Servers & sessions](servers-and-sessions.md) |
| [`ChannelsApi`](../lib/core/network/channels_api.dart) | `ChannelService` (`channels.proto`) | [Channels](channels.md) |
| [`RolesApi`](../lib/core/network/roles_api.dart) | `RoleService` (`roles.proto`) | [Roles](roles.md), [Channels](channels.md#creating-renaming-and-deleting) |
| [`MembersApi`](../lib/core/network/members_api.dart) | `MemberService` (`members.proto`) | [Members & presence](members-presence.md) |
| [`TextMessagesApi`](../lib/core/network/text_messages_api.dart) | `TextChannelService` (`text.proto`) | [Messages & chat](messages-chat.md) |
| [`AttachmentsApi`](../lib/core/network/attachments_api.dart) | `AttachmentService` (`attachments.proto`) | [Attachments](attachments.md) |
| [`VoiceApi`](../lib/core/network/voice_api.dart) | `VoiceService` (`voice.proto`): call control only | [Voice](voice.md) |
| [`E2eeApi`](../lib/core/network/e2ee_api.dart) | `DeviceService`, `DeliveryService` (`devices.proto`, `delivery.proto`) | [End-to-end encryption](crypto.md#e2eeapi) |
| [`NotificationsApi`](../lib/core/network/notifications_api.dart) | `NotificationService` (`notifications.proto`) | [Notifications](notifications.md) |

Notes on what they carry:

- **`UsersApi`**: `ServerInfo.registration` says whether a server is open or invite-only, `completeAuth(inviteCode:)`
  sends the code, and `Wire.userState` maps `removed`.
- **`ChannelsApi`**: channels, categories, order and topics, disappearing messages, direct channels and blocking.
- **`RolesApi`**: the caller's roles, the permission catalogue and role editing.
- **`MembersApi`**: the roster; `remove`, `unban`, `bans`, `createInvite`, `invites` and `revokeInvite`, with
  `RemovalKind`, `Ban`, `Invite` and `CreatedInvite`; and `setProfile` and `profiles` (`SealedProfile`, capability
  `members.profiles.v1`).
- **`TextMessagesApi`**: messages; `sendUpdate`, `deleteUpdate` and `updates` for edits and reactions
  (`MessageUpdate`, `MessageUpdatesPage`, capability `messages.updates.v1`); `notifyTyping` (capability `typing.v1`);
  `pin`, `unpin` and `pins`; and `report`, `reports` and `resolveReport`.
- **`AttachmentsApi`**: `upload` is a client stream of frames, `download` a server stream into a file.
- **`E2eeApi`**: only public keys and opaque blobs, as protobuf `bytes`.
- **`NotificationsApi`**: read markers, mutes, and registering a phone for pushes.

The models are plain Dart classes the UI works with, read from the protobuf messages by `fromProto` factories. The
method signatures (token first, then the request) are what the features call. A model that has a feature-layer UI model
built from it keeps a suffix (`Summary`, `Result`, `Page`) to stay distinct: `MemberSummary` → `Member`,
`ChannelSummary` → `Channel`.

One instance of each wrapper is built per connected server, as `late final` fields on
[`ServerSession`](servers-and-sessions.md#serversession-and-serversessioncontroller-the-live-connection). They share
that server's one `RaindropChannel`, and so one HTTP/2 connection, with every call and the event stream multiplexed
over it.

## Trying it without the app

The network layer depends on `grpc`, `http2`, `protobuf`, `crypto` and `pointycastle`, plus `SecureStore` for
`ServerTrust`.
[`test/integration/transport_test.dart`](../test/integration/transport_test.dart) drives it against a live server: the
handshake and the pin, error codes, and the event stream. It is the quickest way to check a change here:

```bash
RAINDROP_TEST_SERVER=localhost:5001 flutter test test/integration/transport_test.dart
```

There are no passwords to register with, so it signs its people up with a device key through
`test/integration/support/sign_up.dart`. The Rust library must therefore be built
(`cargo build -p raindrop_crypto_ffi` in `RaindropCrypto/`), or the test skips itself
([running the integration tests](crypto.md#running-the-integration-tests)).

[`test/integration/roles_test.dart`](../test/integration/roles_test.dart) does the same for `RolesApi` and needs a
fresh database ([Roles](roles.md#tests)).

Which certificates are accepted is tested without a server of its own, over real TLS on this machine:
[`test/core/network/tls_pinning_test.dart`](../test/core/network/tls_pinning_test.dart) for the channel and the voice
sockets, and `session_pins_test.dart`, `connect_server_flow_test.dart` and `recover_screen_test.dart` for the features
that pin. `test/support/fake_server.dart` answers the calls they make, and `test/support/test_certificates.dart` makes
certificates and an authority that the system trusts for the length of a test.

## Related

- [Connecting to a server](connecting-to-a-server.md): where a client's GUID, the fingerprint and the session token
  first come together.
- [Storage](storage.md): where the pinned fingerprint and session token are kept.
- [Wire format](wire-format.md): protobuf, and the encrypted payload inside messages.
