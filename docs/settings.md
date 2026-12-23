# Settings

Feature folder: [`lib/features/settings/`](../lib/features/settings/). Settings are split by what they
belong to:

| Page | Route | Screen | Opened from |
|---|---|---|---|
| **Device settings** | `/settings` | [`DeviceSettingsScreen`](../lib/features/settings/screens/device_settings_screen.dart) | the **User settings** button beside the person's name (and wherever else the [layout](layout.md) puts it); the *User settings* link on `SignInPane` and `ServerUnreachablePane` |
| **Identity & devices** | `/settings/identity` | [`IdentitySettingsScreen`](../lib/features/settings/screens/identity_settings_screen.dart) | Device settings |
| **Server settings** | `/servers/:serverId/settings` | [`ServerSettingsScreen`](../lib/features/settings/screens/server_settings_screen.dart) | the server's name above its channel list; *Server settings* in the rail's server menu; a row of Device settings' server list |

Plus `/settings/layout` and `/settings/theme-editor` (see [Routing](routing.md)).

Every one of these pages keeps its content in a centred column at most 720px wide on a wide window
(`readablePadding`; see [Native feel per platform](native-feel-per-platform.md#readable-width-and-density)),
and full width, less a 16px gutter, on a phone.

## The navigation pane on wide windows

From **840px** wide (Material's expanded class: every desktop window but a narrow one, and a tablet held
sideways; `useSettingsSideNav`), the three pages above are one
[`SettingsShell`](../lib/features/settings/widgets/settings_shell.dart): a 240px navigation pane on the
sidebar's colour, and the chosen entry beside it under its own heading, in the same readable column.

| Group | Entries | Shows |
|---|---|---|
| **This device** | Appearance, Layout, Chat, Voice & video | `ThemeSettingsSection`, `LayoutSettingsSection` ([`device_settings_sections.dart`](../lib/features/settings/widgets/device_settings_sections.dart)), `ChatSettingsSection`, `VoiceSettingsSection` + `BackgroundSettingsSection` |
| **You** | Identity & devices | `IdentitySettingsSection` |
| **Servers** | one per server on this device | `ServerSettingsBody` (what `ServerSettingsScreen` shows: address, roles and moderation, encryption, leaving) |

Each route opens the shell at its own entry (`SettingsDestination.appearance`, `.identity`,
`.server(id)`), so the server's name above its channel list still lands on that server. Choosing another
entry is local state, not navigation: the back arrow (or the close button) still returns to wherever
settings were opened from, and what an entry opens — the theme editor, the layout editor, Roles,
moderation, reports — is pushed over the shell as before. A server left or removed while its entry is
shown falls back to Appearance. Below 840px nothing changes: each route is its own scrolling page, and
Device settings links to Identity & devices and lists the servers.

The **User settings** button (`app.settings` in the [layout](layout.md)) sits by default only in the
user panel at the foot of the channel list — not in the rail any more. The layout still requires it
in at least one slot, and a saved layout that has it in the rail keeps it there. With no channel list
on screen — a server signed out or unreachable — the user panel is not there either, so
`SignInPane` and `ServerUnreachablePane` carry a *User settings* link of their own.

## `DeviceSettingsScreen`

Everything that belongs to this device, whichever server is open (on a wide window, the shell's
**This device** entries):

### Theme

The chosen theme, the person's own themes, the layout and per-member call volumes follow the person to their
other devices through the vault ([Device sync](device-sync.md#settings-that-follow)).

Lists "Match system" (selects `kSystemThemeId`) plus every theme in `themeCatalogProvider`
(built-in + custom — see [Theming](theming.md)). Each row shows a color swatch (the theme's
`seedColor`) and a checkmark when active; custom themes additionally get edit and delete icon buttons
that built-in themes don't. "New theme" pushes `/settings/theme-editor` with the *currently active*
theme as the starting point. Deleting a theme asks for confirmation via `showAdaptiveConfirm` (see
[Native feel per platform](native-feel-per-platform.md)) and, if the deleted theme was active, falls
back the selection to `kSystemThemeId`.

### Layout

"Customize layout" opens `/settings/layout`, the [layout editor](layout.md#the-editor): move, resize
and hide the main view's panes and buttons, reset, import and export. Disabled under 680px, where the
narrow layout that the saved layout does not arrange is shown; the subtitle says whether a custom
layout is in use.

### Chat

[`ChatSettingsSection`](../lib/features/settings/widgets/chat_settings_section.dart), between Layout and
Voice & video: **Show when I am typing** (`sendTypingProvider`, saved in `AppPrefs` as
`chat.send_typing`, on by default; follows the person's devices as `chat.typing`). Off, others never hear that you are writing; you still see them. See
[Messages & chat](messages-chat.md#typing).

**Keep messages** (`keepMessagesProvider`, `AppPrefs.keepMessagesDays`, saved as
`chat.keep_messages_days`) is Forever by default, or 1 year, 90 days or 30 days (any count from 30 to 36500 days is valid), for every server. Messages older
than that are erased for good, from this device at once and from each of the person's others once they say so there
(the choice travels as the vault's `chat.keep_days`, and a device that keeps messages for longer
[asks first](device-sync.md#nothing-is-erased-without-asking); a longer time is simply followed); only a choice made after
that was introduced travels, never a value a device already had. A device that holds no messages yet (just paired, or just set up
with the recovery words) takes the vault's days without asking, as it has nothing to erase ([Device sync](device-sync.md#nothing-is-erased-without-asking)). Erased messages cannot be read again, and search no
longer finds them. Choosing
a shorter time asks first, since it erases at once; choosing a longer one does not. `messageJanitorProvider` does
the erasing. See [Messages & chat](messages-chat.md#disappearing-messages).

### Voice & video

[`VoiceSettingsSection`](../lib/features/voice/widgets/voice_settings_section.dart), reading and writing
`voiceSettingsProvider`: microphone and speakers (desktop only — `canChooseAudioDevices`; phones let the
OS route audio), output volume (0–200%, multiplied into every member's own volume), and echo
cancellation, noise suppression and automatic gain control. Changes reach a call in progress
immediately. There is no microphone volume — see [Voice](voice.md#ui). Per-member volume, local mute
and a hidden camera are set from the member menu in a call, not here.

**Camera & effects** opens the same sheet the camera button in a call opens
([`camera_effects_sheet.dart`](../lib/features/voice/widgets/camera_effects_sheet.dart)): a live
preview, the camera picker, the quality, and the background effect — none, blur with a strength
slider, or a picture of your own chosen through the usual file dialog. Shown on every platform, unlike
the audio devices — a phone's front and back cameras are two devices. The effect rows are disabled
with a reason where effects cannot run (Windows and Linux, or a build with no segmentation model:
`cameraEffectsAvailable`), and the preview still shows the plain camera there. What is remembered is *which* camera and *which*
effect, never whether the camera is on: mute and deafen are states that carry over from one call to
the next, and a camera is not. See [Voice](voice.md#camera).

### Background

[`BackgroundSettingsSection`](../lib/features/settings/widgets/background_settings_section.dart), after
Voice & video, reading and writing `backgroundSettingsProvider` (`BackgroundSettings`, saved in
`AppPrefs` as `settings.background`). Two switches, both on by default:

- **Keep running when closed** (desktops; titled per platform by `keepRunningSettingTitle` — menu bar,
  notification area or tray): closing the window hides it instead of quitting.
- **Show calls outside the app** (phones, and a Mac on macOS 27.3 or later; `showCallSettingTitle`,
  "Show calls as a Live Activity" on iOS and macOS, "Show calls in the status bar" on Android; the subtitle is `showCallSettingDetail`, per phone):
  the call on the Lock Screen and the Dynamic Island, or in the status bar and as a Live Update.

Each row appears only where it can be honoured — the first where `AppResidency.available`, the second
where `CallSessionHost.showsCallOutsideApp` — and the whole section, heading included, is not drawn
where neither is. **Today that is the three desktops, iOS and Android** (on a Mac, the call row only on macOS 27.3 or later). An iPhone or iPad has the one switch,
**Show calls as a Live Activity** (Apple's own name: the Lock Screen on every iPhone, the Dynamic Island
on those with one). An Android phone has the one switch **Show calls in the status bar**: the call as a
chip with its time (Android 12+) and a Live Update (Android 16; on Samsung phones, the Now Bar). Off, the
call stays in the notification shade, which it needs to keep running. The desktops have the other, titled "Keep running in the menu
bar" on a Mac, "…in the notification area" on Windows and "…in the tray" on Linux. Its on-state subtitle
is `keepRunningSettingDetail`: the same on Mac and Windows apart from where to quit from, and on Linux
it adds that a desktop with no tray minimises the window instead while you are in a call. The call
setting is not offered on Windows, Linux or a Mac before 27.3, which always show their call; on a Mac
on 27.3 or later it is the same **Show calls as a Live Activity**, and off means the call is shown at
the notch or in the menu bar instead. It does not yet say when the person
has turned promoted notifications off for Raindrop in Android's own settings. See
[Background and live calls](background-and-live-calls.md).

### Identity & devices

One row — this device's name and how many other devices are paired — opening `/settings/identity`.
It has a page of its own because it belongs to the person rather than to this device or a server.

### Servers on this device

Every server from `serversControllerProvider` (see [Servers & sessions](servers-and-sessions.md)) with
its `host:port`. Tapping a row opens that server's settings; its ⋮ menu offers **Leave server** and
**Remove server…** — the same entries, and the same code, as the rail's server menu
([`server_actions.dart`](../lib/features/servers/widgets/server_actions.dart); see
[Leaving or removing a server](servers-and-sessions.md#leaving-or-removing-a-server)).

## `IdentitySettingsScreen`

A page around [`IdentitySettingsSection`](../lib/features/identity/widgets/identity_settings_section.dart):
nudges when the recovery words are due a check or this is the only device, this device (renamable) and
the other paired devices, pairing a device, new recovery words, checking them, the authenticator and new
backup codes, the cloud backup (iCloud Keychain / Google), and how this device is unlocked. See [Identity](identity.md).

## `ServerSettingsScreen`

What belongs to one server, for the server in its route — not the active one, so it can be opened for
any server from the rail or the device's server list. It needs no session, so it opens for a server
that is down or signed out too.

- A header with the server's name and `host:port`.
- **Your account** — your username there, and the dialog that
  [changes it](members-presence.md#changing-your-username); only while signed in.
- **Encryption** — [`EncryptionSettingsSection`](../lib/features/security/widgets/encryption_settings_section.dart)
  for that server: says so when the server offers no end-to-end encryption, when this device is not
  set up there yet, or when it cannot be read; otherwise this device and the account's other devices
  there, and a row for each changed identity key waiting for the person's decision (opens the
  safety-number dialog). See [Crypto](crypto.md).
- **Members → Roles** — opens [`RolesScreen`](roles.md) for that server. Shown only when the server's
  permission catalogue can be read, so a signed-out server or one without role management does not offer
  it. See [Roles](roles.md).
- **Members → Moderation** — opens [`ModerationScreen`](members-presence.md#removing-a-member)
  ("Removed members and invites") for that server: bans with *Let back in*, invites with *Withdraw*, and
  *Make an invite*. Shown only when the caller holds `kick_members`, `ban_members` or `create_invites`.
- **Members → Reported messages** — opens [`ReportsScreen`](members-presence.md#reported-messages) for that
  server. Shown only when the server advertises `moderation.reports.v1` and the caller is an
  administrator (`administrator`, which the owner has too). It shows how many reports are open, hidden at zero
  (`openReportCountProvider`).
- **Leave this server** — *Leave server* (`showLeaveServerDialog`) and *Remove server…*
  (`confirmRemoveServer`). Once the server is gone from `serversControllerProvider` — from here or
  anywhere else — the page closes itself.

## `ThemeEditorScreen`

[`theme_editor_screen.dart`](../lib/features/settings/screens/theme_editor_screen.dart) — a
color-by-hex-field form for `name`, `brightness`, `seedColor`, and the five `AppSurfaces` colors (see
[Theming](theming.md#appsurfaces--what-things-are-painted-on)).

Takes two navigation `extra` arguments (see [Routing](routing.md)):

- `starting` — the `AppThemeDefinition` to pre-fill every field from.
- `editing` — `null` when creating a brand-new theme (name defaults to `"<starting name> copy"`), or
  the existing custom theme being edited in place. **Editing a built-in theme is impossible by
  construction**: `DeviceSettingsScreen` never sets `editing` for a built-in row, so saving from that state
  always creates a new custom theme rather than mutating `light.json`/`dark.json`.

Saving calls `ThemeCatalogController.addOrUpdate(...)`, which persists to
`AppPrefs.customThemesJson` (see [Storage](storage.md)).

## Related

- [Theming](theming.md) — the full theme model this screen edits.
- [Servers & sessions](servers-and-sessions.md) — what leaving and "removing" a server actually clear.
- [Identity](identity.md) — what the Identity & devices page manages.
- [Storage](storage.md) — where settings data is persisted.
