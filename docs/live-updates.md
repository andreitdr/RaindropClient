# Live updates

The client sends with ordinary calls, and hears everything over one stream per server: `EventService.Connect`. The server
pushes every change the person may see, whoever made it. Its side is in [events](../../RaindropServer/docs/events.md).

**An event is a notification, not the truth.** The server replays nothing, so whoever follows the stream also reads
again whenever something may have been missed.

## The stream

[`EventStream`](../crates/raindrop_core/src/net/events.rs) keeps it open for as long as the session lasts.

- **Heartbeats.** After each `ready` the client sends one every 20 seconds, or as often as `ready` says. A server that
  hears none ends the stream, and the person reads as offline. That is how others see that an app was killed.
- **After a drop** it connects again, waiting 1, 2, 4 seconds and so on up to 30. The real wait is somewhere between half
  and all of that, so a server that has just started is not met by everybody at once. The wait starts over after each
  `ready`.
- **When the session has ended** (`session_ended`, `invalid_session`, `missing_token`) the server is opened again with a
  new session, signed in with the device's key. Nobody is asked anything. This also happens after a server restarts.
- **When a moderator removed the person** (`removed_from_server`), signing in fails and the reason is shown.
- **An event this version does not know** is ignored, so newer servers and plugins may add their own.

**Hidden streams.** Every server is followed, whether it is open or not, so that its unread mark and its notifications
arrive. The person only reads as online where they have opened the server in this run. Until then the stream is hidden
(`raindrop-presence: hidden`), and opening the server shows it. A server without `notifications.v1` may not know that
change, so there the stream is opened again.

**Coming back.** A phone or a laptop that slept may have missed anything, even if the stream survived. So the client asks
for a new `ready` when the app comes back to the front.

## Following it

A feature takes `Updates` from the stream. It gives each event, and `Resync` whenever the feature has to read again:

- after every `ready`,
- when the feature fell behind,
- now and then while the stream is down, for those with a time below.

**Take the `Updates` before the first read.** What changes meanwhile then arrives as an event and is not lost.

Every event carries a state and not a step: the whole message, the channel with what this account may do there. Applying
one twice changes nothing.

| Who | Reads again while the stream is down |
|---|---|
| A conversation | every 3 s |
| The member list, who is in which call | every 15 s |
| What is unread and muted | every 30 s |
| Channels, roles, pins, reports, profiles, encryption groups | only after `ready` |

[`followed.rs`](../crates/raindrop_core/src/servers/followed.rs) has what most of them share: read, then keep current.

Some changes are shown before the server has them: a mute, what was read, a channel that was moved. Such a change holds
`Followed::ahead` until the server has answered. An answer to a question from before it would undo it, so that one is
thrown away and the question is asked again.
