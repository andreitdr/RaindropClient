# Channels

This page covers a server's channel list in the client: how it is fetched and kept current, the `Channel`
model, which channel is selected, the sidebar that draws it all, and direct messages.

The feature folder is [`lib/features/channels/`](../lib/features/channels/). For the server's side, see
[Channels](../../RaindropServer/docs/channels.md).

## Contents

- [The channel list](#the-channel-list)
  - [Fetching and following](#fetching-and-following)
  - [Creating, renaming and deleting](#creating-renaming-and-deleting)
- [`Channel`: the model the UI reads](#channel-the-model-the-ui-reads)
  - [Sections](#sections)
- [Order, categories and topics](#order-categories-and-topics)
- [Selection](#selection)
- [`ChannelSidebar`](#channelsidebar)
  - [Header and footer](#header-and-footer)
  - [What a channel row shows](#what-a-channel-row-shows)
  - [Creating a channel](#creating-a-channel)
  - [The channel menu](#the-channel-menu)
  - [Arranging](#arranging)
  - [The name and text dialogs](#the-name-and-text-dialogs)
- [Direct messages](#direct-messages)
  - [Opening one](#opening-one)
  - [In the sidebar and the chat](#in-the-sidebar-and-the-chat)
  - [Who can see it, and blocking](#who-can-see-it-and-blocking)
- [Related](#related)

## The channel list

### Fetching and following

[`ChannelsController`](../lib/features/channels/controllers/channels_controller.dart) (`channelsProvider`,
`AsyncNotifierProvider.family<..., List<Channel>, String>` keyed by `serverId`) fetches
`ChannelService.ListChannels` once per server and then follows the [event stream](live-updates.md):

| Event | What it does |
|---|---|
| `channel.created`, `channel.renamed`, `channel.updated` (a new topic) | Adds or replaces the channel |
| `channel.deleted` | Removes it |
| `channel.layout` | Replaces the categories and every channel's place |
| Any `role.*`, and `member.roles` | Re-reads the list |

The server sends each member the channel with their own `your_permissions`, so an event carries exactly the
row a re-read would give. A role change can alter which channels this account sees and what it may do in them.
Working that out here would mean copying the server's resolver, so the list is read again instead.

The list is also re-read after every reconnect. It has no fallback poll, since it changes rarely. It is
fetched again whenever `serverSessionProvider` changes, so signing out empties it and signing back in refills
it. `.refresh()` forces a read.

### Creating, renaming and deleting

The same controller has the writes `create(name)`, `rename(id, name)` and `delete(id)`, which call
`ChannelsApi.create/rename/delete`. Each folds the server's answer into the list itself and throws the
server's `ApiException` for the caller to show. The server also pushes the `channel.*` event back to the
member who caused the change. That echo merges on id (`_applyTo`), so a channel cannot show twice. A deleted
channel that was selected needs no handling, because `resolveChannel` already falls back to another one (see
[Selection](#selection)).

What a member may do arrives in two ways:

- **Per channel**, in `yourPermissions`: `rename_channels`, `delete_channels` and `manage_messages`. These come
  from the caller's roles alone. Creating a channel grants its creator nothing extra.
- **Server-wide**: `create_channels` is not about any channel, and a server with no channels has nowhere to
  report it. So it is read from `RoleService.GetMyRoles` by
  [`serverPermissionsProvider`](../lib/features/servers/controllers/server_permissions.dart) (`RolesApi`),
  which re-reads on `role.*` and `member.roles` events. Until it is known it reads as "may not", so the button
  stays hidden and is never offered and then refused.

## `Channel`: the model the UI reads

[`channel.dart`](../lib/features/channels/models/channel.dart) reduces the server's `ChannelSummary` to what
the sidebar and chat pane need:

| Field | What it is |
|---|---|
| `id`, `name`, `type` | `type` is `ChannelType.text`, `.voice` or `.unknown` |
| `canSendMessages` | Resolved from `yourPermissions` (see the server's [Roles & permissions](../../RaindropServer/docs/roles-and-permissions.md)). When it is false the composer is disabled, so nobody learns it from a 403 on sending |
| `canAttachFiles` | Whether we may add files here (`attach_files`); see [Attachments](attachments.md#sending) |
| `canRename`, `canDelete` | Whether the sidebar offers rename and delete for this channel |
| `canManageMessages` | Whether we may delete other members' messages here (`manage_messages`). Deleting our own needs no permission, so this never gates that; see [Deleting a message](messages-chat.md#deleting-a-message) |
| `canConnect`, `canSpeak` | For a voice channel, whether we may join its call and whether we would be heard in it (`connect`, `speak`); see [Voice](voice.md) |
| `position`, `categoryId`, `topic` | Where the server puts it, the category it is in and what it is about (the last two null for none) |
| `participantIds`, `isDirect`, `otherParticipant` | For a [direct message](#direct-messages), its two members and which is the other one. The server's type `direct` arrives as `ChannelType.text` |
| `disappearAfter`, `canSetDisappearing` | How long its messages last before they [disappear](messages-chat.md#disappearing-messages) (null for no timer), and whether we may change that: a text channel with `manage_messages`, or a direct channel we are in |

A type added to a newer server than this build arrives as `ChannelType.unknown`. It is listed greyed out in
the sidebar and does not crash it.

### Sections

`arrangeChannels` puts a list in the server's order: channels in no category first, then each category's, each
by position and then name. `sectionsOf` turns that into the sidebar's `ChannelSection`s:

1. The channels in no category, grouped by type (`Text channels`, `Voice channels`, `Other`). A type with no
   channels is dropped, unless `alwaysShowText` or `alwaysShowVoice` is set. The sidebar sets both for a member
   who may create channels, so that the "+" for each kind has a heading to sit on.
2. Every category, empty or not, with its channels of any type.

Direct channels are in none of these. `sectionsOf` and `moveChannel` leave them out, and `directChannels` lists
them.

## Order, categories and topics

These need the capability `channels.layout.v1` (`channelLayoutCapability`); see the server's
[Channels](../../RaindropServer/docs/channels.md#order-categories-and-topics). A server without it has no
categories and its channels are ordered by name.

**Permission.** Moving channels and managing categories needs `rename_channels` server-wide, read from
`serverPermissionsProvider` (`canArrangeChannels`). There is no permission of its own for it. A channel's topic
needs `rename_channels` in that channel (`canRename`). Without the capability or the permission the sidebar
offers none of it.

**API.** `ChannelsApi` has `setTopic`, `arrange`, `createCategory`, `renameCategory` and `deleteCategory`.
`ChannelList` carries the categories beside the channels, and `channelCategoriesProvider` (per server) gives
them in order.

**Controller.** `ChannelsController` has `setTopic`, `move` (a channel to a category and place),
`createCategory`, `renameCategory`, `deleteCategory` and `moveCategory` (up or down by one). `move` is
optimistic: the list changes at once and goes back if the server refuses. `moveCategory` waits for the server.
The `channel.layout` event and the re-read after a reconnect settle the rest.

**Topics.** The topic shows beside the channel name in the chat's top bar, on one line, and tapping it shows
all of it. A topic is at most 1024 characters and a category name at most 64. The server can read both, like
channel names.

## Selection

[`SelectedChannelController`](../lib/features/channels/controllers/selected_channel_controller.dart)
(`selectedChannelIdProvider`) holds only the channel id the person chose, not the resolved `Channel`. That id
might belong to another server, or to a channel that has since been deleted.

`resolveChannel(channels, selectedId)` turns the id into the channel to draw: the selected one if it is still
there, otherwise the first text channel, otherwise the first channel of any kind, or `null` if there is nothing
but direct messages. `HomeShell` calls it on every build (see [Architecture overview](architecture-overview.md)).

It never picks a [direct channel](#direct-messages) by itself. One that has just appeared is still being set up
by whoever opened it, and joining its encryption before they add this device would leave their first message
unreadable here.

Selecting a voice channel opens the [voice view](voice.md#ui) in place of the chat pane. It never joins the
call by itself.

## `ChannelSidebar`

[`channel_sidebar.dart`](../lib/features/channels/widgets/channel_sidebar.dart) is the second pane of the shell:
the active server's name, the channel list in its sections, and a footer that is always there.

### Header and footer

Tapping the server's name opens that server's settings (`/servers/:serverId/settings`). For an administrator, a
small flag and the number of open reports stand beside the name, hidden at zero (`OpenReportsBadge`, see
[Reported messages](members-presence.md#reported-messages)). A long server name is cut short before it.

The footer shows the signed-in person: their avatar with an online dot, and their username. The username comes
from `ownUsernameProvider`, so it follows a [rename](members-presence.md#changing-your-username). Tapping the
avatar opens *Your profile*. Under the name is a row of buttons, a [layout](layout.md) slot
(`MainSlots.userPanel`) that holds mute, deafen, camera and User settings by default. Above the person,
`VoiceConnectionBar` shows the call this client is in.

### What a channel row shows

- **Unread and muted.** On a server with `notifications.v1`, an unread text channel has a dot and a bold name.
  A muted one has a dimmed name and a crossed-out bell, and never shows as unread. See
  [Notifications](notifications.md#showing-it).
- **Who is in each call.** Every voice channel lists its call's participants underneath (from
  `voiceRosterProvider`), with their mute and deafen icons. A right-click or a long press on one opens the
  [member menu](voice.md#ui).

### Creating a channel

A "+" on the *Text channels* and *Voice channels* headings shows only when the account has `create_channels`.
Both headings are then shown even when empty. `ChannelsController.create(name, type:)` passes the kind through.
Creating selects the new channel and, in the narrow layout, closes the drawer over it.

A server with no channels at all shows an empty state. It offers "Create a text channel" and "Create a voice
channel" to a member who may, and otherwise says someone with permission has to make one.

### The channel menu

The menu is reached the way each platform reaches one, decided by `isDesktopPlatform`: a "…" button on hover
and a right-click on desktop, a long press on touch. It offers only what applies, and a channel with nothing to
offer has no menu at all (a voice channel without the permissions below, or a text channel without them on a
server without notifications).

| Entry | When |
|---|---|
| **Mark as read** | A text channel, with `notifications.v1`. Disabled when nothing is unread |
| **Mute channel…** or **Unmute channel** | The same. Muting offers 15 minutes, 1 hour, 8 hours, 24 hours or until turned back on. Unmute says when the mute would end, and the mute entry says so when the whole server is muted |
| Rename, delete | `canRename`, `canDelete` |
| **Edit topic…** | A text channel with `canRename`, and `channels.layout.v1` |
| **Move up**, **Move down**, **Move to category…** | See [Arranging](#arranging) |
| **Disappearing messages…** | `canSetDisappearing`, and `messages.disappearing.v1`. Opens the dialog described in [Disappearing messages](messages-chat.md#disappearing-messages) and calls `ChannelsController.setDisappearing` |

Delete confirms with `showAdaptiveConfirm`. For a text channel the dialog says the server owner keeps a copy of
any messages sent before end-to-end encryption; encrypted ones leave nothing readable behind (see the server's
[deleted-message archive](../../RaindropServer/docs/messages.md#the-deleted-message-archive)). For a voice
channel it says that deleting it ends its call.

### Arranging

This is for a member with `rename_channels` on a server with `channels.layout.v1`. The channel menu gets
**Move up** and **Move down**, and **Move to category…** when there are categories. A category heading has a menu
with **Rename category**, **Move up**, **Move down** and **Delete category** (its channels stay, in no category).
A **New category** button adds one.

On desktop a channel can also be dragged. Dropped on another channel it goes just before that one, and dropped
on a heading it goes to the end there. On a phone a long press opens the channel menu, so dragging is desktop
only and phones use the menu.

Channels in no category are grouped by type, so a channel there moves only among its own type.

### The name and text dialogs

Create and rename share the name dialog
([`channel_name_dialog.dart`](../lib/features/channels/widgets/channel_name_dialog.dart)). It checks the name
first with `validateChannelName` ([`channel_name.dart`](../lib/features/channels/models/channel_name.dart)), a
copy of the server's `ChannelNamePolicy` that is there only for the UX: 2 to 64 characters, letters, digits and
`_ . -`, starting and ending with a letter or digit. Whatever the server refuses shows under the field, and the
dialog stays open so the name can be corrected. The usual refusal is `channel_name_taken`, which only the server
can know.

Category names and topics are typed in
[`text_entry_dialog.dart`](../lib/features/channels/widgets/text_entry_dialog.dart), which behaves the same way.

## Direct messages

On a server with `channels.direct.v1`, a member can write privately to another. The server does not advertise it
when its owner has turned direct messages off. The code is in
[`channel_label.dart`](../lib/features/channels/widgets/channel_label.dart) and
[`direct_actions.dart`](../lib/features/channels/widgets/direct_actions.dart). For the server's side, see
[Direct messages](../../RaindropServer/docs/channels.md#direct-messages).

### Opening one

The [member sheet](members-presence.md#messaging-and-blocking) has **Message**, which calls
`ChannelsController.openDirect` (`ChannelService.OpenDirect`), selects the channel and closes the member drawer.
The channel is made the first time and is the same one after that.

A server with only direct messages shows "There are no channels on this server yet. Your direct messages are in
the list.", since none is opened by itself.

### In the sidebar and the chat

Direct channels have their own **Direct messages** section, under the other channels, once there is at least one.
Each tile is named after the other member (`@name`), never the reserved channel name. Its menu has
**Mark as read**, the mute entry and, on a server with disappearing messages, **Disappearing messages…**. Nobody
renames, deletes or arranges a direct channel. Unread dots and mutes work as for any text channel.

In the chat, the title, composer hint, search and pins panel say `@name` (`channelTitle`, `channelLabel` and
`channelIcon`). There is no pins button, since nobody moderates a direct message.

Older apps list a direct channel as an unknown type.

### Who can see it, and blocking

Only its two members can see a direct channel. The server's owner and administrators cannot list, read, send to
or join it, and are not pushed it. The server decides this, and the app only shows what it is sent.

`ChannelsApi` has `block`, `unblock` and `blocked`, and `blockedMembersProvider` holds the list. Neither member
can post in their direct channel while either has blocked the other, and the other is not told. The composer is
then disabled through `canSendMessages`, as in any channel without `send_messages`. The same happens on a server
that has turned direct messages off.

## Related

- [Messages & chat](messages-chat.md): what happens once a channel is selected.
- [Notifications](notifications.md): the unread dot, mute and mark as read.
- [Voice](voice.md): what a voice channel opens.
- [Roadmap](roadmap.md): what is still missing.
