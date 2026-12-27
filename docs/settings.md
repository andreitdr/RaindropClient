# Settings

The settings pages, what each one holds and how it is opened. The code is in
[`lib/features/settings/`](../lib/features/settings/).

## Contents

- [The pages](#the-pages)
  - [How they are opened](#how-they-are-opened)
  - [The navigation pane on wide windows](#the-navigation-pane-on-wide-windows)
- [`DeviceSettingsScreen`](#devicesettingsscreen)
  - [Theme](#theme)
  - [Layout](#layout)
  - [Chat](#chat)
  - [Voice & video](#voice--video)
  - [Background](#background)
  - [Identity & devices](#identity--devices)
  - [Servers on this device](#servers-on-this-device)
- [`IdentitySettingsScreen`](#identitysettingsscreen)
- [`ServerSettingsScreen`](#serversettingsscreen)
- [`ThemeEditorScreen`](#themeeditorscreen)
- [Related](#related)

## The pages

Settings are split by what they belong to:

| Page | Route | Screen | Opened from |
|---|---|---|---|
| **Device settings** | `/settings` | [`DeviceSettingsScreen`](../lib/features/settings/screens/device_settings_screen.dart) | The **User settings** button; the *User settings* link on `SignInPane` and `ServerUnreachablePane` |
| **Identity & devices** | `/settings/identity` | [`IdentitySettingsScreen`](../lib/features/settings/screens/identity_settings_screen.dart) | Device settings |
| **Server settings** | `/servers/:serverId/settings` | [`ServerSettingsScreen`](../lib/features/settings/screens/server_settings_screen.dart) | The server's name above its channel list; *Server settings* in the rail's server menu; a row of Device settings' server list |

There are also `/settings/layout` and `/settings/theme-editor` (see [Routing](routing.md)).

Each page keeps its content in a centred column at most 720px wide on a wide window (`readablePadding`; see
[Native feel per platform](native-feel-per-platform.md#readable-width-and-density)), and full width, less a 16px gutter,
on a phone.

### How they are opened

The **User settings** button (`app.settings` in the [layout](layout.md)) is beside the person's name, in the user panel at
the foot of the channel list. By default it is only there and no longer in the rail. The layout requires it in at least
one slot, and a saved layout that has it in the rail keeps it there.

A server that is signed out or unreachable shows no channel list, and so no user panel. `SignInPane` and
`ServerUnreachablePane` therefore carry a *User settings* link of their own.

### The navigation pane on wide windows

From **840px** wide (Material's expanded class: every desktop window but a narrow one, and a tablet held sideways;
`useSettingsSideNav`), the three pages are one
[`SettingsShell`](../lib/features/settings/widgets/settings_shell.dart): a 240px navigation pane on the sidebar's colour,
and the chosen entry beside it under its own heading, in the same readable column.

| Group | Entries | Shows |
|---|---|---|
| **This device** | Appearance, Layout, Chat, Voice & video | `ThemeSettingsSection`, `LayoutSettingsSection` ([`device_settings_sections.dart`](../lib/features/settings/widgets/device_settings_sections.dart)), `ChatSettingsSection`, `VoiceSettingsSection` + `BackgroundSettingsSection` |
| **You** | Identity & devices | `IdentitySettingsSection` |
| **Servers** | One per server on this device | `ServerSettingsBody` (what `ServerSettingsScreen` shows) |

Each route opens the shell at its own entry (`SettingsDestination.appearance`, `.identity`, `.server(id)`), so the
server's name above its channel list still lands on that server.

Choosing another entry is local state, not navigation. The back arrow (or the close button) still returns to wherever
settings were opened from. What an entry opens (the theme editor, the layout editor, Roles, moderation, reports) is
pushed over the shell. A server left or removed while its entry is shown falls back to Appearance.

Below 840px each route is its own scrolling page. Device settings then links to Identity & devices and lists the servers.

## `DeviceSettingsScreen`

Everything that belongs to this device, whichever server is open. On a wide window these are the shell's **This device**
entries.

### Theme

Shown as cards, each a small picture of the main view in that theme's colors, with a checkmark on the active one:

- "Match system" (selects `kSystemThemeId`), drawn half light and half dark
- every theme in `themeCatalogProvider`, built-in and custom ([Theming](theming.md#themes)). Custom themes also have edit
  and delete buttons.

"New theme" pushes `/settings/theme-editor` with the *currently active* theme as the starting point. Deleting a theme asks
for confirmation through `showAdaptiveConfirm` ([Native feel per platform](native-feel-per-platform.md)). If the deleted
theme was active, the selection falls back to `kSystemThemeId`.

The chosen theme, the person's own themes, the layout and per-member call volumes follow the person to their other devices
through the vault ([Device sync](device-sync.md#settings-that-follow)).

### Layout

"Customize layout" opens `/settings/layout`, the [layout editor](layout.md#the-editor): move, resize and hide the main
view's panes and buttons, reset, import and export. The subtitle says whether a custom layout is in use. It is disabled
under 680px, where the main view is the narrow layout that a saved layout does not arrange.

### Chat

[`ChatSettingsSection`](../lib/features/settings/widgets/chat_settings_section.dart) has two settings.

**Show when I am typing** (`sendTypingProvider`) is on by default. Off, others never see that you are writing; you still
see them. It is saved in `AppPrefs` as `chat.send_typing` and follows the person's devices as `chat.typing`. See
[Messages & chat](messages-chat.md#typing).

**Keep messages** (`keepMessagesProvider`, `AppPrefs.keepMessagesDays`, saved as `chat.keep_messages_days`) applies to
every server. It offers Forever (the default), 1 year, 90 days or 30 days; any count from 30 to 36500 days is valid.

- Older messages are erased for good: they cannot be read again, and search no longer finds them.
  `messageJanitorProvider` does the erasing.
- Choosing a shorter time asks first, since it erases at once. Choosing a longer one does not.
- The choice travels as the vault's `chat.keep_days`. This device erases at once. Each of the person's others that keeps
  messages for longer [asks first](device-sync.md#nothing-is-erased-without-asking), and a longer time is simply followed.
- Only a choice made after the setting began to travel is carried, never a value a device already had.
- A device that holds no messages yet (just paired, or just set up with the recovery words) takes the vault's days
  without asking, as it has nothing to erase.

See [Messages & chat](messages-chat.md#disappearing-messages).

### Voice & video

[`VoiceSettingsSection`](../lib/features/voice/widgets/voice_settings_section.dart) reads and writes
`voiceSettingsProvider`. Changes reach a call in progress immediately.

- **Camera & effects**, described below.
- **Microphone and speakers**, on the desktops only (`canChooseAudioDevices`). Phones let the OS route audio.
- **Output volume**, 0–200%, multiplied into every member's own volume.
- **Echo cancellation, noise suppression and automatic gain control.**

There is no microphone volume ([Voice](voice.md#ui)). Per-member volume, local mute and a hidden camera are set from the
member menu in a call, not here.

**Camera & effects** opens the same sheet as the camera button in a call
([`camera_effects_sheet.dart`](../lib/features/voice/widgets/camera_effects_sheet.dart)): a live preview, the camera
picker, the quality, and the background effect. The effect is none, blur with a strength slider, or a picture of your own
chosen through the usual file dialog. Unlike the audio devices it is shown on every platform, since a phone's front and
back cameras are two devices.

Where effects cannot run (Windows and Linux, or a build with no segmentation model: `cameraEffectsAvailable`), the effect
rows are disabled with a reason and the preview still shows the plain camera.

What is remembered is *which* camera and *which* effect, never whether the camera is on. Mute and deafen carry over from
one call to the next, and a camera does not. See [Voice](voice.md#camera).

### Background

[`BackgroundSettingsSection`](../lib/features/settings/widgets/background_settings_section.dart) comes after Voice & video
and reads and writes `backgroundSettingsProvider` (`BackgroundSettings`, saved in `AppPrefs` as `settings.background`). It
has two switches, both on by default. Each row appears only where it can be honoured, and the whole section, heading
included, is not drawn where neither is.

| Switch | Shown where | On |
|---|---|---|
| **Keep running when closed** | `AppResidency.available`: the three desktops | Closing the window hides it instead of quitting |
| **Show calls outside the app** | `CallSessionHost.showsCallOutsideApp`: phones and tablets, and a Mac on macOS 27.3 or later | The call is on the Lock Screen and the Dynamic Island, or in the status bar and as a Live Update |

**Keep running** is titled per platform by `keepRunningSettingTitle`: "Keep running in the menu bar" on a Mac, "…in the
notification area" on Windows and "…in the tray" on Linux. Its on-state subtitle is `keepRunningSettingDetail`. Mac and
Windows differ only in where to quit from. Linux adds that a desktop with no tray minimises the window instead while you
are in a call.

**Showing calls** is titled by `showCallSettingTitle`, with `showCallSettingDetail` as the subtitle:

- **iPhone and iPad: "Show calls as a Live Activity"** (Apple's own name). The call is on the Lock Screen of every iPhone
  and in the Dynamic Island on those with one.
- **Android: "Show calls in the status bar".** The call is a chip with its time (Android 12+) and a Live Update (Android
  16; on Samsung phones, the Now Bar). Off, the call stays in the notification shade, which it needs to keep running. The
  setting does not yet say when the person has turned promoted notifications off for Raindrop in Android's own settings.
- **macOS 27.3 or later: "Show calls as a Live Activity".** Off, the call is shown at the notch or in the menu bar.

Windows, Linux and a Mac before 27.3 always show their call, so they are not offered this one. See
[Background and live calls](background-and-live-calls.md).

### Identity & devices

One row, with this device's name and how many other devices are paired, opens `/settings/identity`. It has a page of its
own because it belongs to the person and not to this device or a server.

### Servers on this device

Every server from `serversControllerProvider` ([Servers & sessions](servers-and-sessions.md)) with its `host:port`.
Tapping a row opens that server's settings. Its ⋮ menu offers **Leave server** and **Remove server…**, with the same
entries and code as the rail's server menu
([`server_actions.dart`](../lib/features/servers/widgets/server_actions.dart); see
[Leaving or removing a server](servers-and-sessions.md#leaving-or-removing-a-server)).

## `IdentitySettingsScreen`

A page around
[`IdentitySettingsSection`](../lib/features/identity/widgets/identity_settings_section.dart). At the top it shows nudges
that need the person: a device waiting to join without the authenticator, a lost device still to be cut off, an identity
replacement still to finish, the recovery words due a check, or this being the only device. Then it has:

- this device (renamable) and the other paired devices, with how each one's [sync](device-sync.md) stands
- *Pair a device*
- *I lost a device* and *Replace my identity*
- *New recovery words*, *Check my recovery words*, and *Retire older recovery words* when a server still answers to older
  ones
- the authenticator and new backup codes
- the cloud backup (iCloud Keychain / Google)
- how this device is unlocked

See [Identity](identity.md).

## `ServerSettingsScreen`

What belongs to one server. The server is the one in the route and not the active one, so the page can be opened for any
server from the rail or the device's server list. It needs no session, so it opens for a server that is down or signed
out too. Once the server is gone from `serversControllerProvider`, whether from here or anywhere else, the page closes
itself.

From top to bottom:

- **A header** with the server's name and `host:port`.
- **Your account**: your username there, and the dialog that
  [changes it](members-presence.md#changing-your-username). Only while signed in.
- **Members**, shown only when the server's permission catalogue can be read, so not for a signed-out server or one
  without role management:

  | Row | Opens | Shown to |
  |---|---|---|
  | *Roles* | [`RolesScreen`](roles.md) | everybody |
  | *Removed members and invites* | [`ModerationScreen`](members-presence.md#removing-a-member): bans with *Let back in*, invites with *Withdraw*, and *Make an invite* | holders of `kick_members`, `ban_members` or `create_invites` |
  | *Reported messages*, with how many are open (`openReportCountProvider`, hidden at zero) | [`ReportsScreen`](members-presence.md#reported-messages) | administrators (`administrator`, which the owner has too), when the server advertises `moderation.reports.v1` |

- **Encryption**:
  [`EncryptionSettingsSection`](../lib/features/security/widgets/encryption_settings_section.dart) for that server. It
  shows this device and the account's other devices there, and a row for each changed identity key waiting for the
  person's decision, which opens the safety-number dialog. It says so when the server offers no end-to-end encryption,
  when this device is not set up there yet, or when the state cannot be read. See
  [Crypto](crypto.md#where-it-shows-in-the-app).
- **Leave this server**: *Leave server* (`showLeaveServerDialog`) and *Remove server…* (`confirmRemoveServer`).

## `ThemeEditorScreen`

[`theme_editor_screen.dart`](../lib/features/settings/screens/theme_editor_screen.dart) is a form for `name`,
`brightness`, `seedColor` and the six `AppSurfaces` colors
([Theming](theming.md#appsurfaces-what-things-are-painted-on)), each color typed as hex, with a live preview at the top.

It takes two navigation `extra` arguments ([Routing](routing.md)):

- `starting`: the `AppThemeDefinition` to pre-fill every field from.
- `editing`: `null` when creating a new theme (the name defaults to `"<starting name> copy"`), or the existing custom
  theme being edited in place.

**A built-in theme cannot be edited.** `ThemeSettingsSection` never sets `editing` for one, so saving from that state
always creates a new custom theme and leaves `light.json` and `dark.json` alone.

Saving calls `ThemeCatalogController.addOrUpdate(...)`, which persists to `AppPrefs.customThemesJson`
([Storage](storage.md)), and makes the theme the active one.

## Related

- [Theming](theming.md): the full theme model the editor works on.
- [Servers & sessions](servers-and-sessions.md): what leaving and removing a server clear.
- [Identity](identity.md): what the Identity & devices page manages.
- [Storage](storage.md): where settings are persisted.
