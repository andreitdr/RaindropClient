# Roles

A role is a name and a set of permissions on one server. A member is given roles, never permissions
directly, and may do everything that any of their roles allows. Roles and permissions belong to one server
and never carry over to another. This page covers how the client reads roles, edits them and hands them out.

The feature folder is [`lib/features/roles/`](../lib/features/roles/) and the API wrapper is
[`RolesApi`](../lib/core/network/roles_api.dart). For the server's side, see
[Roles & permissions](../../RaindropServer/docs/roles-and-permissions.md).

## Contents

- [The permission list comes from the server](#the-permission-list-comes-from-the-server)
  - [What a permission carries](#what-a-permission-carries)
- [Controllers](#controllers)
  - [Asking before the server is asked](#asking-before-the-server-is-asked)
  - [Editing a role on the wire](#editing-a-role-on-the-wire)
- [Screens](#screens)
  - [The list of roles](#the-list-of-roles)
  - [The role editor](#the-role-editor)
- [Roles from the member list](#roles-from-the-member-list)
- [Tests](#tests)

## The permission list comes from the server

Permissions are hard-coded in each server build, and a build advertises the ones it knows through
`RoleService.ListPermissions`. The editor draws only from that catalogue
([`permissionCatalogueProvider`](../lib/features/roles/controllers/roles_controller.dart)), never from a
list in this client. A client talking to an older and a newer server therefore sees each server's own set,
including permissions this client was never built with.

`ChannelPermissionNames` in `channels_api.dart` is a list of names for gating buttons, such as
`create_channels`, `video`, `screen_share`, `kick_members`, `ban_members` and `create_invites`. The editor
never uses it.

### What a permission carries

Each [`PermissionInfo`](../lib/core/network/roles_api.dart) has a `name`, `title`, `summary` and
`category`. An older server sends no title and no category. The title is then derived from the name
(`manage_roles` becomes "Manage roles") and the category is `other`. A category the client does not know is
also filed under `other`.

`PermissionCategories` fixes the order and headings of the groups: General, Text, Voice, Channels,
Moderation, Administration, Other. `groupPermissions` groups a catalogue that way. It keeps the server's
order inside each group and leaves empty groups out.

## Controllers

They are in [`roles_controller.dart`](../lib/features/roles/controllers/roles_controller.dart).

| Provider | Holds |
|---|---|
| `permissionCatalogueProvider(serverId)` | The server's permissions, in editor order |
| `rolesProvider(serverId)` | Every role. An `AsyncNotifier` that also does the writes |
| `roleDetailProvider((serverId, roleId))` | One role and the UUIDs holding it |
| `memberRolesProvider((serverId, userId))` | One member's roles and what they add up to (`GetMemberRoles`) |

The three that hold roles read again on any `role.*` or `member.roles` event and after a reconnect, through
[`LiveSync`](live-updates.md#livesync-how-a-controller-follows-the-stream), instead of patching what they
hold. Role changes are rare, and a stale role is a wrong button. The catalogue is fixed in the
server's build, so it follows only the session.

Each provider is null when it cannot be read: signed out, or a server without role management. A null hides
the UI, so nothing is offered that the server would refuse.

The writes on `rolesProvider` are `create`, `save`, `delete`, `assign` and `unassign`. A write throws the
server's `ApiException` (`role_name_taken`, `missing_permission`, …) for the screen to show, and the list
updates from the event that follows.

### Asking before the server is asked

These helpers work out what the server would answer, so the UI does not offer what will be refused. The
server checks again.

- `canManage`: the caller holds `manage_roles`.
- `canGrantAll`: the caller also holds every permission a role grants. Nobody may hand out what they do not
  hold.
- `sortRoles`: everyone first, then by position, highest first, then by name.

The caller's own permissions are in `serverPermissionsProvider` (`GetMyRoles`).

### Editing a role on the wire

The protocol tells an absent field from an empty one, and `RolesApi.update` keeps that difference. A null
name or permission list is left alone, while an empty permission list clears the permissions
(`PermissionSet` on the wire). The editor sends only what changed.

## Screens

| Route | Screen |
|---|---|
| `/servers/:serverId/roles` | [`RolesScreen`](../lib/features/roles/screens/roles_screen.dart) |
| `/servers/:serverId/roles/new`, `/servers/:serverId/roles/:roleId` | [`RoleEditorScreen`](../lib/features/roles/screens/role_editor_screen.dart) |

### The list of roles

`RolesScreen` shows every role with a line about what it grants, and *New role* for a caller who holds
`manage_roles`. Anybody may read the list. It opens from *Members → Roles* in
[Server settings](settings.md#serversettingsscreen), and that entry appears only when the server's
permission catalogue can be read.

### The role editor

`RoleEditorScreen` has the name, a switch per permission grouped by category, the members holding the role,
and delete.

- A switch for a permission the caller does not hold is disabled.
- A role that grants anything the caller lacks is read-only altogether, since editing it would be
  escalation by another route. Everything is read-only without `manage_roles`. A note at the top says which
  of the two it is.
- The owner role is read-only: it holds `administrator`, and can be neither edited nor deleted. A caller who
  holds everything it grants can still change who has it.
- The everyone role's name is locked and it cannot be deleted. Its permissions can be edited.
- A role name is at most 64 characters (`maximumRoleNameLength`).

The members section lists who holds the role, with a remove button for each, and has *Give to a member*. The
everyone role has no such section, because nobody is given it.

*Delete role* appears only on a custom role the caller may edit, and asks first. The server's refusals show
inline under the form, not as a dialog.

## Roles from the member list

Tapping a member in the [member list](members-presence.md#rendering) opens
[`showMemberRolesSheet`](../lib/features/roles/widgets/member_roles_sheet.dart). It is a sheet on a phone
and elsewhere a popover beside the member's row, which it is given as its `anchor`
([`showAdaptiveSheet`](native-feel-per-platform.md#sheets-popovers-and-dialogs)).

The sheet shows that member's roles as checkboxes. The everyone role is left out, as it is not handed out. A
checkbox is disabled when the caller could not give or take that role, and all of them are while a change is
being sent. A note says so when the caller lacks `manage_roles`.

The same sheet holds the member's [profile](members-presence.md#profiles) and
[Message and Block](members-presence.md#messaging-and-blocking) above the roles. Under them, a caller
holding `kick_members` or `ban_members` gets **Kick…** and **Ban…**, never on themselves; see
[Removing a member](members-presence.md#removing-a-member).

## Tests

`test/features/roles/roles_test.dart` covers the models and helpers: a server too old to send a title or
category, an unknown category, who may hand out what, sorting, and the one-line summary of a role. It also
draws the editor, to check what it greys out, a permission from a newer server, the read-only owner role and
a caller without `manage_roles`.

`test/integration/roles_test.dart` runs against a live server with a fresh database, because the first
account to register owns it. It needs the Rust library built, to sign people up with device keys. It covers
the catalogue the editor is built from, creating, editing, handing out and deleting a role, and that nobody
hands out what they do not hold.

```bash
RAINDROP_TEST_SERVER=localhost:5001 flutter test test/integration/roles_test.dart
```
