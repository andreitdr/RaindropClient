# Live updates (the event stream)

The client sends through ordinary gRPC calls (posting a message is `TextChannelService.SendEncryptedMessage`)
and receives everything over the server's event stream. This page covers that stream, how the client keeps
it open, and how each controller follows it.

The stream is `EventService.Connect`, a bidirectional gRPC stream. The server pushes every change this
account may see, whether it came from this client, the person's other devices or any other member. So a
message shows up for everyone as the server accepts it, a deletion turns into a tombstone in place, a
renamed channel is renamed in the sidebar, and the roster follows logins, all without waiting on a poll. For
the server's side, see [Events](../../RaindropServer/docs/events.md).

## Contents

- [The pieces](#the-pieces)
  - [`EventStream`: one reconnecting stream](#eventstream-one-reconnecting-stream)
  - [How a stream ends](#how-a-stream-ends)
  - [`serverEventsProvider`: one per signed-in server](#servereventsprovider-one-per-signed-in-server)
  - [Coming back from the background](#coming-back-from-the-background)
  - [`LiveSync`: how a controller follows the stream](#livesync-how-a-controller-follows-the-stream)
- [Who follows what](#who-follows-what)
- [Per-build flags in Riverpod](#per-build-flags-in-riverpod)
- [Related](#related)

## The pieces

```
core/network/event_stream.dart   EventStream: one reconnecting, heartbeating stream; ServerEvent
features/servers/controllers/
  server_events.dart             serverEventsProvider(serverId): one stream per signed-in server
  server_presence.dart           openedServersProvider: the servers the person has opened this run
  live_sync.dart                 LiveSync: what each controller uses to follow it
```

### `EventStream`: one reconnecting stream

`EventStream` lives in `core/`, so it knows nothing about chat or rosters. It uses the server's one
`RaindropChannel`: the same pinned HTTP/2 connection as every call, with the token as `authorization`
metadata (see [Network layer](network-layer.md)).

**Events.** Every event arrives as a `ServerEvent` on `events`, `ready` included. A `ServerEvent` wraps the
typed `pb.ServerEvent` and answers `type`, `userId` and `channelId` from whichever `oneof` case it carries.
The `type` is the name the server publishes under (`message.created`, `e2ee.handshake`, …), so a feature's
`switch` reads like the server's docs. A feature filters on those three, then reads its case
(`event.proto.messageCreated`) with the same `fromProto` its wrapper uses for a call's answer.

A `oneof` case this build does not know reads as `unknown` and is ignored. A server plugin's event arrives as
`plugin`, with the plugin's own name as its `type`. A newer server, or a plugin, can therefore add events
without breaking this client.

**Heartbeats.** After each `ready` the client sends a `Heartbeat` every `ready.heartbeat_interval` (20 s,
which is also what it uses if `ready` gives none). The server ends a stream it stops hearing from as
`connection_lost`, and that member then reads as offline. This is how presence notices a client that was
killed and never closed its stream.

**Resubscribing.** `resubscribe()` asks for a fresh `ready` on the open stream, so that every screen
re-reads without the stream being torn down.

**Visibility.** A stream opened with the request header `raindrop-presence: hidden` hears everything but does
not make this member online. `EventStream(visible: false)` opens one, `setVisible(bool)` changes it on the
open stream by sending `SetPresence`, and `visible` says which it is. `presenceSupported` has to be true
first: a server without `notifications.v1` ends a stream that sends a frame it does not know
(`invalid_frame`), and counts every stream as visible anyway.

**Status.** `statusChanges` reports an `EventStreamStatus`: `connecting`, then `live` on `ready`, then
`disconnected` on a drop, and round again. `sessionEnded` and `closed` are final.

### How a stream ends

Most endings are drops: `server_stopping`, `too_slow`, `connection_lost`, a network failure. The stream then
reconnects with exponential backoff (1 s, 2 s, 4 s … capped at 30 s), and the backoff resets after each
`ready`. The actual wait is between half and all of that time, chosen at random, so a server that has just
restarted is not hit by every client in the same instant.

It stops at `sessionEnded`, because retrying with a dead token cannot work. The `ErrorInfo.reason` is then
one of:

- `session_ended`, when an open stream's session ends;
- `invalid_session` or `missing_token`, when the stream is refused at the start;
- `removed_from_server`, when a moderator kicked or banned this member. Signing in again fails with
  `banned`, which [`SignInPane`](servers-and-sessions.md#when-signing-in-needs-the-person) explains.

### `serverEventsProvider`: one per signed-in server

`Provider.family<EventStream?, String>` keyed by `serverId`, built from the server's `ServerSession` and null
when not signed in there. It is not `autoDispose`: it stays open for as long as the session does, whether or
not a pane showing that server is on screen. A new session (a fresh login, a new token) is a new stream.

Every server is followed, on screen or not, so that its unread dot and its notifications arrive. A server's
stream is hidden until the person has opened that server this run. `openedServersProvider` (in
`server_presence.dart`) holds the ones they have, and a server stays in it for the rest of the run. So a
server shows the member online only once opened, and following it in the background does not announce them.

The provider opens the stream hidden or visible to match, sets `presenceSupported` from the server's
capabilities once they are known, and calls `setVisible` whenever `openedServersProvider` changes. See
[Notifications](notifications.md) and [Members & presence](members-presence.md#presence-and-hidden-streams).

When the stream reports `sessionEnded`, the provider invalidates `serverSessionProvider(serverId)`.
Re-resolving the session calls `UserService.GetMe`, finds the token gone, and signs in again with the device
key (see [Servers & sessions](servers-and-sessions.md)). This is what happens after a server restart, which
forgets every session: the stream backs off while the server is down, is refused as `invalid_session` when it
is back, and the client signs in again without asking the person anything.

### Coming back from the background

Anything could have changed while the app was not looking (a phone locked, a laptop asleep), even if the
stream survived. So `serverEventsProvider` registers an `AppLifecycleListener` whose `onResume` calls
`EventStream.resubscribe()`. The fresh `ready` is every feature's cue to re-read, since the server replays
nothing.

Nothing is torn down, and the call does nothing while the stream is not open, because a stream that is down
is already reconnecting. Desktop windows are never suspended, so there it is cheap and rarely matters. See
[Android and iOS](mobile.md).

### `LiveSync`: how a controller follows the stream

A controller that shows server state constructs a `LiveSync` in `build` and hands it three things:

| | Called |
|---|---|
| `onEvent` | For every event except `ready`. The controller picks out the ones it cares about |
| `resync` | On every `ready`, so after each connect and reconnect, and as the fallback poll |
| `fallbackPoll` | Optional: how often to poll, only while the stream is not live or there is none |

Two rules keep this correct:

- **Re-read after every `ready`.** The server replays nothing, so what changed while the stream was down is
  only picked up by reading it again. Reading after `ready` leaves no gap, because anything that changes from
  that point on arrives as an event.
- **Subscribe before the first read.** Each controller creates its `LiveSync` before its initial fetch and
  holds the events that arrive meanwhile in an `_early` list, which it folds into the result. An event that
  lands while the first page is in flight is not lost.

The fallback poll keeps the client current on a network that drops long-lived connections, or while a server
restarts. The stream keeps retrying in the background, and the poll stops as soon as it goes live.

## Who follows what

| Controller | Events | On `ready` | Fallback poll |
|---|---|---|---|
| `ChatController` ([Messages & chat](messages-chat.md)) | `message.created`, `message.deleted`, `message.updated`, `message.update_removed` for its channel | re-read newest page | 3 s |
| `typingProvider` ([Typing](messages-chat.md#typing)) | `typing` for its channel; `message.created` ends its author's | none | none |
| `pinsProvider` ([Pinned messages](messages-chat.md#pinned-messages)) | `pins.updated` for its channel re-reads the pins | re-read | none |
| `ChannelGroups` ([End-to-end encryption](messages-chat.md#end-to-end-encryption)) | `message.*` to decrypt in order; `e2ee.*` for the groups | catch up | none |
| `ChannelsController` ([Channels](channels.md)) | `channel.created`, `.renamed`, `.updated`, `.deleted`; `channel.layout` replaces the categories and places; `role.*` and `member.roles` re-read | re-read list | none |
| `serverPermissionsProvider` ([Channels](channels.md#creating-renaming-and-deleting)) | `role.*` and `member.roles` re-read what this account may do server-wide | re-read | none |
| Role providers ([Roles](roles.md#controllers)) | `role.*` and `member.roles` re-read | re-read | none |
| `MembersController` ([Members & presence](members-presence.md)) | `member.joined`, `.renamed`, `.left`, `.presence` | re-read roster | 15 s |
| `profilesProvider` ([Profiles](members-presence.md#profiles)) | `member.profile` fetches that member's | fetch those that changed | none |
| `userLookupProvider` ([Author names](messages-chat.md#resolving-author-names)) | `member.renamed`, `.left`, `.joined` for that UUID look it up again | none | none |
| `reportsProvider` ([Reported messages](members-presence.md#reported-messages)) | `message.reported` and `message.report_updated` merge the report into the tab | re-read the first page | none |
| `notificationStateProvider` ([Notifications](notifications.md#notificationstateprovider)) | `message.created`, `message.deleted`, `notifications.read_markers`, `notifications.mute`; `channel.created`, `channel.deleted`, `member.roles`, `role.updated` and `role.deleted` re-read | re-read the state | 30 s |
| `voiceRosterProvider` ([Voice](voice.md#state)) | `voice.state` (upsert), `voice.left` (remove), `channel.deleted` (drop the call); `role.*` and `member.roles` re-read | re-read | 15 s |
| `voiceCallProvider` ([Voice](voice.md#state)) | `voice.state` and `voice.left` about this client in its call: a moderator's mute, or the call ending with a reason | none | none |

`typingProvider`, `userLookupProvider` and `voiceCallProvider` listen to the stream directly, without a
`LiveSync`.

Every event carries state, not a change: the whole message, the tombstone, the channel with this account's
own permissions. Applying one twice, or one that a re-read already reflected, changes nothing, so an event
and a re-read may safely overlap.

## Per-build flags in Riverpod

Riverpod reuses a notifier instance when its provider rebuilds, for a new session for example. Every
per-build field (`_loaded`, `_early`, `_disposed`) is therefore reset at the top of `build`. `_disposed` used
to be set by the first rebuild's `onDispose` and never cleared, which would have silently dropped every later
re-read.

## Related

- [Events](../../RaindropServer/docs/events.md) on the server: every event, how a stream ends, and what the
  server guarantees.
- [Network layer](network-layer.md): `RaindropChannel` and pinning.
- [Servers & sessions](servers-and-sessions.md): what the client does when a session has ended, and when that
  needs the person.
- [Android and iOS](mobile.md): why a phone needs `resubscribe()` at all.
- [Notifications](notifications.md): what the background streams are for.
