# Wire format

There is one: **protobuf over gRPC**, defined in RaindropProto (`raindrop/v1/*.proto`, with its
[conventions](../../RaindropProto/docs/conventions.md)). This page has what the client relies on, and what is inside an
encrypted message. The one connection that is not gRPC is a call's signalling ([voice](voice.md)).

## What the client relies on

- **UUIDs are lower-case strings.** Device certificates and attestations sign them as text.
- **Crypto blobs are `bytes`.** There is no base64 on the wire.
- **Open sets are strings**: permissions, channel types, reasons, capabilities and payload types. A name this version
  does not know is ignored.
- **Closed sets are enums.** A value this version does not know counts as the one that claims least, such as offline.
- **Absent is not empty.** `optional` fields and wrapper messages tell them apart. A report's `attested_files`, for
  example, is there only for a message with files, which is what makes its attestation version 2.
- **Errors are statuses** with a reason ([network layer](network-layer.md#errors)).

## Inside an encrypted message

What the encryption protects is `MessagePayload` of RaindropProto's `payload.proto`, which only clients ever see
([`payload.rs`](../crates/raindrop_core/src/messages/payload.rs)). A message is the byte `0x02` and then that:

- the type, the text, the message's own id, the time it was sent, and the attestation,
- the files of a message with files,
- `target_message_id`: what a reply answers, or what an edit or a reaction changes,
- `mentions`: whom the text mentions, by user id, start and length in UTF-16 units. The server never sees them,
- `profile_key`: the sender's key to their profile. Only on messages, never on edits and reactions, and not part of the
  attestation.

**Version 1** was MessagePack. Its first byte is never `0x02`, so one byte tells them apart. It is still read, for
messages from before.

**A newer version is not guessed at.** It is shown as a message that cannot be read, like one that is damaged or claims an
impossible time.

**The attestation** is built from the fields and not from either encoding, so a report proves the same in both versions.
Readers check it too and hide what could not be reported ([`proof.rs`](../crates/raindrop_core/src/messages/proof.rs)). So
a new way to attest needs a new payload type.
