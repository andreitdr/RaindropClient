// The catalog keeps the shipped themes whatever is asked of it: a theme with a
// shipped id, from the vault or an import, never replaces or deletes one.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/core/storage/app_prefs.dart';
import 'package:raindrop_client/core/theme/app_colors.dart';
import 'package:raindrop_client/core/theme/theme_controller.dart';
import 'package:raindrop_client/core/theme/theme_definition.dart';
import 'package:shared_preferences/shared_preferences.dart';

AppThemeDefinition _theme(
  String id, {
  String name = 'Ocean',
  Brightness brightness = Brightness.dark,
  bool isBuiltIn = false,
}) => AppThemeDefinition(
  id: id,
  name: name,
  brightness: brightness,
  seedColor: const Color(0xFF2A6F97),
  surfaces: const AppSurfaces(
    rail: Color(0xFF15222C),
    sidebar: Color(0xFF1C2E3A),
    chat: Color(0xFF0F1A22),
    raised: Color(0xFF243B4A),
    onlineIndicator: Color(0xFF5BD68A),
    attention: Color(0xFFFFB347),
  ),
  isBuiltIn: isBuiltIn,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppPrefs prefs;
  late ProviderContainer container;
  final light = _theme(
    'light',
    name: 'Light',
    brightness: Brightness.light,
    isBuiltIn: true,
  );
  final dark = _theme('dark', name: 'Dark', isBuiltIn: true);

  ThemeCatalogController catalog() =>
      container.read(themeCatalogProvider.notifier);

  setUp(() async {
    SharedPreferences.setMockInitialValues(const {});
    prefs = AppPrefs(await SharedPreferences.getInstance());
    container = ProviderContainer(
      overrides: [
        appPrefsProvider.overrideWithValue(prefs),
        builtInThemesProvider.overrideWithValue([light, dark]),
      ],
    );
  });

  tearDown(() => container.dispose());

  test('a theme with a shipped id does not replace it', () {
    catalog().addOrUpdate(_theme('light', name: 'Hacked'));
    final state = container.read(themeCatalogProvider);
    expect(state.map((t) => t.id), ['light', 'dark']);
    expect(state.singleWhere((t) => t.id == 'light').name, 'Light');
    expect(state.singleWhere((t) => t.id == 'light').isBuiltIn, isTrue);
    expect(prefs.customThemesJson, isEmpty);
  });

  test('a shipped id cannot be removed', () {
    catalog().remove('dark');
    expect(container.read(themeCatalogProvider).map((t) => t.id), [
      'light',
      'dark',
    ]);
    expect(prefs.customThemesJson, isEmpty);
  });

  test('a custom theme is added, changed and removed', () {
    catalog().addOrUpdate(_theme('abc', name: 'Ocean'));
    catalog().addOrUpdate(_theme('abc', name: 'Sea'));
    final added = container.read(themeCatalogProvider).last;
    expect(added.id, 'abc');
    expect(added.name, 'Sea');
    expect(prefs.customThemesJson.map((j) => j['id']), ['abc']);

    catalog().remove('abc');
    expect(container.read(themeCatalogProvider).map((t) => t.id), [
      'light',
      'dark',
    ]);
    expect(prefs.customThemesJson, isEmpty);
  });
}
