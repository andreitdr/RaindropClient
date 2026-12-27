# Layout

The user can rearrange the main view (server rail, channel list, chat, member list, and the buttons in them): reorder
and resize panes, move buttons between toolbars, and hide the member list or any button. This page covers the model, the
file it is saved in, how it is drawn and the editor.

- Code: [`lib/core/layout/`](../lib/core/layout/) has the format, the file and the generic widgets.
  [`lib/features/home/layout/`](../lib/features/home/layout/) has the main view's panes, slots, buttons and defaults.
- Editor: [`layout_editor_screen.dart`](../lib/features/settings/screens/layout_editor_screen.dart), route
  `/settings/layout`.

## Contents

- [What the layout covers](#what-the-layout-covers)
- [The model](#the-model)
  - [Panes](#panes)
  - [Slots](#slots)
  - [What cannot be removed](#what-cannot-be-removed)
  - [Search and pins](#search-and-pins)
- [`normalize`: the one validator](#normalize-the-one-validator)
  - [Unknown ids are kept](#unknown-ids-are-kept)
  - [New buttons do not reach saved layouts](#new-buttons-do-not-reach-saved-layouts)
- [The file](#the-file)
- [Rendering](#rendering)
  - [The widgets](#the-widgets)
  - [The member list](#the-member-list)
  - [The server rail](#the-server-rail)
- [The editor](#the-editor)
  - [Moving panes and buttons](#moving-panes-and-buttons)
  - [Reset, import and export](#reset-import-and-export)
  - [Keeping the preview inert](#keeping-the-preview-inert)
- [Adding a button or a slot](#adding-a-button-or-a-slot)
- [Tests](#tests)
- [Related](#related)

## What the layout covers

The layout is a **local file**, one per install, applied to **every server**. No server can read it. It follows the
person's other devices through the encrypted vault ([Device sync](device-sync.md#settings-that-follow)).

It arranges the **wide layout only** (680px and up). The narrow drawer layout keeps its shape: server rail and channel
list in the left drawer, the member list in the right one. Its toolbars (the rail's footer and the user panel inside the
drawer, and the chat's top bar) still use the saved buttons, and a member list hidden in the layout is hidden there too.

## The model

[`LayoutConfig`](../lib/core/layout/layout_config.dart) is two things:

- **`panes`**: `PaneLayout {id, width?, visible}` in left-to-right order. A pane with no width fills the space the others
  leave (the chat).
- **`slots`**: slot id → ordered button ids. A slot is a toolbar inside a pane.

Ids are open strings, defined in [`main_layout_ids.dart`](../lib/features/home/layout/main_layout_ids.dart). They are
written to disk, so add new ones and never rename these.

The rules live with the feature and not in `core/`. [`main_layout.dart`](../lib/features/home/layout/main_layout.dart)
defines `mainDefaultLayout`, `mainLayoutRules` and `mainLayoutButtons`, and `main.dart` hands the rules to
`layoutRulesProvider`.

### Panes

| Pane | Rule | Its toolbar (`PaneRule.slot`) |
|---|---|---|
| `servers` (rail) | Required. Fixed at 76px, because its server icons are a fixed size. | `rail.footer` |
| `channels` | Required. 220–440px, 300 by default (`kChannelsDefaultWidth`). | `user.trailing` |
| `content` (chat / voice view) | Required. Fills the rest. | `topBar.trailing` |
| `members` | Can be hidden. 180–400px, 240 by default. | none, so it takes no buttons |

At 300px the channel list shows a 25-character username whole, on its own row above the user panel's buttons.

### Slots

| Slot | Where | Default buttons |
|---|---|---|
| `rail.footer` | Under the server list, drawn as large round rail buttons | `server.add` |
| `user.trailing` | Under the signed-in user's name, at the foot of the channel list | `voice.mute`, `voice.deafen`, `voice.camera`, `app.settings` |
| `topBar.trailing` | Right end of the chat/voice pane's top bar | `messages.search`, `messages.pins`, `members.toggle` |

Two more buttons are in the registry but not in the defaults: `voice.screen` (share screen) and `voice.speakerphone`.
They can be added in the editor.

### What cannot be removed

The rail, channel list and chat can move but never be hidden, since they are how servers, channels and messages are
reached.

**User settings** (`app.settings`, opening [Device settings](settings.md)) must stay in at least one slot, since the
editor is behind it. By default it is only beside the user. The same button may sit in several slots, but a slot never
lists one twice.

A server's own settings are not a slot button. They open from the server's name and the rail's server menu.

### Search and pins

`messages.search` opens [message search](messages-chat.md#searching). It shows only when this device is set up for
encryption on the active server. Cmd+F (Ctrl+F outside Apple platforms) in a chat works with or without the button.

`messages.pins` opens the channel's [pinned messages](messages-chat.md#pinned-messages). It needs the same setup and
`messages.pins.v1` on the active server, and shows only in a text channel that is not a direct one.

A layout customised before either button existed does not get it by itself. Add it in the layout editor.

## `normalize`: the one validator

`LayoutConfig.normalize(LayoutRules)` runs on load, on import, after every edit in the editor and before saving, so
nothing downstream copes with an invalid layout. It:

- keeps the first of a pane listed twice
- puts back a pane the defaults have but the file lacks, next to its default neighbour
- gives a missing slot its default buttons (an *emptied* slot stays empty)
- clamps widths to the pane's range, and resets widths that cannot change
- makes required panes visible
- de-duplicates each slot
- returns a required button with no slot to its default slot

### Unknown ids are kept

A pane, slot or button this build does not know survives a load and save, and renders as nothing. So an older build does
not destroy a layout from a newer one, and later plugins can add their own ids. In the editor an unknown button is a
generic chip that can still be moved or removed.

### New buttons do not reach saved layouts

`normalize` never *adds* a button to a slot that already exists, so an existing user's saved `layout.json` never gets a
button that a later build adds to the defaults. Only a new install, or Reset, picks up a changed default.

A new button that must be reachable therefore has to live somewhere the layout does not control as well. The camera and
share buttons are in the voice view's in-call controls for this reason.

## The file

[`LayoutStore`](../lib/core/layout/layout_store.dart) keeps `<application support>/layout.json` (the same directory as
the crypto stores) as pretty-printed JSON:

```json
{
  "version": 1,
  "panes": [
    { "id": "members", "width": 260.0, "visible": true },
    { "id": "servers", "width": 76.0, "visible": true },
    { "id": "channels", "width": 300.0, "visible": true },
    { "id": "content", "visible": true }
  ],
  "slots": {
    "rail.footer": ["server.add"],
    "user.trailing": ["voice.mute", "voice.deafen", "app.settings"],
    "topBar.trailing": ["messages.search", "messages.pins", "members.toggle"]
  }
}
```

- **No file means the default layout.** Saving a layout equal to the default deletes the file, so a later build's new
  default reaches installs that never customised anything.
- It is saved atomically (`layout.json.tmp`, then renamed).
- A file that is not a layout is **moved to `layout.json.bad`** and the app starts on the default. It is never
  overwritten, so a hand edit gone wrong can be recovered.
- A higher `version` is still read, since every field is optional. The file is rewritten at this build's version on the
  next save.

It is a file and not an `AppPrefs` key because it is meant to be the user's: exported, copied to another machine,
imported. See [Storage](storage.md).

It is loaded before `runApp`, like `AppPrefs` ([Architecture overview](architecture-overview.md#load-before-runapp-pattern)).
`main.dart` overrides `layoutStoreProvider` and `initialLayoutProvider`. `layoutConfigProvider` (`LayoutController`) serves
the normalized layout and `save`s it.

## Rendering

### The widgets

- [`LayoutScope`](../lib/core/layout/layout_scope.dart) is an `InheritedWidget` carrying the layout, the button registry,
  the editor's hooks when editing, and `collapsedPanes` (panes the window is too narrow for right now). `HomeShell`
  provides the saved layout; the editor provides its draft.
- [`LayoutRow`](../lib/core/layout/layout_row.dart) is the row of panes, in order and at their widths. A pane the builder
  returns null for (an unknown id, or one this screen lacks) is skipped.
- [`LayoutSlot`](../lib/core/layout/layout_slot.dart) is a toolbar. It draws the slot's buttons through the registry
  (`LayoutButtonSpec.build(context, SlotStyle)`) as rail buttons or compact icon buttons. `ServerRail`, the channel
  sidebar's user panel and the chat/voice top bar each hold one.

`MainView` (in [`home_shell.dart`](../lib/features/home/screens/home_shell.dart)) is the view itself, arranged by the
nearest `LayoutScope`. So the editor's preview is the real view, not a mock-up.

### The member list

The member list shows while the chat keeps at least `kMinContentWidth` (440px) beside it. With the default widths that
takes a 1056px window. Narrower, it folds behind the **Members** button (`members.toggle`), wherever that is placed.
`revealedPanesProvider` remembers the toggle for this run only.

Under 680px the member list is always folded, into the narrow layout's right-hand drawer, and the same button opens that
drawer (it opens the enclosing `Scaffold`'s end drawer when there is one). The button draws nothing while the member list
fits, or when the layout hides it.

### The server rail

On a server with `notifications.v1`, each server in the rail has:

- an **unread dot** at the rail's left edge, unless it is the server that is open
- a small **crossed-out bell** at the avatar's corner when the server is muted, and "(muted)" in its tooltip
- **Mark as read**, and **Mute server…** or **Unmute server**, in its menu

The menu opens by right-click on a desktop or a long press on touch. It is `ServerAction` in
[`server_actions.dart`](../lib/features/servers/widgets/server_actions.dart): `markAsRead`, `mute`, `unmute`, settings,
leave and remove. Settings' list of servers shares the menu without the notification entries. See
[Notifications](notifications.md).

## The editor

Settings → Layout → **Customize layout** (disabled under 680px) opens a full-screen route showing `MainView` for the
active server as a live preview, over a draft. Nothing is written until **Save**. Cancel (or back) with unsaved changes
asks before discarding.

### Moving panes and buttons

**Panes.** Each is outlined, with a handle in its middle. Drag it onto another pane's left or right half to move it there
(anywhere on that pane, its handle included). The eye button hides it (member list only). Resizable panes have a grip on
the edge facing the chat.

**Buttons.** The tray under the preview lists every button.

- Drop one **anywhere on a pane** and it joins the end of that pane's own toolbar (`PaneRule.slot`: the rail's footer, the
  channel list's user panel, the chat's top bar). The member list has no toolbar and takes none.
- Drop it **on a chip** in a slot and it lands exactly there, which is how buttons are reordered. The slot is the finer
  target and wins over the pane, decided by asking the pane's `LayoutEditBarrier` whether a slot is under the pointer
  (`layoutSlotUnder`).
- Drop a button **on the tray** to remove it, or a pane to hide it. The tray refuses the last Settings button and required
  panes, and says why. Hidden panes are listed there to show again.

Both pane-wide drop zones sit **above** the pane handle and resize grip in the `Stack`. They take no pointer events while
nothing is dragged. Underneath, they would lose every drop aimed at the middle of a pane, which is where the handle is.

### Reset, import and export

- **Reset to default** puts the draft back to the stock layout. Save then deletes the file.
- **Import… / Export…** (desktop only, through `file_selector`): import reads and normalizes a file into the draft, and
  export writes the draft. Export writes straight to the chosen file and so is not atomic, because the macOS sandbox
  allows only that file and not a temporary one beside it. The `com.apple.security.files.user-selected.read-write`
  entitlement this needs is already present.

### Keeping the preview inert

[`LayoutEditBarrier`](../lib/core/layout/layout_edit_barrier.dart) wraps each pane and absorbs every pointer event
(clicks, scrolls, hovers) **except over a slot** (`LayoutHitThrough`). An `IgnorePointer` cannot do this, because nothing
below it can opt back in.

The whole preview is in `ExcludeFocus`. The shell's one-off reactions (the question about a device waiting to join the
account, the call-ended notice) are skipped while editing. A window too narrow for every pane scales the preview down so
that the chat is not crushed. A server that is not signed in shows placeholders for the panes it has no content for.

## Adding a button or a slot

- **Button**: an id in `MainButtons` and an entry in `mainLayoutButtons` (label, icon, and a `build` for both
  `SlotStyle`s). It appears in the editor's tray at once. Add it to `mainDefaultLayout` to show it by default; installs
  with a saved layout [get it only by adding it](#new-buttons-do-not-reach-saved-layouts).
- **Slot**: an id in `MainSlots`, a `LayoutSlot(id)` where it belongs, and its default buttons in `mainDefaultLayout`.
  Saved layouts pick those up, since a missing slot gets its defaults. Name it as a pane's `PaneRule.slot` as well, so a
  button dropped on that pane has somewhere to go.

## Tests

[`test/core/layout/`](../test/core/layout/) covers the model and `normalize`, edits, JSON and the file store
(`layout_config_test.dart`), and has a widget test that panes are inert in the editor while slot chips still drag
(`layout_editing_test.dart`).

[`test/features/settings/layout_editor_parts_test.dart`](../test/features/settings/layout_editor_parts_test.dart) drives
the editor's own pieces: dropping a button from the tray onto a chip, into an emptied slot and onto a bare pane, dropping
a pane over another's handle, and bringing a hidden pane back. The pieces live in
[`widgets/layout_editor_parts.dart`](../lib/features/settings/widgets/layout_editor_parts.dart) and not in the screen,
because the screen needs a live session to show anything.

## Related

- [Settings](settings.md#layout): where the editor is opened.
- [Native feel per platform](native-feel-per-platform.md#the-responsive-shell): the breakpoints.
- [Storage](storage.md): the layout file beside `AppPrefs` and `SecureStore`.
