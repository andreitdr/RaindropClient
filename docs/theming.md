# Theming

How the app looks: the ground and the sheet everything is painted on, the colors a theme supplies, the shared type and
spacing, and how built-in and custom themes are stored.

## Contents

- [The look](#the-look)
  - [Ground and sheet](#ground-and-sheet)
  - [Drops and ripples](#drops-and-ripples)
  - [Accent and contrast](#accent-and-contrast)
  - [Type, spacing and motion](#type-spacing-and-motion)
  - [Seeing the screens](#seeing-the-screens)
- [`AppSurfaces`: what things are painted on](#appsurfaces-what-things-are-painted-on)
- [Themes](#themes)
  - [`AppThemeDefinition`](#appthemedefinition)
  - [The built-in themes](#the-built-in-themes)
  - [Custom themes](#custom-themes)
  - [Choosing the active theme](#choosing-the-active-theme)
- [Related](#related)

## The look

### Ground and sheet

The rail, the channel list and the member list lie on one **ground**. The conversation (or the call) is a rounded
**sheet** on it ([`PaneSheet`](../lib/core/widgets/pane_sheet.dart), inset 8 px, so the layout can put it anywhere in
the row). On a phone the sheet is the whole screen. Colors are flat and solid, with no blur or translucency.

Panes wrap their content in [`Panel`](../lib/core/widgets/panel.dart), whose transparent `Material` gives a
`ListTile`/`InkWell` a surface to paint on.

### Drops and ripples

Two shapes mean something, and are used for nothing else:

- **A drop is a server.** `DropBorder` ([`drop.dart`](../lib/core/widgets/drop.dart)) grows from a circle into the app
  icon's drop for the server being looked at. Its path is the icon's (`DROP` in `tool/icons/make_svgs.py`), so change
  them together. `FallingDrop` is the welcome screen's.
- **A ripple is a voice.** [`Ripple`](../lib/core/widgets/ripple.dart) spreads from whoever is speaking.

Both are still when the system asks for less motion (`Motion` in `tokens.dart`).

### Accent and contrast

[`AppTheme.build()`](../lib/core/theme/app_theme.dart) fills Material's roles from the theme's colors, so menus and
dialogs match the panes. The accent is the theme's `seedColor` as it is. `readableOn`
([`contrast.dart`](../lib/core/theme/contrast.dart)) moves it lighter or darker only when it could not be read at 4.5:1
on every surface. Text in the lamp's color uses `colorScheme.tertiary`, adjusted the same way. Hairlines are thinned
ink, so they show on any surface. `test/core/theme/theme_test.dart` checks all of it, with odd accents too.

`AppTheme.build()` is the only place Material component theming (app bar, cards, inputs, dividers, buttons and so on) is
defined. Every theme, built-in or user-created, therefore gets the same component styling and differs only in its
colors.

### Type, spacing and motion

Spacing, corner radii and durations are in [`tokens.dart`](../lib/core/theme/tokens.dart) (`Gap`, `Corner`, `Motion`).

The typeface is **Commissioner** (`assets/fonts/`, SIL Open Font License, registered with `registerFontLicense`).
`TextStyle.place` is its flared cut, for the names of places: a server, a channel, a page. Headings (`SectionHeading`)
are in sentence case.

Somebody without a picture has a steady tone of their own (`personTone`), the same on every device.

### Seeing the screens

To look at the main screens with made-up content, without a server:

```bash
RAINDROP_SCREENSHOTS=/some/folder flutter test test/design/screenshots_test.dart
```

## `AppSurfaces`: what things are painted on

[`AppSurfaces`](../lib/core/theme/app_colors.dart) is a `ThemeExtension` (read it with `context.surfaces`):

| Role | Purpose |
|---|---|
| `rail`, `sidebar` | The ground. The same color in both shipped themes; a custom theme may differ. |
| `chat` | The sheet, and the selected channel |
| `raised` | Cards, menus, dialogs, the composer |
| `onlineIndicator` | Present, or speaking |
| `attention` | The lamp: only what wants the person (unread, mentions) |

`attention` is optional in the JSON. Themes saved before it existed get `AppSurfaces.defaultAttention`.

## Themes

### `AppThemeDefinition`

[`AppThemeDefinition`](../lib/core/theme/theme_definition.dart) is a name, a `Brightness`, an accent `seedColor` and
the six `AppSurfaces` colors, serialized to and from plain JSON:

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

### The built-in themes

The app ships two themes, [`assets/themes/light.json`](../assets/themes/light.json) and
[`assets/themes/dark.json`](../assets/themes/dark.json). `loadBuiltInThemes()` loads them once at startup and
`builtInThemesProvider` hands them in
([Architecture overview](architecture-overview.md#load-before-runapp-pattern)).

To change how a shipped theme looks, edit its JSON file; no Dart is involved. `pubspec.yaml` already bundles the whole
`assets/themes/` folder. A third bundled theme needs a JSON file there and its path added to `loadBuiltInThemes()`,
which names the two files.

### Custom themes

[`ThemeEditorScreen`](settings.md#themeeditorscreen) is a color-by-hex-field form. It saves through
[`ThemeCatalogController`](../lib/core/theme/theme_controller.dart), which keeps custom themes as a JSON array in
`AppPrefs.customThemesJson`. That is plain `SharedPreferences` and not a file on disk, like the app's other small local
state ([Storage](storage.md)). The person's own themes and the chosen one follow their other devices through the vault
([Device sync](device-sync.md#settings-that-follow)).

- **Editing never changes a built-in theme.** Only custom themes can be edited. *New theme* starts from the active
  theme and always assigns a fresh id.
- **A shipped theme's id is refused** by `ThemeCatalogController.addOrUpdate` and `remove`, so a copy from the vault
  cannot replace or delete one.
- **Deleting the active custom theme falls back to `kSystemThemeId`** (`ThemeSettingsSection._deleteTheme`), so the app
  never ends up pointed at a theme id that no longer exists.

### Choosing the active theme

- `themeCatalogProvider` is the list of built-in and custom themes the theme selector shows.
- `activeThemeIdProvider` is the selected theme's id. `kSystemThemeId` (`"system"`) is a special entry that matches the
  OS.
- `resolveActiveTheme({activeId, catalog, platformBrightness})` turns the id into an `AppThemeDefinition`.
  `kSystemThemeId` resolves to the built-in `light` or `dark` theme by the platform's live brightness. Anything else is
  looked up in the catalog, falling back to `light` if it has been deleted.

## Related

- [Settings](settings.md#theme): where themes are chosen, made, edited and deleted.
- [Storage](storage.md): `AppPrefs`, where custom themes and the active theme id are kept.
