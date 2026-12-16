// A theme is any colors a person picks: whatever they are, words can be read.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/core/theme/app_colors.dart';
import 'package:raindrop_client/core/theme/app_theme.dart';
import 'package:raindrop_client/core/theme/contrast.dart';
import 'package:raindrop_client/core/theme/person_colors.dart';
import 'package:raindrop_client/core/theme/theme_definition.dart';

List<Color> _backgrounds(AppSurfaces s) => [
  s.rail,
  s.sidebar,
  s.chat,
  s.raised,
];

void _expectReadable(ThemeData theme, String reason) {
  final scheme = theme.colorScheme;
  final surfaces = theme.extension<AppSurfaces>()!;
  for (final background in _backgrounds(surfaces)) {
    for (final (name, color) in [
      ('ink', scheme.onSurface),
      ('muted', scheme.onSurfaceVariant),
      ('accent', scheme.primary),
      ('error', scheme.error),
      ('lamp', scheme.tertiary),
    ]) {
      expect(
        contrastRatio(color, background),
        greaterThanOrEqualTo(4.5),
        reason: '$reason: $name on $background',
      );
    }
  }
  for (final (name, over, under) in [
    ('accent button', scheme.onPrimary, scheme.primary),
    ('tonal button', scheme.onPrimaryContainer, scheme.primaryContainer),
    ('error button', scheme.onError, scheme.error),
    ('error banner', scheme.onErrorContainer, scheme.errorContainer),
    ('tooltip', scheme.onInverseSurface, scheme.inverseSurface),
  ]) {
    expect(
      contrastRatio(over, under),
      greaterThanOrEqualTo(4.5),
      reason: '$reason: $name',
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the shipped themes can be read', () async {
    for (final theme in await loadBuiltInThemes()) {
      _expectReadable(theme.toThemeData(), theme.name);
      // Nothing had to be adjusted: the accent is the one in the file.
      expect(theme.toThemeData().colorScheme.primary, theme.seedColor);
      // Dots, which are shapes rather than words.
      for (final background in _backgrounds(theme.surfaces)) {
        for (final dot in [
          theme.surfaces.attention,
          theme.surfaces.onlineIndicator,
        ]) {
          expect(contrastRatio(dot, background), greaterThanOrEqualTo(3));
        }
      }
    }
  });

  test('so can one with any accent', () {
    for (final accent in const [
      Color(0xFFFFFF00),
      Color(0xFF000000),
      Color(0xFFFFFFFF),
      Color(0xFF4C6FFF),
      Color(0xFF808080),
      Color(0xFFFF0000),
    ]) {
      for (final (brightness, surfaces) in [
        (Brightness.dark, AppSurfaces.dark),
        (Brightness.light, AppSurfaces.light),
      ]) {
        _expectReadable(
          AppTheme.build(
            brightness: brightness,
            seedColor: accent,
            surfaces: surfaces,
          ),
          '$accent on $brightness',
        );
      }
    }
  });

  test('a color that reads already is left alone', () {
    const blue = Color(0xFF3350DC);
    expect(readableOn(blue, const [Color(0xFFFFFFFF)]), blue);
  });

  test('a theme saved before the attention color gets the usual one', () {
    final json = {
      'id': 'old',
      'name': 'Old',
      'brightness': 'light',
      'seedColor': '#4C6FFF',
      'surfaces': {
        'rail': '#E7E9F5',
        'sidebar': '#F1F2FA',
        'chat': '#FAFAFF',
        'raised': '#FFFFFF',
        'onlineIndicator': '#2FB765',
      },
    };
    final theme = AppThemeDefinition.fromJson(json);
    expect(theme.surfaces.attention, AppSurfaces.light.attention);
    expect(
      AppThemeDefinition.fromJson(theme.toJson()).surfaces.attention,
      theme.surfaces.attention,
    );
    _expectReadable(theme.toThemeData(), 'old');
  });

  test('the Dart fallbacks are the shipped colors', () async {
    final [light, dark] = await loadBuiltInThemes();
    for (final (a, b) in [
      (light.surfaces, AppSurfaces.light),
      (dark.surfaces, AppSurfaces.dark),
    ]) {
      expect(
        [..._backgrounds(a), a.attention, a.onlineIndicator],
        [..._backgrounds(b), b.attention, b.onlineIndicator],
      );
    }
  });

  test('a person keeps their tone, and an initial can be read on it', () {
    const id = '6f1e2d3c-0000-4000-8000-000000000001';
    expect(personTone(id), personTone(id));
    for (final tone in personTones) {
      expect(
        contrastRatio(Colors.white, tone),
        greaterThanOrEqualTo(4.5),
        reason: '$tone',
      );
    }
    final used = {
      for (var i = 0; i < 64; i++)
        personTone('6f1e2d3c-0000-4000-8000-${'$i'.padLeft(12, '0')}'),
    };
    expect(used.length, personTones.length);
  });
}
