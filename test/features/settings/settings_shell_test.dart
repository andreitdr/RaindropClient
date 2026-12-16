import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:raindrop_client/core/models/server_profile.dart';
import 'package:raindrop_client/core/storage/app_prefs.dart';
import 'package:raindrop_client/core/theme/app_colors.dart';
import 'package:raindrop_client/core/theme/app_theme.dart';
import 'package:raindrop_client/core/theme/theme_controller.dart';
import 'package:raindrop_client/core/theme/theme_definition.dart';
import 'package:raindrop_client/features/servers/controllers/servers_controller.dart';
import 'package:raindrop_client/features/settings/widgets/settings_shell.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Servers extends ServersController {
  @override
  List<ServerProfile> build() => const [
    ServerProfile(
      id: 's1',
      host: 'one.example',
      port: 5001,
      displayName: 'Home',
    ),
    ServerProfile(
      id: 's2',
      host: 'two.example',
      port: 5001,
      displayName: 'Work',
    ),
  ];
}

Future<void> _pump(WidgetTester tester, SettingsDestination initial) async {
  tester.view.physicalSize = const Size(1280, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues(const {});
  final prefs = AppPrefs(await SharedPreferences.getInstance());
  final themes = await tester.runAsync(loadBuiltInThemes);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        appPrefsProvider.overrideWithValue(prefs),
        builtInThemesProvider.overrideWithValue(themes!),
        serversControllerProvider.overrideWith(_Servers.new),
      ],
      child: MaterialApp.router(
        theme: AppTheme.build(
          brightness: Brightness.dark,
          seedColor: Colors.indigo,
          surfaces: AppSurfaces.dark,
        ),
        routerConfig: GoRouter(
          routes: [
            GoRoute(
              path: '/',
              builder: (_, _) => SettingsShell(initial: initial),
            ),
          ],
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('wide enough for the pane only from 840 px', (tester) async {
    late bool narrow, wide;
    Widget probe(double width, void Function(bool) out) => MediaQuery(
      data: MediaQueryData(size: Size(width, 800)),
      child: Builder(
        builder: (context) {
          out(useSettingsSideNav(context));
          return const SizedBox();
        },
      ),
    );
    await tester.pumpWidget(probe(839, (v) => narrow = v));
    await tester.pumpWidget(probe(840, (v) => wide = v));
    expect(narrow, isFalse);
    expect(wide, isTrue);
  });

  test('a server entry knows its server', () {
    expect(SettingsDestination.server('s1').serverId, 's1');
    expect(SettingsDestination.server('s1'), SettingsDestination.server('s1'));
    expect(SettingsDestination.chat.serverId, isNull);
  });

  testWidgets('lists this device, the person and every server', (tester) async {
    await _pump(tester, SettingsDestination.appearance);

    for (final label in [
      'THIS DEVICE',
      'Layout',
      'Chat',
      'Voice & video',
      'YOU',
      'Identity & devices',
      'SERVERS',
      'Home',
      'Work',
    ]) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    // The chosen entry is the page's heading too.
    expect(find.text('Appearance'), findsNWidgets(2));
    expect(find.text('Match system'), findsOneWidget);
  });

  testWidgets('choosing an entry shows it in place of the last', (
    tester,
  ) async {
    await _pump(tester, SettingsDestination.appearance);

    await tester.tap(find.text('Chat'));
    await tester.pumpAndSettle();

    expect(find.text('Chat'), findsNWidgets(2));
    expect(find.text('Match system'), findsNothing);
  });

  testWidgets('a server no longer on this device falls back', (tester) async {
    await _pump(tester, SettingsDestination.server('gone'));

    expect(find.text('Appearance'), findsNWidgets(2));
  });
}
