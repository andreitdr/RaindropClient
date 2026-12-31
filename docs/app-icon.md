# App icon

A raindrop that is also a speech bubble, with three dots as for somebody who is typing, on a gradient of the accent
`#4C6FFF`.

It is drawn once, in [`tool/icons/make_svgs.py`](../tool/icons/make_svgs.py): the drop's path, the dots, the colours, and how
each system frames it. Everything else is made from that and committed:

```bash
tool/icons/gen_icons.sh
```

That takes a Mac, whose own tools draw the pictures. **Never change a picture by hand**, as the next run would undo it. The
drop is drawn in the app too, for a server, so change its path [there](theming.md#the-look) as well.

| System | Where | Adapts to |
|---|---|---|
| iOS, macOS 26 and later | `apps/apple/Raindrop/AppIcon.icon` | Light, dark, clear and tinted glass, all drawn by the system |
| iOS before that | `AppIcon` in `Assets.xcassets`, one picture each for light, dark and tinted | Dark and tinted home screens |
| macOS before that | The same set, 16 to 1024 px, inset as Apple's own icons are | — |
| Android | `mipmap-*/ic_launcher*` | Any shape a launcher cuts, and themed icons |
| Windows | `apps/desktop/raindrop.ico`, 16 to 256 px | — |
| Linux | `packaging/linux/raindrop.png` and `raindrop.svg` | Any size |

**In a Mac's menu bar** there is a smaller mark of one colour, `MenuBarIcon`, which the system tints.

The symbols on buttons are something else: Apple's own on Apple, and `assets/symbols` elsewhere, made by
[`tool/symbols`](../tool/symbols/src/main.rs) from Google's Material Icons.
