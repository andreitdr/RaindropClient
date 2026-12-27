# Routing

The route table is [`lib/core/router/app_router.dart`](../lib/core/router/app_router.dart), built on `go_router`.

## Contents

- [Routes](#routes)
- [Why routes are shallow](#why-routes-are-shallow)
- [Related](#related)

## Routes

| Path | Screen | `extra` payload |
|---|---|---|
| `/` | [`HomeShell`](architecture-overview.md) | none |
| `/connect` | [`ConnectServerScreen`](connecting-to-a-server.md) | none |
| `/connect/auth` | [`ServerAuthScreen`](connecting-to-a-server.md) | `ConnectHandoff`: `(flow: ConnectServerFlow, status: UserStateResult, displayName: String)` |
| `/settings` | [`DeviceSettingsScreen`](settings.md#devicesettingsscreen) | none |
| `/settings/identity` | [`IdentitySettingsScreen`](settings.md#identitysettingsscreen) | none |
| `/settings/layout` | [`LayoutEditorScreen`](layout.md#the-editor) | none |
| `/settings/theme-editor` | [`ThemeEditorScreen`](settings.md#themeeditorscreen) | `(starting: AppThemeDefinition, editing: AppThemeDefinition?)` |
| `/servers/:serverId/settings` | [`ServerSettingsScreen`](settings.md#serversettingsscreen) | none |
| `/servers/:serverId/moderation` | [`ModerationScreen`](members-presence.md#removing-a-member) | none |
| `/servers/:serverId/reports` | [`ReportsScreen`](members-presence.md#reported-messages) (`reportsRoute`) | none |
| `/servers/:serverId/roles` | [`RolesScreen`](roles.md#screens) | none |
| `/servers/:serverId/roles/new` | [`RoleEditorScreen`](roles.md#screens) (creating) | none |
| `/servers/:serverId/roles/:roleId` | [`RoleEditorScreen`](roles.md#screens) (editing) | none |

The server and role ids are in the path.

From 840px wide, `/settings`, `/settings/identity` and `/servers/:serverId/settings` all show the
[settings navigation pane](settings.md#the-navigation-pane-on-wide-windows), each opened at its own entry. Moving
between entries there changes no route.

## Why routes are shallow

`/` alone decides whether to show onboarding or the main shell, so nothing in the route table needs a redirect
guard. `HomeShell` checks, in this order, whether this device has an identity and is unlocked, whether any server is
connected, and whether the active one has a valid session.

`/connect/auth` carries its handoff in `extra` and not in the URL, because `ConnectServerFlow` holds a **live
`RaindropChannel`**: an open gRPC connection with its pinning state in memory. That cannot survive a round trip
through a query string, so it is passed as a live Dart object. `/settings/theme-editor` does the same with
`AppThemeDefinition` objects, since a theme id would need a second lookup.

## Related

- [Connecting to a server](connecting-to-a-server.md): what `ConnectHandoff` is built from and consumed by.
- [Settings](settings.md#themeeditorscreen): what the theme editor's `extra` tuple means.
