# RaindropClient documentation

One page for each part of the app, as it is today. Start with the [architecture](architecture.md).

## Using the code

- [Architecture](architecture.md): one core in Rust and three native UIs, how they talk, and how they are tested
- [Building](building.md) on each system, and [platforms](platforms.md): what differs between them
- [CI and releases](ci-and-releases.md)
- [Roadmap](roadmap.md), and the [parity list](parity.md): what was seen working where

## Servers and accounts

- [Connecting to a server](connecting-to-a-server.md): from an address to a session
- [Servers and sessions](servers-and-sessions.md): the list, opening a session, leaving and removing
- [Identity](identity.md): the person's devices, pairing, unlocking, recovery words, lost and stolen devices
- [Device sync](device-sync.md): how a person's devices keep each other the same
- [Storage](storage.md): what is kept, and where

## What people do

- [Channels](channels.md), [messages](messages-chat.md) and [files](attachments.md)
- [Calls](voice.md), and what shows [outside the window](background-and-live-calls.md)
- [Members](members-presence.md) and [roles](roles.md)
- [Notifications](notifications.md)
- [Settings](settings.md), [layout](layout.md), [theming](theming.md) and the [icon](app-icon.md)

## Talking to a server

- [Network layer](network-layer.md): the connection, whom to trust, errors
- [Live updates](live-updates.md): the stream of events
- [Encryption](crypto.md), and the [wire format](wire-format.md)

## Keeping it right

**A change and its page belong in the same commit.** What a call to the server means is in
[RaindropServer's docs](../../RaindropServer/docs/README.md), and the calls themselves in
[RaindropProto](../../RaindropProto/docs/README.md). A new page gets a line here.
