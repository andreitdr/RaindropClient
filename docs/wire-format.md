# Wire format

There is one wire format: **protobuf over gRPC**, defined in RaindropProto (`raindrop/v1/*.proto`; see its
[conventions](../../RaindropProto/docs/conventions.md)). This page covers what the client relies on from it, and
the encrypted payload inside messages.

Every call, response, event and error this client exchanges with a server is a protobuf message on an HTTP/2
connection inside TLS. The client once spoke JSON over REST and a JSON WebSocket. Both are gone, together with
`dio`. The one connection that is not gRPC is a call's signalling: LiveKit's own WebSocket, relayed by the server,
with LiveKit's protobuf inside ([Voice](voice.md)).

## Contents

- [What the client relies on](#what-the-client-relies-on)
- [Inside an end-to-end encrypted message](#inside-an-end-to-end-encrypted-message)
  - [Version 2](#version-2)
  - [Version 1](#version-1)
  - [Newer or unreadable payloads](#newer-or-unreadable-payloads)
  - [The attestation](#the-attestation)
- [Related](#related)

## What the client relies on

- **UUIDs are lower-case strings.** Device certificates and attestations sign them as text.
- **Times are `Timestamp`s.** [`Wire.time`](../lib/core/network/grpc/wire.dart) reads them as UTC.
- **Crypto blobs are `bytes`.** There is no base64 on the wire.
- **Open sets stay strings**: permissions, channel types, voice leave reasons, capabilities and payload types. A
  name this build does not know is ignored.
- **Closed sets are enums**: presence, user state, role kind, attachment kind, upload state and screen share kind.
  `Wire` turns each one back into the name the app works with.
- **Absent versus empty** is carried by `optional` fields and wrapper messages. For example, a report's
  `attested_files` is present only for a message with files, which is what makes its attestation v2.
- **Errors are statuses** with an `ErrorInfo.reason`; see [Network layer](network-layer.md#apiexception).

## Inside an end-to-end encrypted message

The plaintext that MLS encrypts is protobuf too. It is `MessagePayload`
([`message_payload.dart`](../lib/core/crypto/message_payload.dart)), from RaindropProto's `payload.proto`, and
only clients ever see it. [End-to-end encryption](crypto.md) covers what encrypts it.

### Version 2

This build writes version 2: the byte `0x02` followed by a `raindrop.v1.MessagePayload`. It holds:

- the type, the body, the client message id, the send time and the attestation
- the files of a `files` message
- `target_message_id`: the message a reply is to, or the one an `edit` or `reaction` update changes
- `mentions`: the members the body mentions, as user id, start and length in UTF-16 code units. The server never
  sees them.
- `profile_key`: the sender's 32-byte profile key (field 9). It is on text and files messages only, never on
  updates, and is not part of the attestation.

### Version 1

Version 1 was MessagePack (`{v: 1, t, b, c, s, x: {f}, a}`). Its first byte is always a map marker, never `0x02`,
so `tryDecode` tells the two apart from that one byte. Version 1 is still read, so history and cached messages
from before the switch decrypt as they did. `msgpack_dart` stays a dependency for that alone.

### Newer or unreadable payloads

A newer version is not guessed at. A first byte above `0x02` decodes to null and is shown as a placeholder, the
same as garbage. So is a payload whose send time is out of range.

### The attestation

The attestation bytes are built from fields and not from either encoding (`attestationBytes`), so a report's proof
is the same in both versions and the server checks it unchanged. Readers check it too and hide what could not be
reported, so a new way of attesting needs a new payload type
([Messages & chat](messages-chat.md#end-to-end-encryption)).

## Related

- [Network layer](network-layer.md): the transport and the generated code.
- [End-to-end encryption](crypto.md): what encrypts the payload.
