# Network layer

How the client talks to a server. All of it is in [`net`](../crates/raindrop_core/src/net), which knows nothing of
screens.

| File | What it does |
|---|---|
| [`tls.rs`](../crates/raindrop_core/src/net/tls.rs) | Decides whether this is the right server: `Pinner` |
| [`channel.rs`](../crates/raindrop_core/src/net/channel.rs) | One gRPC connection to one server: `ServerChannel` |
| [`api.rs`](../crates/raindrop_core/src/net/api.rs) | Every call that a server answers with one message: `Api` |
| [`events.rs`](../crates/raindrop_core/src/net/events.rs) | What a server pushes ([live updates](live-updates.md)) |
| [`socket.rs`](../crates/raindrop_core/src/net/socket.rs) | The signalling of a call |
| [`error.rs`](../crates/raindrop_core/src/error.rs) | What every failure becomes: `ApiError` |

## What goes over the wire

Everything is **gRPC**: HTTP/2 inside TLS, with the messages of [RaindropProto](../../RaindropProto/README.md)
(`raindrop.v1`). The one exception is a call's signalling, which is LiveKit's own web socket, relayed by the server
([voice](voice.md)). It gets the same certificate check, and is refused without TLS.

The Rust for it is generated into [`raindrop_proto`](../crates/raindrop_proto) and committed, so a build needs neither
`protoc` nor RaindropProto. After a change to RaindropProto run `tool/gen_protos.sh` and commit the result.

A new call is one line in the list in `api.rs`. Calls that stream (uploads, downloads, the events) are where they are
used.

## The connection

`ServerChannel` connects when it is first used, within 10 seconds, and again after a drop. `call` sends one message:

- The session token goes along as `authorization: Bearer <token>`. Nothing else is ever in the metadata, and nothing in
  an address.
- A call has 20 seconds.
- Any failure becomes an `ApiError`.

## Errors

A screen decides by `ApiError::code` and shows `message`.

| `code` | Whose it is |
|---|---|
| The server's (`username_taken`, `stale_epoch`, …) | The `reason` of a `google.rpc.ErrorInfo` with the domain `raindrop`. RaindropProto lists [all of them](../../RaindropProto/docs/errors.md) |
| `certificate_mismatch` | This client's: the pin refused the certificate |
| `network_error` | This client's: the server did not answer |
| `unimplemented` | The server has no such service |

`metadata` has what the server adds, such as `until` on a kick. `retry_after` is how long it asked to be left alone, with
`rate_limited`. The message already says so, so it is shown as it is. Only an upload that is resumed waits by itself.

## Trusting a server

A Raindrop server makes its own certificate unless its owner has another, so the system's trust is not enough. The
client works like SSH:

1. **The system's own trust comes first.** A certificate from an authority passes, also after it was renewed.
2. **Where that fails, the certificate has to be the pinned one.** The pin is the SHA-256 of the certificate, taken at
   the first connection. Every server gets one, also when the system trusts it. Without a pin, such a server would accept
   any certificate that somebody made themselves, on every connection. A first contact is held to the first certificate it
   was shown, also before that is kept anywhere.

`Pinner::refused` tells a refused certificate from a server that cannot be reached, which gRPC reports alike.

**Following a change.** An owner may replace a certificate on purpose. So the server's long-lived **identity key** is
pinned too ([`trust.rs`](../crates/raindrop_core/src/servers/trust.rs)). When a certificate does not match, the client
asks the server once who it is, over a connection that trusts nothing it says. It takes the new certificate only if the
**pinned** identity key signed it. Without such a key, or with any doubt, the mismatch stands. A renewed certificate that the
system trusts needs none of this to be accepted. The pin follows it when a session opens, again only if that key signed it, so
the old certificate is no longer accepted either.

At the first contact the client checks that the certificate the server names is the one it showed, and that its identity
key signed it. A server without an identity key is refused.

Android has no checker that works without Java, so there the trusted certificates are read from the system's folders.

Both sides of this are in the server's
[transport security](../../RaindropServer/docs/transport-security.md).
