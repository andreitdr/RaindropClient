# Layout

The person can rearrange the main view: the order and widths of its panes, the buttons in its toolbars, and whether the
member list is there. It is one layout for every server, and no server sees it. It follows the person's other devices in
the [vault](device-sync.md#settings-that-follow).

| Where | What |
|---|---|
| [`core/layout`](../crates/raindrop_core/src/layout) | The layout, what may be done to it ([`rules.rs`](../crates/raindrop_core/src/layout/rules.rs)), and its file ([`store.rs`](../crates/raindrop_core/src/layout/store.rs)) |
| [`voice/tools.rs`](../crates/raindrop_app/src/voice/tools.rs) | What each button looks like now, and what it does |
| [`settings/layout.rs`](../crates/raindrop_app/src/screens/settings/layout.rs) | The editor |

It applies from 680 px. A narrower window shows [one pane at a time](platforms.md#by-width), but its toolbars
hold the same buttons.

## Panes

| Pane | Width | Hidden? | A button dropped on it goes to |
|---|---|---|---|
| `servers` | 76 | No | `rail.footer` |
| `channels` | 220 to 440, usually 300 | No | `user.trailing`, below the person's name |
| `content`: the chat or the call | The rest | No | `topBar.trailing` |
| `members` | 180 to 400, usually 240 | Yes | — |

300 px shows a name of 25 characters whole.

**The member list folds away** when the content would keep less than 440 px beside it, so under 1056 px with the usual
widths. Then the *Show members* button is there, and brings it for this run. In a narrow window it is a drawer on the right.

## Buttons

| Toolbar | Usually has |
|---|---|
| `rail.footer` | `server.add` |
| `user.trailing` | `voice.mute`, `voice.deafen`, `voice.camera` |
| `topBar.trailing` | `messages.search`, `messages.pins`, `members.toggle` |

`voice.screen` and `voice.speakerphone` can be added. A button may be in several toolbars, but in each only once. It shows
only where it does something: *Pinned messages* not in a direct conversation, *Speaker* only on a phone.

**The way to the settings is no such button.** It is always beside the person's name, as the editor is behind it. Older
versions had `app.settings` in a toolbar, and put it back into one when they read a layout without it. It is taken out of
whatever is read.

**The buttons below the name have to fit beside each other.** Each takes 40 px and the edges 16, on every system, so what
fits on one of the person's devices fits on all of them. All nine need 376 px, which is less than the pane's most. A layout
without that room can still be read, such as an older version's or an imported one, and is drawn with its buttons closer
together. The other toolbars have no such rule: nobody can widen the rail, and the chat is as wide as the window leaves it.

## What makes a layout valid

`Layout::normalize` runs wherever one is made: read, imported, edited or received. So nothing else has to expect a broken
one. Its comment lists what it does. Two things matter to whoever changes it:

- **Unknown ids are kept** and drawn as nothing, so an older version does not spoil a newer one's layout. Ids are on disk:
  add some, and never rename one.
- **A new button does not reach a saved layout**, only the usual one. So whatever a call needs is in the call's view as
  well, and search has a shortcut.

## The file

`layout.json`, in the app's folder. It is a file and not a preference because the person may copy and share it.

```json
{
  "version": 1,
  "panes": [
    { "id": "servers", "width": 76.0, "visible": true },
    { "id": "channels", "width": 300.0, "visible": true },
    { "id": "content", "visible": true },
    { "id": "members", "width": 240.0, "visible": true }
  ],
  "slots": {
    "rail.footer": ["server.add"],
    "topBar.trailing": ["messages.search", "messages.pins", "members.toggle"],
    "user.trailing": ["voice.mute", "voice.deafen", "voice.camera"]
  }
}
```

- The usual layout is no file at all, so that a later version's reaches whoever changed nothing.
- What cannot be read is put aside as `layout.json.bad`, so an edit gone wrong is not lost.
- A higher `version` is still read.

## The editor

*Settings > Layout > Customize layout*, which needs a window of 680 px. It shows the real panes with handles over them, and
nothing is kept until *Save*. Leaving with changes asks first.

- **A pane** is moved by its handle, to the left or right half of another. It is resized at the edge towards the content.
- **A button** dropped on a pane goes to the end of its toolbar, and on another button right before that one. *All buttons*
  below has every one there is, and takes back what is dropped on it. When it does not, it says why.
- **With too many buttons below the name** there is no *Save*. The toolbar, the edge to drag and the line in the tray turn
  red and say why, until the pane is wide enough or a button is taken away. It comes back when the pane is narrowed again.
- *Reset to default*, and on a computer *Import…* and *Export…*.

What is dragged goes by a text that a UI only carries. `LayoutRules::takes` says whether it may be dropped somewhere, so the
three UIs cannot disagree.

## Another button, or toolbar

A button is an id and a name in `rules.rs`, and what it looks like and does in `tools.rs`. No UI changes. A toolbar is an id
in `rules.rs` with its usual buttons, a list in `Bars`, and a place in each UI that draws it.
