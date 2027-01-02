# Channels

A server's channel list, and direct messages. The list is kept by
[`core/channels`](../crates/raindrop_core/src/channels) and shown by
[`sidebar.rs`](../crates/raindrop_app/src/server/sidebar.rs). The dialogs are in
[`screens/channels.rs`](../crates/raindrop_app/src/screens/channels.rs). The server's side is
[here](../../RaindropServer/docs/channels.md).

## Keeping the list

It is read once and then follows the [events](live-updates.md): `channel.*` adds, replaces or removes a channel, and
`channel.layout` replaces the categories and every channel's place. A role that changes may change which channels this
account sees, so the list is read again then. Working that out here would mean copying the server's rules.

What a member may do arrives in two ways:

- **For each channel** with the channel itself: writing, adding files, renaming, deleting, looking after messages, joining
  its call, speaking in it.
- **For the whole server**, as creating a channel is about none ([`permissions.rs`](../crates/raindrop_core/src/servers/permissions.rs)).
  Until it is known it counts as "no", so nothing is offered and then refused.

A channel of a kind that this version does not know is listed, greyed out.

## Which one is open

The one the person chose. When that is gone, the first text channel, else the first of any kind.

**A direct channel is never opened by itself.** One that has just appeared is still being set up by whoever opened it.
Joining its encryption before they add this device would leave their first message unreadable here.

Opening a voice channel shows who is in its call, and joins nothing.

## The sidebar

- **The server's name** opens the server's settings. For its administrators a flag beside it counts open reports.
- **Channels in no category** come first, by kind, then each category with its own. Whoever may create channels sees both
  kinds, also when there are none, as the "+" sits there.
- **Unread** is a dot and a bold name. A muted channel is dimmed, with a crossed-out bell, and never shows as unread.
- **A voice channel** lists who is in its call. A press on one opens [how they sound here](voice.md#each-member).
  On Apple a row there belongs to its category and channel as well as to the person, because SwiftUI's lazy stack does not
  draw a row again that moves from one to another.
- **At its foot** are the call this device is in, and the person with the way to their settings. Below the name
  are the buttons that the [layout](layout.md) puts there.

A channel's menu is behind a right-click or the "…" on a computer, and a long press on a phone. It offers only what
applies: mark as read, mute, rename, edit the topic, move, disappearing messages, delete.

**Names** are checked while they are typed: 2 to 64 characters, letters, digits and `_ . -`, a letter or digit at either
end. The server decides. What it refuses shows under the field, and the dialog stays open.

**Deleting** says what goes with it: a voice channel's call, and of a text channel that the server's owner keeps a copy of
messages from before encryption.

## Order, categories and topics

With `channels.layout.v1` and the right to rename channels. A channel is dragged onto another, to go before it, or onto a
heading, to go to its end. The menus do the same with *Move up*, *Move down* and *Move to category…*, which is the way on a
phone, where a long press opens the menu. Moving shows at once and goes back if the server refuses.

A topic shows beside the channel's name and opens in full when pressed. The server can read names and topics.

## Direct messages

With `channels.direct.v1`, which a server does not offer when its owner turned them off. *Message* on a member's card
opens the channel, which is made the first time and is the same one after that. They have a section of their own, each
named after the other member.

Only the two can see it. The server's owner and administrators cannot list, read or join it. Nobody looks after messages
there, so there are no pins.

**Blocking** somebody means that neither can write in it, until it is taken back. The other is not told.
