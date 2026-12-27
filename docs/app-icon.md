# App icon

The icon is a raindrop that is also a speech bubble, with three typing dots, on a gradient of the brand accent
colour, `#4C6FFF`. This page covers where it is defined, how to regenerate it and what each platform gets.

## Contents

- [One source, generated everywhere](#one-source-generated-everywhere)
- [What each platform gets](#what-each-platform-gets)
  - [iOS and macOS](#ios-and-macos)
  - [The macOS menu bar item](#the-macos-menu-bar-item)
  - [Android](#android)
- [Related](#related)

## One source, generated everywhere

The artwork is defined once, in [`tool/icons/make_svgs.py`](../tool/icons/make_svgs.py): the drop's path, the
dots, the colours, and how each platform's version is framed. The accent is set there too (`ACCENT`), apart from
the themes' own `seedColor` in `assets/themes/*.json`. Every icon file in the repository is generated from it by:

```bash
tool/icons/gen_icons.sh
```

The script runs on macOS only. It rasterises with AppKit through `swift` (`tool/icons/render.swift`), so it needs
no other image tools, and it checks the Liquid Glass document with Xcode's `ictool` (with a warning if Icon
Composer is not installed). The flat SVGs it renders from go to `assets/icon/`.

Its outputs are committed, like the generated gRPC code, so a build (local or CI) runs nothing first. To change
the icon, edit `make_svgs.py`, rerun the script, and commit everything it changed. Never edit a generated file by
hand: the next run overwrites it.

## What each platform gets

| Platform | Files | Adapts to |
|---|---|---|
| iOS / iPadOS 26+ | `ios/Runner/AppIcon.icon` (Icon Composer document) | Light, dark, clear and tinted Liquid Glass, rendered by the system |
| iOS / iPadOS 15–25 | `ios/Runner/Assets.xcassets/AppIcon.appiconset`: one 1024px image each for light, dark and tinted | Dark and tinted home screens (iOS 18+) |
| macOS 26+ | `macos/Runner/AppIcon.icon` | Light, dark, clear and tinted Liquid Glass |
| macOS 12–25 | `macos/Runner/Assets.xcassets/AppIcon.appiconset`, 16–1024px | Nothing |
| Android 8+ | `mipmap-anydpi-v26/ic_launcher.xml` and `ic_launcher_{background,foreground,monochrome}.png` per density | Any launcher mask shape, parallax, and Android 13+ themed icons (the monochrome layer) |
| Android, legacy launchers | `mipmap-*/ic_launcher.png` | Nothing |
| Windows | `windows/runner/resources/app_icon.ico`, 16–256px | Nothing |
| Linux | `packaging/linux/raindrop.png` (512px) and `raindrop.svg` (scalable) | Any size; `build-packages.sh` installs both into `hicolor` |

### iOS and macOS

Both Apple projects carry their own copy of `AppIcon.icon`, listed in each `project.pbxproj` under the Runner's
resources. When Xcode 26 or later builds the app, the `.icon` supplies the icon on OS 26+, and the asset catalog
of the same name (`AppIcon`) is the fallback for older systems.

In the iOS fallback, Xcode derives every iPhone and iPad size from the 1024px images. The macOS fallback is inset
on Apple's 824pt grid, with a transparent margin.

### The macOS menu bar item

The menu bar item has its own, smaller mark: `macos_menubar.svg`, the mark's one-colour cutout in black, scaled
1.38 to fill its square. `gen_icons.sh` renders it at 18 and 36px into
`macos/Runner/Assets.xcassets/MenuBarIcon.imageset`, and copies that set's `Contents.json` from
[`tool/icons/menubar-imageset.json`](../tool/icons/menubar-imageset.json). That file marks it a template image, so
the system tints it for the light or dark menu bar.

### Android

The foreground keeps the mark inside the 66dp safe circle of the 108dp layer, so no launcher mask clips it. The
monochrome layer is the drop alone, with the dots cut through, because the launcher tints it a single colour.

## Related

- [Background and live calls](background-and-live-calls.md): the menu bar item, and what it shows during a call.
- [Theming](theming.md): the colours inside the app.
