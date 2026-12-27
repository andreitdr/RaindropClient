# Members & presence

This page covers everything the client does about a server's members: the roster and who is online, usernames
and profiles, writing to and blocking a member, removing one, and reviewing reported messages.

The feature folder is [`lib/features/members/`](../lib/features/members/). For the server's side, see
[Members](../../RaindropServer/docs/members.md).

## Contents

- [The roster](#the-roster)
  - [Fetching and following](#fetching-and-following)
  - [Presence and hidden streams](#presence-and-hidden-streams)
  - [When the roster is kept current](#when-the-roster-is-kept-current)
  - [`PresenceStatus`: the client's copy of the server's enum](#presencestatus-the-clients-copy-of-the-servers-enum)
  - [Grouping and sorting](#grouping-and-sorting)
  - [Rendering](#rendering)
- [Names and profiles](#names-and-profiles)
  - [Changing your username](#changing-your-username)
  - [Profiles](#profiles)
- [Acting on a member](#acting-on-a-member)
  - [Messaging and blocking](#messaging-and-blocking)
  - [Removing a member](#removing-a-member)
  - [Removed members and invites](#removed-members-and-invites)
- [Reported messages](#reported-messages)
  - [The open count](#the-open-count)
  - [What a card shows and offers](#what-a-card-shows-and-offers)
  - [The files of a reported message](#the-files-of-a-reported-message)
- [Related](#related)

## The roster

### Fetching and following

[`MembersController`](../lib/features/members/controllers/members_controller.dart) (`membersProvider`,
`AsyncNotifierProvider.autoDispose.family<..., List<Member>, String>` keyed by `serverId`) fetches
`MemberService.ListMembers` once and then follows the [event stream](live-updates.md):

| Event | What it does |
|---|---|
| `member.joined` | Adds the member as offline. A `member.presence` follows as soon as their client opens its event stream |
| `member.renamed` | Updates the username |
| `member.left` | Removes the row, whatever its `reason` (`left`, `kicked` or `banned`; an absent one reads as `left`). The roster has no use for the reason |
| `member.presence` | Sets their presence |

`member.profile` is handled by the [profiles](#profiles) controller, not this one.

Presence is a state, not a toggle. The server announces `online` again when a second device opens its stream,
so the client always applies it as "set". On the wire it is the enum `raindrop.v1.Presence`. `Wire.presence`
turns it into the name that `PresenceStatus.parse` reads, and a value newer than this build reads as
`unknown`, which is filed under offline.

The roster is re-read after every reconnect. While the stream is down it is polled every fifteen seconds
(`_fallbackPollInterval`), slower than chat's three, because this is a whole-server query and a roster a few
seconds stale reads as fine. A failed re-read leaves the last good roster on screen instead of an error where
the list used to be.

### Presence and hidden streams

Only a visible stream counts for presence. The app follows every server on a hidden stream, for
notifications, and shows you online on a server only once you have opened it this run
(`openedServersProvider`; see
[Live updates](live-updates.md#servereventsprovider-one-per-signed-in-server)). Everyone else sees you
offline on a server you have not opened since the app started, whatever it is doing in the background.

### When the roster is kept current

The provider is `autoDispose` because a hidden pane has no roster to keep current. The member pane is hidden
when the window is too narrow for it (1056px at the default widths) unless it is toggled on (see
[Native feel per platform](native-feel-per-platform.md#the-responsive-shell)), and when the person has hidden
it in their [layout](layout.md).

The one exception is the narrow layout, under 680px, which every phone has. There the member list is the
right-hand drawer, and Flutter builds a drawer only while it is open. The roster would be thrown away on every
close and read from scratch, behind a spinner, on every open. So the shell keeps it alive for as long as the
narrow layout shows a server, with `_KeepRosterWarm` in `home_shell.dart` (a `ref.listen` that rebuilds
nothing), and the drawer opens on a current roster.

### `PresenceStatus`: the client's copy of the server's enum

[`member.dart`](../lib/features/members/models/member.dart) defines `PresenceStatus` (`online`, `offline`),
parsed from the wire name, never an index. It is declared in the order the roster shows them, matching the
server's own `PresenceStatus` (see the server's
[Members](../../RaindropServer/docs/members.md#presence-is-derived-never-stored)). Neither side stores the
numeric value. Adding a status (`idle`, `doNotDisturb`) therefore means inserting a value in its place here
and a matching one on the server, with nothing to migrate.

A wire name this build has never heard of parses to `offline`, the one group that claims nothing about
somebody.

### Grouping and sorting

`groupByPresence(members)` splits the roster into `MemberGroup`s, one per `PresenceStatus` in declaration
order. Within a group, members are sorted by username in lower case, so `Zoe` sorts next to `alice` and not
after every lower-case name. Empty groups are dropped.

The server already returns the list in this order. The client sorts again because it has to group under
headings anyway, and because a list that merely arrived in the right order could stop doing so after a change
on the server.

### Rendering

[`MemberList`](../lib/features/members/widgets/member_list.dart) is the rightmost pane. It has a heading per
presence group with the number in it ("Online 3"), then each member's [avatar](#profiles) with a presence dot,
and their username. The signed-in person's own row is marked `you`. The roster is the same list for everyone,
so that row is found by comparing `member.id` to `currentUserId`.

Offline members are dimmed, not hidden: the avatar is at 50% opacity and the text is muted. That makes the
two groups readable at a glance without a second theme color. Only `online` has a color of its own
(`AppSurfaces.onlineIndicator`, see [Theming](theming.md)); `offline` uses `colorScheme.onSurfaceVariant` at
half opacity.

On a phone, and in any window under 680px, the list is the screen's right-hand drawer. It takes 85% of the
width, at most 320px, and opens from the **Members** button in the top bar or a swipe in from the right edge.
In the drawer it keeps clear of the screen edge it sits against (`inEndDrawer`, for a notch in landscape). As
a pane in the row it never touches one sideways.

Tapping a member opens their card: a sheet from the bottom on a phone, a popover beside their row on the
desktops and on a tablet (see
[Native feel per platform](native-feel-per-platform.md#sheets-popovers-and-dialogs)). It has their picture and
about line at the top, then **Message** and **Block**, their roles, which a caller holding `manage_roles` can
change (see [Roles](roles.md#roles-from-the-member-list)), and **Kick…** and **Ban…**.

## Names and profiles

### Changing your username

[`showUsernameDialog`](../lib/features/members/widgets/username_dialog.dart) claims another username on one
server (`UserService.ChangeUsername`). `UsernameTile` opens it, from *Your profile* (tap your avatar in the
sidebar's user panel) and from *Your account* in Server settings.

**The rules.** A username is 3 to 32 characters: letters, digits and `_ . -`. It starts and ends with a letter
or digit and never has two separators in a row.
[`validateUsername`](../lib/features/members/models/username.dart) mirrors the server's `UsernamePolicy`, to
say what is wrong before a round trip. The server has the last word: a refusal (`username_taken`,
`invalid_username`, `rate_limited`) is shown in the dialog, which stays open. Changing only the capitals is
allowed. The old name is free at once for anyone to take, and the dialog says so.

**Showing the new name.** `ServerSession.currentUser` keeps the name the session opened with, so show the
signed-in person's name with [`ownUsernameProvider`](../lib/features/members/controllers/own_username.dart),
never from the session. The provider reads `userLookupProvider`, so it follows a rename made on another device
too, and `change` refreshes the lookup and the roster itself in case the event stream is down. The session is
not replaced, because that would rebuild the chat, the call, the channel groups and the event stream.

**Known limit.** The server replays no events. If a rename is missed while the stream is down, a name that was
already looked up stays as it was until the app restarts.

### Profiles

A member can set a picture and an "about" line on a server. Usernames stay the only names: there is no
display name. The server cannot read a profile; see its [Members](../../RaindropServer/docs/members.md#profiles)
page. Profiles need the capability `members.profiles.v1` (`profilesCapability`, `profilesSupportedProvider`).
Without it nothing here shows except the username in the editor.

**Content.** A [`MemberProfile`](../lib/features/members/models/member_profile.dart) is an optional square JPEG
and an `about` line of at most 190 characters (`ProfileContent` in `payload.proto`). `profilePictureFrom` takes
the middle square of a chosen image and makes it a 256 px JPEG of at most 60 KiB, lowering the quality until it
fits (85, 70, 55, then 40). It runs with `compute`, because a large photo is slow. It applies the photo's
orientation and keeps only the pixels: the EXIF data (where and when the photo was taken, the camera) would
otherwise survive the resize and be written back out. `tryDecode` gives null for bytes that are not a profile.

**Sealing.** The profile is sealed on the device under a profile key derived from the person's root secret and
the server's pinned identity key (`ownProfileKeyProvider`, `IdentityCrypto.profileKey`, `sealProfile`,
`openProfile`; see [Crypto](crypto.md#member-profiles)). Every paired device has the same key, so nothing is
synced.

**Learning other people's keys.** `ChatController` adds the key to every text and files message it sends
([Messages & chat](messages-chat.md#sending-an-encrypted-message)). When a message is read,
`ChannelGroups.decryptOrHeld` keeps its sender's key and announces it on `profileKeysLearned`. It does so only
for the member MLS proves sent the message, and never from an `unproven` one. Until a member has read a message
from someone, they see that person's initial.

**Fetching.** [`profilesProvider`](../lib/features/members/controllers/profiles.dart) (per server) holds the
profiles this device can open, in memory only, so they are fetched again on every launch. After each `ready`
and resync it reads the roster (`MemberSummary.profileUpdatedAtUtc`) and fetches those that changed and whose
key it has (`MembersApi.profiles`, 12 at a time). It fetches again on `member.profile` and when a key is
learned. A `member.profile` event without a time means the profile was removed.

**Showing.** [`MemberAvatar`](../lib/features/members/widgets/member_avatar.dart) shows the picture, or the
initial, in message rows, the member list, the sidebar's user panel, the member sheet and the tiles of a call.

**Editing.** Tapping your own avatar in the sidebar's user panel opens
[`showProfileEditor`](../lib/features/members/widgets/profile_editor.dart), which also has
[your username](#changing-your-username). There you choose, change or remove the picture, write *About you*,
and *Save* (`ProfilesController.setOwn`, `MembersApi.setProfile`). An empty profile removes it.

**Known limits.** There is no key rotation: someone who once read a message from you can keep seeing your
profile changes, even after you block them. Profiles are per server, and there is no "set on all servers".

## Acting on a member

### Messaging and blocking

On a server with `channels.direct.v1`, the [member's sheet](roles.md#roles-from-the-member-list) also has
[`DirectMessageActions`](../lib/features/channels/widgets/direct_actions.dart), for anyone but yourself. They
are hidden when the server does not offer direct messages.

- **Message** opens the [direct message](channels.md#direct-messages) with them, made the first time, and
  closes the member drawer. It is disabled while you have blocked them.
- **Block** (after a confirmation) or **Unblock** stops either of you writing to the other there. They are not
  told.

### Removing a member

A caller holding `kick_members` or `ban_members` sees
[`MemberRemovalActions`](../lib/features/members/widgets/member_removal.dart) in the member's sheet:
**Kick…** (for 1 hour, 1 day or 7 days) and **Ban…** (after a confirmation). Each needs its own permission, and
neither appears on your own row.

They call `MembersApi.remove` (`MemberService.RemoveMember`). The server decides who may be removed, and its
refusal shows inline (`cannot_remove_member`: an owner, or someone holding a permission the caller lacks). The
removed member's row disappears on `member.left`, for everyone.

What happens to the person removed is in
[Servers & sessions](servers-and-sessions.md#when-signing-in-needs-the-person) and
[Live updates](live-updates.md#how-a-stream-ends). For the server's side, see
[Removing members](../../RaindropServer/docs/members.md#removing-members-kick-and-ban).

### Removed members and invites

[`ModerationScreen`](../lib/features/members/screens/moderation_screen.dart) is at
`/servers/:serverId/moderation`, titled "Removed members and invites", and is linked from Server settings →
Members (see [Settings](settings.md#serversettingsscreen)). It lists two things:

- who is out (`MembersApi.bans`), each with **Let back in** (`unban`);
- the invites still usable (`MembersApi.invites`), each with **Withdraw** (`revokeInvite`).

**Make an invite** creates one for any number of people, lasting a week (`MembersApi.createInvite`). It shows
the code once, with **Copy**, because the server keeps only its hash.

## Reported messages

[`ReportsScreen`](../lib/features/members/screens/reports_screen.dart) at `/servers/:serverId/reports`, titled
"Reported messages", is where administrators read what members reported. Server settings → Members links to it
(see [Settings](settings.md#serversettingsscreen)). It needs two things:

- the `administrator` permission, which the owner has too. `mayReviewReports` decides this, and
  `manage_messages` alone is not enough;
- the server's `moderation.reports.v1` capability (`reportsSupportedProvider`).

A segmented button switches between **Open** and **Closed** (resolved and dismissed).
[`reportsProvider`](../lib/features/members/controllers/reports_controller.dart), keyed by server and tab,
pages `TextMessagesApi.reports` newest first (`ReportsPage`). *Load more* shows while there is a next cursor,
even when everything read so far has been dealt with. The provider merges `message.reported` and
`message.report_updated` into the tab as they arrive ([Live updates](live-updates.md#who-follows-what)).

For the server's side, see
[Reporting an encrypted message](../../RaindropServer/docs/messages.md#reporting-an-encrypted-message).

### The open count

`openReportCountProvider`, by server, is how many reports are open. It is derived from the open tab of
`reportsProvider`, so it is live too. Without the capability or the permission it is null and reads nothing.
Only what has been read is counted, so with pages left it says "50+".

[`OpenReportsBadge`](../lib/features/members/widgets/open_reports_badge.dart) shows it beside the server's name
in the [sidebar](channels.md#channelsidebar) (with a flag) and on the Server settings tile, and shows nothing
at zero. It is in `onSurfaceVariant`, since the attention color is for unread messages and mentions.

### What a card shows and offers

Each card shows the author and where the message was (`#channel`, a direct message, or a channel you cannot
see or that was deleted), the quoted text, the reason, and who reported it and when. A message that was only
files says it had no text. A closed report also shows the note and who closed it, which is "the server owner"
when the server names nobody.

Its menu is built by `reportActionsFor`:

- **Resolve…** and **Dismiss…** ask for an optional note of at most 500 characters (`resolveReport`). A closed
  report has **Reopen** instead.
- **Jump to message** shows only when this account can see the channel. It selects the channel and the message
  and returns to the chat.
- **Delete message…** is not offered for direct messages, and otherwise needs `manage_messages` in that
  channel, or the message to be your own.
- **Kick author…** and **Ban author…** need `kick_members` and `ban_members` and never show for yourself. They
  reuse the dialogs of [Removing a member](#removing-a-member) (`askKickLength`, `confirmBan`).

No action closes a report by itself. After a delete, kick or ban a SnackBar offers **Mark resolved**.

### The files of a reported message

A message's files are under its text ([`ReportFiles`](../lib/features/members/widgets/report_files.dart)).
Nothing is fetched, not even a preview, until **Show N files** is tapped, and **Hide files** puts them away
again. They are shown as the chat's own `MessageAttachments` previews, with the same disguised-file checks, and
are fetched through the report (see [Attachments](attachments.md#reports)).

They are named "Reported file 1.jpg" and so on, since nothing proves what the author called them. A key that
does not open its file says so. When there are no keys, the card says the files cannot be opened. That is the
case when the reporter's app sent none, or when the report was closed more than a week ago.

## Related

- [Theming](theming.md): `onlineIndicator`, the one presence color.
- [Members](../../RaindropServer/docs/members.md) on the server: presence is "has an event stream open". This
  client's heartbeat on that stream keeps it online, and a client that dies without closing it reads as offline
  about a minute later.
