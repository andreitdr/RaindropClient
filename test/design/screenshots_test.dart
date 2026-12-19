// Draws the main screens with made-up content, to look at. Only when asked:
//
//   RAINDROP_SCREENSHOTS=/some/folder flutter test test/design/screenshots_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/core/models/server_profile.dart';
import 'package:raindrop_client/core/network/api_exception.dart';
import 'package:raindrop_client/core/theme/theme_definition.dart';
import 'package:raindrop_client/features/servers/widgets/server_unreachable_pane.dart';
import 'package:raindrop_client/features/identity/screens/welcome_screen.dart';
import 'package:raindrop_client/features/onboarding/screens/connect_server_screen.dart';
import 'package:raindrop_client/features/settings/screens/theme_editor_screen.dart';
import 'package:raindrop_client/features/settings/widgets/settings_shell.dart';

import 'sample_app.dart';

const _wide = Size(1440, 900);
const _phone = Size(390, 844);

void main() {
  final folder = Platform.environment['RAINDROP_SCREENSHOTS'];
  final skip = folder == null;

  Future<void> shoot(
    WidgetTester tester,
    String name,
    Size size, {
    Widget? Function(AppThemeDefinition theme)? home,
    String channelId = 'general',
    bool inCall = false,
    Future<void> Function()? act,
  }) async {
    debugDefaultTargetPlatformOverride = size.width < 700
        ? TargetPlatform.iOS
        : TargetPlatform.macOS;
    // Tests draw shadows as solid black unless told otherwise.
    debugDisableShadows = false;
    tester.view.physicalSize = size * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final themes = (await tester.runAsync(loadBuiltInThemes))!;
    await tester.runAsync(loadFonts);
    for (final theme in themes) {
      final key = GlobalKey();
      final app = await tester.runAsync(
        () => sampleApp(
          theme: theme,
          themes: themes,
          home: home?.call(theme),
          channelId: channelId,
          inCall: inCall,
        ),
      );
      await tester.pumpWidget(RepaintBoundary(key: key, child: app));
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 150));
      }
      if (act != null) {
        await act();
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
      }
      await tester.runAsync(() async {
        final boundary =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 2);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        await Directory(folder!).create(recursive: true);
        await File('$folder/$name-${theme.id}.png')
            .writeAsBytes(png!.buffer.asUint8List());
      });
      await tester.pumpWidget(const SizedBox());
    }
    debugDefaultTargetPlatformOverride = null;
    debugDisableShadows = true;
  }

  testWidgets('chat', (t) => shoot(t, 'chat-wide', _wide), skip: skip);
  testWidgets('chat phone', (t) => shoot(t, 'chat-phone', _phone), skip: skip);
  Future<void> Function() hover(WidgetTester t, Finder Function() what) {
    TestGesture? mouse;
    return () async {
      if (mouse == null) {
        mouse = await t.createGesture(kind: ui.PointerDeviceKind.mouse);
        await mouse!.addPointer(location: Offset.zero);
        addTearDown(mouse!.removePointer);
      }
      await mouse!.moveTo(Offset.zero);
      await mouse!.moveTo(t.getCenter(what()));
    };
  }

  testWidgets(
    'hover',
    (t) => shoot(
      t,
      'hover-wide',
      _wide,
      act: hover(
        t,
        () => find.text('Voice works too, I tried it with Ștefan.'),
      ),
    ),
    skip: skip,
  );
  testWidgets(
    'menu',
    (t) => shoot(
      t,
      'menu-wide',
      _wide,
      act: () => t.tap(find.text('photos'), buttons: 2),
    ),
    skip: skip,
  );
  testWidgets(
    'member',
    (t) => shoot(t, 'member-wide', _wide, act: () => t.tap(find.text('zoe'))),
    skip: skip,
  );
  testWidgets(
    'sheet',
    (t) => shoot(
      t,
      'sheet-phone',
      _phone,
      act: () => t.longPress(find.text('From seven, yes')),
    ),
    skip: skip,
  );
  testWidgets(
    'dialog',
    (t) => shoot(
      t,
      'dialog-wide',
      _wide,
      act: () => t.tap(find.text('New category')),
    ),
    skip: skip,
  );
  testWidgets(
    'unreachable',
    (t) => shoot(
      t,
      'unreachable',
      _phone,
      home: (_) => const Scaffold(
        body: ServerUnreachablePane(
          profile: ServerProfile(
            id: 's1',
            host: 'rain.example',
            port: 5001,
            displayName: 'Casa noastră',
          ),
          error: ApiException(0, 'network_error', 'x'),
        ),
      ),
    ),
    skip: skip,
  );
  testWidgets(
    'server settings',
    (t) => shoot(
      t,
      'server-settings-wide',
      _wide,
      home: (_) => SettingsShell(initial: SettingsDestination.server('s1')),
    ),
    skip: skip,
  );
  testWidgets(
    'chat settings',
    (t) => shoot(
      t,
      'chat-settings-wide',
      _wide,
      home: (_) => const SettingsShell(initial: SettingsDestination.chat),
    ),
    skip: skip,
  );
  testWidgets(
    'empty',
    (t) => shoot(t, 'empty-phone', _phone, channelId: 'photos'),
    skip: skip,
  );
  testWidgets(
    'drawer',
    (t) => shoot(
      t,
      'drawer-phone',
      _phone,
      inCall: true,
      act: () => t.tap(find.byIcon(Icons.menu)),
    ),
    skip: skip,
  );
  testWidgets(
    'call',
    (t) => shoot(t, 'call-wide', _wide, channelId: 'lounge', inCall: true),
    skip: skip,
  );
  testWidgets(
    'call phone',
    (t) => shoot(t, 'call-phone', _phone, channelId: 'lounge', inCall: true),
    skip: skip,
  );
  testWidgets(
    'settings',
    (t) => shoot(
      t,
      'settings-wide',
      _wide,
      home: (_) => const SettingsShell(initial: SettingsDestination.appearance),
    ),
    skip: skip,
  );
  testWidgets(
    'theme editor',
    (t) => shoot(
      t,
      'theme-editor',
      const Size(800, 900),
      home: (theme) => ThemeEditorScreen(starting: theme),
    ),
    skip: skip,
  );
  testWidgets(
    'welcome',
    (t) => shoot(t, 'welcome', _phone, home: (_) => const WelcomeScreen()),
    skip: skip,
  );
  testWidgets(
    'connect',
    (t) =>
        shoot(t, 'connect', _phone, home: (_) => const ConnectServerScreen()),
    skip: skip,
  );
}
