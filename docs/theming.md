# Theming

## Ground and sheet

The rail, the channel list and the member list lie on one **ground**; the conversation (or the call) is a
rounded **sheet** on it ([`PaneSheet`](../lib/core/widgets/pane_sheet.dart), inset 8 px, so the layout can
put it anywhere in the row). On a phone the sheet is the whole screen. Colors are flat and solid: there is
no blur or translucency. Panes wrap their content in [`Panel`](../lib/core/widgets/panel.dart), whose
transparent `Material` gives a `ListTile`/`InkWell` a surface to paint on.

Two shapes mean something, and are used for nothing else:

- **A drop is a server.** `DropBorder` ([`drop.dart`](../lib/core/widgets/drop.dart)) grows from a circle
  into the app icon's drop for the server being looked at. Its path is the icon's (`DROP` in
  `tool/icons/make_svgs.py`): change them together. `FallingDrop` is the welcome screen's.
- **A ripple is a voice.** [`Ripple`](../lib/core/widgets/ripple.dart) spreads from whoever is speaking.

Both are still when the system asks for less motion (`Motion` in `tokens.dart`).

## `AppSurfaces` — what things are painted on

[`AppSurfaces`](../lib/core/theme/app_colors.dart) is a `ThemeExtension` (read it with `context.surfaces`):

| Role | Purpose |
|---|---|
| `rail`, `sidebar` | The ground (the same color in both shipped themes; a custom theme may differ) |
| `chat` | The sheet, and the selected channel |
| `raised` | Cards, menus, dialogs, the composer |
| `onlineIndicator` | Present, or speaking |
| `attention` | The lamp: only what wants the person (unread, mentions). Optional in the JSON; themes saved before it get `AppSurfaces.defaultAttention` |

## Accent, contrast and type

`AppTheme.build` fills Material's roles from these colors, so menus and dialogs match the panes. The accent
is the theme's `seedColor` **as it is**, moved lighter or darker by `readableOn`
([`contrast.dart`](../lib/core/theme/contrast.dart)) only when it could not be read at 4.5:1 on every
surface; text in the lamp's color uses `colorScheme.tertiary`, adjusted the same way. Hairlines are thinned
ink, so they show on any surface. `test/core/theme/theme_test.dart` checks all of it, with odd accents too.

Spacing, corner radii and durations are in [`tokens.dart`](../lib/core/theme/tokens.dart) (`Gap`, `Corner`,
`Motion`). The typeface is **Commissioner** (`assets/fonts/`, SIL Open Font License, registered with
`registerFontLicense`); `TextStyle.place` is its flared cut, for the names of places: a server, a channel, a
page. Headings (`SectionHeading`) are in sentence case. Somebody without a picture has a steady tone of
their own (`personTone`).

To look at the main screens with made-up content, without a server:

```bash
RAINDROP_SCREENSHOTS=/some/folder flutter test test/design/screenshots_test.dart
```

## `AppThemeDefinition` — a theme is just JSON

[`AppThemeDefinition`](../lib/core/theme/theme_definition.dart) is a name, a `Brightness`, an accent
`seedColor`, and the six `AppSurfaces` colors — serialized to and from plain JSON:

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

The app ships exactly two themes, [`assets/themes/light.json`](../assets/themes/light.json) and
[`assets/themes/dark.json`](../assets/themes/dark.json), loaded once at startup
(`loadBuiltInThemes()`) and handed in via `builtInThemesProvider` — the same "load before `runApp`,
then override a provider" pattern described in
[Architecture overview](architecture-overview.md#load-before-runapp-pattern).

**Retheming either shipped theme, or adding a third bundled one, is a matter of editing/adding a JSON
file and listing it in `pubspec.yaml`'s `assets:` — not touching Dart at all.**

`AppTheme.build()` ([`lib/core/theme/app_theme.dart`](../lib/core/theme/app_theme.dart)) is the *only*
place Material component theming (app bar, cards, inputs, dividers, navigation rail) is defined, so
every theme — built-in or user-created — gets identical component styling and differs only in the
colors it supplies.

## Custom themes

Users can create their own themes: [`ThemeEditorScreen`](../lib/features/settings/screens/theme_editor_screen.dart)
is a color-by-hex-field form that saves through
[`ThemeCatalogController`](../lib/core/theme/theme_controller.dart), which persists custom themes as a
JSON array in `AppPrefs.customThemesJson` (plain `SharedPreferences` — see [Storage](storage.md)),
`SharedPreferences`, not a file on disk, since that's the storage layer every other piece of small
local app state already goes through.

- The person's own themes and the chosen one follow their other devices through the vault
  ([Device sync](device-sync.md#settings-that-follow)).
- `themeCatalogProvider` — the built-in-plus-custom list the Settings screen's theme selector renders.
- `ThemeCatalogController.addOrUpdate` and `remove` refuse a shipped theme's id, so a copy from the vault cannot replace or delete one.
- `activeThemeIdProvider` — which theme id is currently selected. `kSystemThemeId` (`"system"`) is the
  special "match OS" pseudo-entry.
- `resolveActiveTheme({activeId, catalog, platformBrightness})` — turns the selected id into an actual
  `AppThemeDefinition`: `kSystemThemeId` resolves to the built-in `light`/`dark` theme based on the
  platform's live brightness; anything else is looked up in the catalog, falling back to `light` if
  it's been deleted out from under an active selection.

Two invariants `ThemeCatalogController` protects:

- **Editing a built-in theme forks it into a new custom one** rather than mutating the shipped JSON in
  place — the editor always assigns a fresh id when starting from a built-in theme.
- **Deleting a custom theme that's currently active falls back to `kSystemThemeId`** (handled in
  `DeviceSettingsScreen._deleteTheme`), so the app never ends up pointed at a theme id that no longer exists.

## Related

- [Settings](settings.md) — where theme selection and the "New theme" / edit / delete affordances live.
- [Storage](storage.md) — `AppPrefs` is the persistence layer custom themes and the active theme id use.
