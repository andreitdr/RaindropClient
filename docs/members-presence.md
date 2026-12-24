# Members & presence

Feature folder: [`lib/features/members/`](../lib/features/members/). Server-side reference:
[Members](../../RaindropServer/docs/members.md).

## Fetching and following

[`MembersController`](../lib/features/members/controllers/members_controller.dart)
(`membersProvider`, `AsyncNotifierProvider.autoDispose.family<..., List<Member>, String>` keyed by
`serverId`) fetches `MemberService.ListMembers` once and then follows the [event stream](live-updates.md):

- `member.joined` adds the member as offline — a `member.presence` follows as soon as their client
  opens its event stream;
- `member.renamed` updates the username, `member.left` removes the row (whatever its `reason`: `left`,
  `kicked` or `banned`; the roster has no use for it, and an absent one reads as `left`);
- `member.profile` is handled by the [profiles](#profiles) controller, not this one;
- `member.presence` sets their presence. It is a *state*, not a toggle — the server re-announces
  `online` when a second device opens its stream — so it is always applied as "set". On the wire it
  is the enum `raindrop.v1.Presence`; `Wire.presence` turns it into the name `PresenceStatus.parse`
  reads, and a value newer than this build reads as `unknown`, which is filed under offline.

Presence only counts a **visible** stream. The app follows every server on a hidden stream, for
notifications, and shows you online on a server only once you have opened it this run
(`openedServersProvider`; see [Live updates](live-updates.md#servereventsprovider--one-per-signed-in-server)).
Everyone else sees you offline on a server you have not opened since the app started, whatever it is
doing in the background.

The roster is re-read after every reconnect. While the stream is down it falls back to polling every
**fifteen seconds** (`_fallbackPollInterval`) — slower than chat's three, because a roster a few
seconds stale reads as fine and this is a whole-server query.

`autoDispose` matters here specifically: the member pane is hidden when the window is too narrow for
it (1056px at the default widths) unless manually toggled on (see
[Native feel per platform](native-feel-per-platform.md#the-responsive-shell)), or when the user has
hidden it in their [layout](layout.md), and a hidden pane has no roster to keep current.

The one exception is the **narrow layout** (under 680px — every phone). There the member list is the
right-hand drawer, which Flutter only builds while it is open, so the roster would otherwise be thrown
away on every close and read from scratch, behind a spinner, on every open. The shell keeps it alive
for as long as the narrow layout shows a server (`_KeepRosterWarm` in `home_shell.dart`, a
`ref.listen` that rebuilds nothing), so the drawer opens on a current roster. A failed re-read leaves the last good roster on screen
rather than surfacing an error where the list used to be.

## `PresenceStatus` — client-side mirror of the server enum

[`member.dart`](../lib/features/members/models/member.dart) defines `PresenceStatus` (`online`,
`offline`), parsed from the wire **name**, never an index. It is **declared in the order the roster
shows them**, matching the server's own `PresenceStatus`
(see the server's [Members doc](../../RaindropServer/docs/members.md#presence-is-derived-never-stored)) —
neither side persists the numeric value, so adding a status (`idle`, `doNotDisturb`) means inserting a
value in its rightful place here *and* a matching one on the server, with nothing to migrate.

A wire name this build has never heard of parses to `offline` — the one bucket that claims nothing
about somebody, which is the honest answer when the client can't say what the server meant.

## Grouping and sorting

`groupByPresence(members)` splits the roster into `MemberGroup`s: one per `PresenceStatus` in
declaration order, and within each group, members sorted by username, **lower-cased** so `Zoe` sorts
next to `alice` rather than after every lower-cased name. Empty groups are dropped.

The server already returns the list sorted the same way, but the client sorts again for itself
regardless — it has to group under headings either way, and a list that merely *arrived* in the right
order is one server-side refactor away from arriving in the wrong one.

## Rendering

On a phone (any window under 680px) the list is the screen's right-hand drawer — 85% of the width, at
most 320px — opened by the **Members** button in the top bar or a swipe in from the right edge. In the
drawer it keeps clear of the screen edge it sits against (`inEndDrawer`, a notch in landscape); as a
pane in the row it never touches one sideways.

[`MemberList`](../lib/features/members/widgets/member_list.dart) — the rightmost pane: a heading per
presence group (`ONLINE — 3`), then each member as an avatar (initial letter + a presence dot) and
username. The signed-in user's own row is marked `you` (matched by comparing `member.id` to
`currentUserId` — the roster is the same list for everyone, so "which row is me" is *found*, not
passed in separately). Offline members are **dimmed, not hidden** — a 40%-opacity avatar and muted
text — which is what makes the two groups readable at a glance without needing a second theme color.

Only `online` gets a dedicated color (`AppSurfaces.onlineIndicator`, see [Theming](theming.md));
`offline` borrows `colorScheme.onSurfaceVariant` at reduced opacity.

Tapping a member opens their card (a popover beside their row on the desktops and on a tablet, a sheet from
the bottom on a phone; see [Native feel per platform](native-feel-per-platform.md#sheets-popovers-and-dialogs))
with their picture and about line at the top (see [Profiles](#profiles)) and their roles, which a caller holding `manage_roles` can change; see
[Roles](roles.md#roles-from-the-member-list).

## Changing your username

[`showUsernameDialog`](../lib/features/members/widgets/username_dialog.dart) claims another username on one
server (`UserService.ChangeUsername`). `UsernameTile` opens it, from *Your profile* (tap your avatar in the
sidebar's user panel) and from *Your account* in Server settings.

- **Rules.** [`validateUsername`](../lib/features/members/models/username.dart) mirrors the server's
  `UsernamePolicy`, to say what is wrong before a round trip. The server stays the authority: a refusal
  (`username_taken`, `invalid_username`, `rate_limited`) is shown in the dialog, which stays open. Changing only
  the capitals is allowed.
- **The old name is free at once** for anyone to take, and the dialog says so.
- **Showing it.** `ServerSession.currentUser` keeps the name the session opened with, so show the signed-in
  person's name with [`ownUsernameProvider`](../lib/features/members/controllers/own_username.dart), never
  from the session. It reads `userLookupProvider`, so it follows a rename made on another device too, and
  `change` refreshes the lookup and the roster itself in case the event stream is down. The session is not
  replaced: that would rebuild the chat, the call, the channel groups and the event stream.
- **Known limit.** The server replays no events, so a rename missed while the stream was down leaves a name
  that was already looked up as it was until the app restarts.

## Profiles

A member can set a picture and an "about" line on a server. Usernames stay the only names: there is no display
name. The server cannot read a profile; see [Members](../../RaindropServer/docs/members.md#profiles) for its
side. Needs the capability `members.profiles.v1` (`profilesCapability`, `profilesSupportedProvider`); without it
nothing here shows but the username in the editor.

- **Content.** [`MemberProfile`](../lib/features/members/models/member_profile.dart): an optional square JPEG
  and an `about` line of at most 190 characters (`ProfileContent` in `payload.proto`). `profilePictureFrom`
  takes the middle square of a chosen image and makes it 256 px, as a JPEG of at most 60 KiB, with `compute`
  because a large photo is slow. It keeps only the pixels: a photo's EXIF (where and when it was taken, the
  camera) would otherwise survive the resize and be written back out. `tryDecode` gives null for bytes that are
  not a profile.
- **Sealing.** The profile is sealed on the device under a profile key derived from the person's root secret
  and the server's pinned identity key (`ownProfileKeyProvider`, `IdentityCrypto.profileKey`, `sealProfile`,
  `openProfile`; see [Crypto](crypto.md#member-profiles)). Every paired device has the same key, so nothing
  is synced.
- **Learning others' keys.** `ChatController` adds the key to every text and files message it sends
  ([Messages & chat](messages-chat.md)). When a message is read, `ChannelGroups.decryptOrHeld` keeps its
  sender's key, and announces it on `profileKeysLearned`, only for the member MLS proves sent it, and never from
  an `unproven` message. Until a member has read a message from someone, they see that person's initial.
- **Fetching.** [`profilesProvider`](../lib/features/members/controllers/profiles.dart) (per server) holds the
  profiles this device can open, in memory only. After each ready and resync it reads the roster
  (`MemberSummary.profileUpdatedAtUtc`) and fetches those that changed and whose key it has
  (`MembersApi.profiles`, 12 at a time). It fetches again on `member.profile` (an event without a time means
  the profile was removed) and when a key is learned. They are fetched again on every launch.
- **Showing.** [`MemberAvatar`](../lib/features/members/widgets/member_avatar.dart) shows the picture, or the
  initial, in message rows, the member list, the sidebar's user panel and the member sheet.
- **Editing.** Tapping your own avatar in the sidebar's user panel opens
  [`showProfileEditor`](../lib/features/members/widgets/profile_editor.dart), which also has
  [your username](#changing-your-username): choose, change or remove the picture, write *About you*, and *Save* (`ProfilesController.setOwn`, `MembersApi.setProfile`). An empty profile
  removes it.
- **Known limits.** There is no key rotation: someone who once read a message from you can keep seeing your
  profile changes, even after you block them. Profiles are per server; there is no "set on all servers".

## Messaging and blocking

On a server with `channels.direct.v1`, the member's sheet ([Roles](roles.md#roles-from-the-member-list)) also
has [`DirectMessageActions`](../lib/features/channels/widgets/direct_actions.dart), for anyone but yourself:
**Message** opens the [direct message](channels.md#direct-messages) with them, made the first time, and closes
the member drawer; **Block** (after a confirmation) or **Unblock** stops either of you writing to the other
there. They are not told. The actions are hidden when the server does not offer direct messages.

## Removing a member

A caller holding `kick_members` or `ban_members` sees
[`MemberRemovalActions`](../lib/features/members/widgets/member_removal.dart) in the member's sheet
([Roles](roles.md#roles-from-the-member-list)): **Kick…** (for 1 hour, 1 day or 7 days) and **Ban…** (after a
confirmation), each only with its own permission and never on your own row. They call
`MembersApi.remove` (`MemberService.RemoveMember`); the server decides who may be removed
(`cannot_remove_member`: an owner, or someone holding a permission the caller lacks), and shows its refusal
inline. The removed member's row disappears on `member.left`, for everyone.

[`ModerationScreen`](../lib/features/members/screens/moderation_screen.dart) at
`/servers/:serverId/moderation`, "Removed members and invites", lists who is out (`MembersApi.bans`, each with
**Let back in**, `unban`) and the invites still usable (`MembersApi.invites`, each with **Withdraw**,
`revokeInvite`). **Make an invite** creates one for any number of people lasting a week
(`MembersApi.createInvite`) and shows the code **once**, with **Copy**: the server keeps only its hash. It is
linked from Server settings → Members, see [Settings](settings.md#serversettingsscreen).

What happens to the person removed is in [Servers & sessions](servers-and-sessions.md#when-signing-in-needs-the-person)
and [Live updates](live-updates.md). The server's side: [Members](../../RaindropServer/docs/members.md#removing-members-kick-and-ban).

## Reported messages

[`ReportsScreen`](../lib/features/members/screens/reports_screen.dart) at `/servers/:serverId/reports`,
"Reported messages", is where administrators read what members reported (the `administrator` permission, which the
owner has too, and the server's `moderation.reports.v1` capability, `reportsSupportedProvider`;
`mayReviewReports` decides the permission, and `manage_messages` alone is not enough). Server settings →
Members links to it, see [Settings](settings.md#serversettingsscreen). A segmented button switches between
**Open** and **Closed** (resolved and dismissed).
[`reportsProvider`](../lib/features/members/controllers/reports_controller.dart), keyed by server and tab, pages
`TextMessagesApi.reports` newest first (`ReportsPage`, with *Load more* while there is a next cursor, even when
everything read so far has been dealt with), and
follows `message.reported` and `message.report_updated` ([Live updates](live-updates.md)).

`openReportCountProvider`, by server, is how many reports are open, derived from the open tab of
`reportsProvider` and so live too. It is null, and reads nothing, without the capability or the permission. Only
what has been read is counted, so with pages left it says "50+".
[`OpenReportsBadge`](../lib/features/members/widgets/open_reports_badge.dart) shows it beside the server's name
in the [sidebar](channels.md#channelsidebar) (with a flag) and on the Server settings tile, and nothing at zero.
It is in `onSurfaceVariant`, since the attention colour is for unread messages and mentions.

Each card shows the author and where the message was (`#channel`, a direct message, or a channel you cannot see
or that was deleted), the quoted text, the reason, who reported it and when, and, once closed, who closed it and
the note. A message that was only files says it had no text. Its menu (`reportActionsFor`):

- **Resolve…** and **Dismiss…** ask for an optional note (`resolveReport`); **Reopen** on a closed report.
- **Jump to message**, only when the channel is one this account can see: it selects the channel and the message
  and returns to the chat.
- **Delete message…**, not for direct messages and only with `manage_messages` in that channel.
- **Kick author…** and **Ban author…**, with `kick_members` / `ban_members` and never for yourself, reusing the
  dialogs of [Removing a member](#removing-a-member) (`askKickLength`, `confirmBan`).

After a delete, kick or ban a SnackBar offers **Mark resolved**: no action closes a report by itself. The
server's side: [Messages](../../RaindropServer/docs/messages.md#reporting-an-encrypted-message).

A message's files are under its text ([`ReportFiles`](../lib/features/members/widgets/report_files.dart)).
Nothing is fetched, not even a preview, until **Show N files** is tapped; then they are the chat's own
`MessageAttachments` previews, with the same disguised-file checks, fetched through the report. They are named
"Reported file 1.jpg" and so on, since nothing proves what the author called them. A key that does not open its
file says so. With no keys (the reporter's app sent none, or the report was closed more than a week ago) the
card says the files cannot be opened.

## Related

- [Theming](theming.md) — `onlineIndicator`, the one presence-specific color.
- The server's [Members doc](../../RaindropServer/docs/members.md) — presence is "has an event stream
  open": this client's heartbeat on that stream is what keeps it online, and a client that dies without
  closing reads as offline about a minute later.
