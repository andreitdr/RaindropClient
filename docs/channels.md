# Channels

Feature folder: [`lib/features/channels/`](../lib/features/channels/). Server-side reference:
[Channels](../../RaindropServer/docs/channels.md).

## Fetching the list

[`ChannelsController`](../lib/features/channels/controllers/channels_controller.dart)
(`channelsProvider`, `AsyncNotifierProvider.family<..., List<Channel>, String>` keyed by `serverId`)
fetches `ChannelService.ListChannels` once per server and then follows the [event stream](live-updates.md):
`channel.created`, `channel.renamed` and `channel.updated` (a new topic) upsert the channel (the server sends each member the channel
with *their own* `your_permissions`, so it is exactly the row a re-read would give), `channel.deleted`
removes it, `channel.layout` replaces the categories and every channel's place, and any `role.*` or `member.roles` event re-reads the list — a role change can change which
channels this account sees and what it may do in them, and working that out here would mean
re-deriving the server's resolver. The list is re-read after every reconnect; it has no fallback poll,
since it changes rarely and never polled before. It also re-fetches whenever the underlying
`serverSessionProvider` changes: signing out empties the list, signing back in refills it.
`.refresh()` still forces a read.

### Creating, renaming and deleting

The same controller has the three writes — `create(name)`, `rename(id, name)` and `delete(id)` — calling
`ChannelsApi.create/rename/delete`. Each folds the server's answer into the list itself and throws the
server's `ApiException` for the caller to show. The `channel.*` event the server then pushes back to the
member who caused the change merges on id (`_applyTo`), so the call's answer and the echo cannot leave a
channel showing twice. There is nothing to do for a deleted channel that was selected: `resolveChannel`
already falls back to another one (see [Selection](#selection)).

What a member may do arrives two ways, and the difference matters:

- **Per channel**, in `yourPermissions`: `rename_channels`, `delete_channels` and `manage_messages`. These
  come from the caller's roles alone: creating a channel grants its creator nothing extra.
- **Server-wide**: `create_channels` is not about any channel — and a server with no channels has nowhere
  to report it — so it is read once from `RoleService.GetMyRoles` by
  [`serverPermissionsProvider`](../lib/features/servers/controllers/server_permissions.dart)
  (`RolesApi`), which re-reads on `role.*` / `member.roles` events. Until it is known it reads as
  "may not", so the button stays hidden rather than being offered and
  refused.

## `Channel` — the model the UI reads

[`channel.dart`](../lib/features/channels/models/channel.dart) reduces the server's `ChannelSummary`
down to what the sidebar and chat pane actually need:

- `id`, `name`, `type` (`ChannelType.text` / `.voice` / `.unknown`)
- `canSendMessages` — resolved from `yourPermissions` (see the server's
  [Roles & permissions doc](../../RaindropServer/docs/roles-and-permissions.md)). **The composer is
  disabled client-side when this is false, rather than letting a send attempt fail with a 403** — see
  [Messages & chat](messages-chat.md).
- `canRename`, `canDelete` — whether the sidebar offers rename / delete for this channel.
- `canManageMessages` — whether we may delete *other* members' messages here (`manage_messages`). Deleting
  our own needs no permission, so this never gates that — see
  [Messages & chat](messages-chat.md#deleting-a-message).
- `canConnect`, `canSpeak` — for a voice channel, whether we may join its call and whether we would be
  heard in it (`connect`, `speak`). See [Voice](voice.md).

- `position`, `categoryId` and `topic` — where the server puts it, the category it is in (null for none)
  and what it is about (null for none).
- `participantIds`, `isDirect` and `otherParticipant` — for a [direct message](#direct-messages), its two
  members and which is the other one. The server's type `direct` arrives as `ChannelType.text`.
- `disappearAfter` and `canSetDisappearing` — how long its messages last before they
  [disappear](messages-chat.md#disappearing-messages) (null for as long as they last), and whether we may change
  that: a text channel with `manage_messages`, or a direct channel we are in.

`ChannelType.unknown` is what a type added to a newer server than this build arrives as — it's listed
and greyed out in the sidebar rather than crashing it. `arrangeChannels` puts a list in the server's order:
channels in no category first, then each category's, each by position, then name. `sectionsOf` turns that
into the sidebar's `ChannelSection`s. First come the channels in no category, grouped by type (`Text
channels`, `Voice channels`, `Other`); a type with none is dropped, unless `alwaysShowText` /
`alwaysShowVoice` is set, which the sidebar does for a member who may create channels, so the "+" for each
kind has a heading to sit on. Then every category, empty or not, with its channels of any type. Direct channels are in none of
these: `sectionsOf` and `moveChannel` leave them out, and `directChannels` lists them.

## Order, categories and topics

Capability `channels.layout.v1` (`channelLayoutCapability`); see the server's
[Channels](../../RaindropServer/docs/channels.md#order-categories-and-topics). The client has `ChannelsApi.setTopic`,
`arrange`, `createCategory`, `renameCategory` and `deleteCategory`, and `ChannelList` carries the categories
beside the channels. `channelCategoriesProvider` (per server) gives them in order.

- **Who.** All of it needs `rename_channels` server-wide, read from `serverPermissionsProvider`
  (`canArrangeChannels`), and the capability. Without either the sidebar offers none of it. There is no
  permission of its own.
- **Controller.** `ChannelsController` has `setTopic`, `move` (a channel to a category and place),
  `createCategory`, `renameCategory`, `deleteCategory` and `moveCategory` (up or down by one). A move
  is optimistic: the list changes at once and goes back if the server refuses. The `channel.layout` event
  and the re-read after a reconnect settle the rest.
- **Older servers.** Without the capability there are no categories and channels are ordered by name, and
  the app works as before.
- **Topics.** The topic shows beside the channel name in the chat's top bar, on one line. Tapping it shows
  all of it. Topics and category names are readable by the server, like channel names.

Selecting a voice channel opens the [voice view](voice.md#ui) in place of the chat pane; it never joins
the call by itself.

## Selection

[`SelectedChannelController`](../lib/features/channels/controllers/selected_channel_controller.dart)
(`selectedChannelIdProvider`) holds **only the user's choice of channel id**, deliberately not the
resolved `Channel` object — that id might belong to another server, or point at a channel that's since
been deleted. `resolveChannel(channels, selectedId)` is what turns a raw id into the channel to
actually render: the selected one if it's still present, otherwise the first text channel, otherwise
the first channel of any kind, or `null` if there is no channel but direct messages. It never picks a
[direct channel](#direct-messages) itself: one that has just appeared is still being set up by whoever
opened it, and joining its encryption before they add this device would leave their first message
unreadable here. `HomeShell` calls this
every build (see [Architecture overview](architecture-overview.md)).

## `ChannelSidebar`

[`channel_sidebar.dart`](../lib/features/channels/widgets/channel_sidebar.dart) — the second pane of
the shell: the active server's name (tapping it opens `/settings`), the channel list in its sections, and a
persistent footer showing the signed-in user (avatar with an online dot, username, a settings
shortcut). The username comes from `ownUsernameProvider`, so it follows a
[rename](members-presence.md#changing-your-username); tapping the avatar opens *Your profile*.

- **Open reports** — for an administrator, a small flag and the number of open reports beside the server's name,
  hidden at zero (`OpenReportsBadge`, see [Reported messages](members-presence.md#reported-messages)). A long
  server name is cut short before it.
- **Create** — a "+" on the *Text channels* and *Voice channels* headings, shown only when the account
  has `create_channels` (both headings are shown even when empty, for that reason);
  `ChannelsController.create(name, type:)` passes the kind through. A server with genuinely zero
  channels shows an empty state that offers "Create a text channel" and "Create a voice channel" to a
  member who may, and otherwise says someone with permission has to make one. Creating selects the new
  channel and, in the narrow layout, closes the drawer over it.
- **Who is in each call** — every voice channel lists its call's participants underneath (from
  `voiceRosterProvider`), with their mute/deafen icons; right-click / long press opens the
  [member menu](voice.md#ui). Above the signed-in user, `VoiceConnectionBar` shows the call this client
  is in, and the footer has mic and headset buttons.
- **Unread and muted** — on a server with `notifications.v1`, an unread text channel has a dot and a bold
  name. A muted one has a dimmed name and a crossed-out bell, and never shows as unread. See
  [Notifications](notifications.md).
- **The channel menu** — on a text channel of a server with `notifications.v1` the menu is always
  there, with **Mark as read** (disabled when nothing is unread) and **Mute…** or **Unmute**; muting
  offers 15 minutes, 1 hour, 8 hours, 24 hours or until turned back on. Beneath them, rename / delete
  offer only what `canRename` / `canDelete` allow. A channel with none of these (a voice channel
  without those permissions, or a server without notifications) has no menu at all.
- **Rename / delete** — a menu on each channel that offers only what `canRename` / `canDelete` allow
  (none at all → no menu, unless the notification entries above apply). It is reached the way each platform reaches one, decided by
  `isDesktopPlatform`: a hover-revealed "…" button and a right-click on desktop, a long press on touch.
  Delete confirms with `showAdaptiveConfirm`. For a text channel it says the server owner keeps a copy
  of any messages sent before end-to-end encryption; encrypted ones leave nothing readable behind. For
  a voice channel it says that deleting it ends its call (see the server's [deleted-message archive](../../RaindropServer/docs/messages.md#the-deleted-message-archive)).
- **Arranging.** For a member with `rename_channels` on a server with `channels.layout.v1`, the channel menu
  also has **Edit topic…**, **Move up** / **Move down** and **Move to category…**. A category heading has a
  menu with rename, move up / down and delete (its channels stay, in no category), and a **New category**
  button adds one. On desktop a channel can also be dragged onto another channel, or onto a heading, to put
  it there. On a phone a long press opens the channel menu, so dragging is desktop only and phones use the
  menu. In no category channels are grouped by type, so a channel there moves only among its own type.
  Names and topics are typed in [`text_entry_dialog.dart`](../lib/features/channels/widgets/text_entry_dialog.dart).
- **Disappearing messages.** On a server with `messages.disappearing.v1`, a member who may set it (see
  `canSetDisappearing`) also sees **Disappearing messages…**, which opens the dialog described in
  [Messages & chat](messages-chat.md#disappearing-messages).
- **Direct messages.** Listed under their own heading, below the sections; their menu is **Mark as read**,
  **Mute…** and, on a server with disappearing messages, **Disappearing messages…**. See [Direct messages](#direct-messages).
- **The name dialog** ([`channel_name_dialog.dart`](../lib/features/channels/widgets/channel_name_dialog.dart))
  is shared by create and rename. It pre-checks the name with `validateChannelName`
  ([`channel_name.dart`](../lib/features/channels/models/channel_name.dart), a copy of the server's
  `ChannelNamePolicy` for UX only), and shows whatever the server refuses — `channel_name_taken` is the
  usual one, and only the server can know it — under the field, keeping the dialog open so the name can be
  corrected.

## Direct messages

On a server with `channels.direct.v1` (not advertised when its owner has turned direct messages off), a member
can write privately to another. Code: [`channel_label.dart`](../lib/features/channels/widgets/channel_label.dart),
[`direct_actions.dart`](../lib/features/channels/widgets/direct_actions.dart).

- **Opening one.** The member sheet ([Members & presence](members-presence.md#messaging-and-blocking)) has
  **Message**, which calls `ChannelsController.openDirect` (`ChannelService.OpenDirect`), selects the channel
  and closes the member drawer. The channel is made the first time and is the same one after.
- **In the sidebar.** A **Direct messages** section, under the other channels. Each tile is named after the
  other member (`@name`), never the reserved channel name. Its menu has **Mark as read**, **Mute…** and
  **Disappearing messages…**: nobody renames, deletes or arranges one. Unread dots and mutes work as for any text channel.
- **In the chat.** The title, composer hint, search and pins panel say `@name` (`channelTitle`, `channelLabel`
  and `channelIcon`). There is no pins button in a direct message, since nobody moderates it. A blocked pair, or
  a server with direct messages off, gets a disabled composer from `canSendMessages`, as any channel without
  `send_messages`.
- **Who can see it.** Only its two members. The server's owner and administrators cannot list, read, send to or
  join it, and are not pushed it: the server decides, and the app only shows what it is sent.
- **A server with only direct messages** shows "There are no channels on this server yet. Your direct messages
  are in the list.", since none is opened by itself.
- **Older apps** list a direct channel as an unknown type.
- **Blocking.** `ChannelsApi.block`, `unblock` and `blocked`; `blockedMembersProvider` holds the list. Neither
  can post in their direct channel while either has blocked the other. The other is not told.

The server's side: [Channels](../../RaindropServer/docs/channels.md#direct-messages).

## Related

- [Messages & chat](messages-chat.md) — what happens once a channel is selected.
- [Notifications](notifications.md) — the unread dot, mute and mark as read.
- [Roadmap](roadmap.md) — voice channels are not implemented client-side yet, and the server refuses to
  create one.
