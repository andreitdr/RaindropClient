// The main screens fit: at every width the shell changes shape, and with text
// twice the size.
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/core/theme/theme_definition.dart';
import 'package:raindrop_client/core/widgets/drop.dart';
import 'package:raindrop_client/core/widgets/ripple.dart';
import 'package:raindrop_client/features/identity/screens/welcome_screen.dart';
import 'package:raindrop_client/features/settings/widgets/settings_shell.dart';

import 'sample_app.dart';

void main() {
  Future<void> show(
    WidgetTester tester,
    double width, {
    Widget? home,
    String channelId = 'general',
    bool inCall = false,
    double textScale = 1,
    bool reduceMotion = false,
  }) async {
    tester.view.physicalSize = Size(width, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final app = await tester.runAsync(() async {
      await loadFonts();
      final themes = await loadBuiltInThemes();
      return sampleApp(
        theme: themes.last,
        themes: themes,
        home: home,
        channelId: channelId,
        inCall: inCall,
        textScale: textScale,
        reduceMotion: reduceMotion,
      );
    });
    await tester.pumpWidget(app!);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  for (final width in const [360.0, 680.0, 1056.0, 1440.0]) {
    for (final scale in const [1.0, 2.0]) {
      testWidgets('fits $width wide with text at $scale', (tester) async {
        debugDefaultTargetPlatformOverride = width < 680
            ? TargetPlatform.iOS
            : TargetPlatform.macOS;
        await show(tester, width, textScale: scale);
        expect(tester.takeException(), isNull, reason: 'chat');
        await tester.pumpWidget(const SizedBox());
        await show(
          tester,
          width,
          textScale: scale,
          channelId: 'lounge',
          inCall: true,
        );
        expect(tester.takeException(), isNull, reason: 'call');
        await tester.pumpWidget(const SizedBox());
        await show(
          tester,
          width < 840 ? 840 : width,
          textScale: scale,
          home: const SettingsShell(initial: SettingsDestination.appearance),
        );
        expect(tester.takeException(), isNull, reason: 'settings');
        debugDefaultTargetPlatformOverride = null;
      });
    }
  }

  testWidgets('consecutive messages say their author once, days once', (
    tester,
  ) async {
    await show(tester, 1440);
    expect(find.text('Monday, December 14'), findsOneWidget);
    expect(find.text('Tuesday, December 15'), findsOneWidget);
    // Three messages in a row, one name and time.
    expect(find.text('18:02'), findsOneWidget);
    expect(find.text('18:03'), findsNothing);
    expect(find.text('18:04'), findsNothing);
  });

  testWidgets('nothing moves when the system asks for less motion', (
    tester,
  ) async {
    await show(
      tester,
      390,
      channelId: 'lounge',
      inCall: true,
      reduceMotion: true,
    );
    expect(
      tester.widgetList<Ripple>(find.byType(Ripple)).where((r) => r.active),
      isNotEmpty,
    );
    expect(tester.hasRunningAnimations, isFalse);

    await tester.pumpWidget(const SizedBox());
    await show(tester, 390, home: const WelcomeScreen(), reduceMotion: true);
    expect(find.byType(FallingDrop), findsOneWidget);
    expect(tester.hasRunningAnimations, isFalse);
  });

  test('a circle grows into a drop and back', () {
    const rect = Rect.fromLTWH(0, 0, 48, 48);
    final circle = const DropBorder(t: 0).getOuterPath(rect).getBounds();
    expect(circle.width, closeTo(48, 0.5));
    expect(circle.height, closeTo(48, 0.5));
    final drop = const DropBorder().getOuterPath(rect).getBounds();
    expect(drop.width, lessThan(drop.height));
    expect(
      ShapeBorder.lerp(const DropBorder(t: 0), const DropBorder(), 0.5),
      const DropBorder(t: 0.5),
    );
  });
}
