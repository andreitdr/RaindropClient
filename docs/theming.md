# Theming

What the app looks like: what things are painted on, and the themes. The colours are worked out in Rust
([`core/look`](../crates/raindrop_core/src/look)), so they are the same everywhere. Each UI has the shapes:
[Apple](../apps/apple/Raindrop/Look), [Android](../apps/android/app/src/main/kotlin/com/raindrop/client/look),
[Windows and Linux](../apps/desktop/ui/look.slint).

## The look

**Ground and sheet.** The servers, the channels and the members lie on one ground. The conversation or the call is a rounded
sheet on it, 8 px in from the edge, and on a phone the whole screen. Colours are flat, without blur.

**Two shapes mean something**, and are used for nothing else:

- **A drop is a server.** It grows out of a circle for the one that is open. Its path is the [icon](app-icon.md)'s, so change
  them together.
- **A ripple is a voice.** It spreads from whoever is speaking.

Both are still when the system asks for less motion.

**One warm colour**, the lamp, is only for what wants the person: something unread, a mention.

| | |
|---|---|
| Gaps | 4, 8, 12, 16, 24 |
| Corners | Sheet 18, card 14, control 10, small 6 |
| Motion | 140 and 240 ms |

**The typeface** is Commissioner (`assets/fonts`, SIL Open Font License). Names of places, such as a server, a channel or a
page, are in its flared cut. Headings are in sentence case.

Somebody without a picture has a tone of their own, worked out from their id and so the same on every device.

## A theme

A name, light or dark, an accent, and six colours to paint on:

```json
{
  "id": "dark",
  "name": "Dark",
  "brightness": "dark",
  "seedColor": "#8BA2FF",
  "surfaces": {
    "rail": "#15222C",
    "sidebar": "#15222C",
    "chat": "#1D2D39",
    "raised": "#283B49",
    "onlineIndicator": "#4FCB8D",
    "attention": "#F2B45C"
  }
}
```

| Colour | For |
|---|---|
| `rail`, `sidebar` | The ground |
| `chat` | The sheet, and the channel that is open |
| `raised` | Cards, menus, dialogs, the place to write |
| `onlineIndicator` | Being there, and speaking |
| `attention` | The lamp. Themes from before it get a usual one |

[`Theme::palette`](../crates/raindrop_core/src/look/theme.rs) makes every other colour of these. **Nothing is ever
unreadable**: text, the accent and the lamp are moved lighter or darker until they have a contrast of 4.5 to 1 on every
surface, and body text 7 to 1. The tests check that with odd accents too, and against samples of the client before this one
(`crates/raindrop_core/tests/samples/palettes.jsonl`).

**Two are shipped**, `assets/themes/light.json` and `dark.json`, compiled in. Edit the file to change one.

**The person's own** are in the [preferences](storage.md) in the same format, and follow their devices with the
[vault](device-sync.md#settings-that-follow). A shipped one can be copied but not changed or deleted, and nothing that
arrives in the vault can replace one. *Match system* picks light or dark by the system. Deleting the theme in use goes back
to that.

**On an iPhone the theme is set on the window**, and not with SwiftUI's `preferredColorScheme`. That changes the whole scene,
which is where the app reads what the system has, so *Match system* would match the app itself
([`Brightness.swift`](../apps/apple/Raindrop/Look/Brightness.swift)).

They are made in the [settings](settings.md#appearance). A drawing of the main view at the top of the page shows every change
at once, and a colour that is no colour yet changes nothing.
