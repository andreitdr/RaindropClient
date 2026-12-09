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

Tapping a member opens a sheet with their roles, which a caller holding `manage_roles` can change; see
[Roles](roles.md#roles-from-the-member-list).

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

## Related

- [Theming](theming.md) — `onlineIndicator`, the one presence-specific color.
- The server's [Members doc](../../RaindropServer/docs/members.md) — presence is "has an event stream
  open": this client's heartbeat on that stream is what keeps it online, and a client that dies without
  closing reads as offline about a minute later.
