import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/core/widgets/adaptive_sheet.dart';
import 'package:raindrop_client/core/widgets/readable_width.dart';

void main() {
  group('readablePaddingFor', () {
    test('keeps the gutter on a narrow window', () {
      expect(readablePaddingFor(400), const EdgeInsets.all(16));
    });

    test('centres a column no wider than the readable width', () {
      final padding = readablePaddingFor(1440);
      expect(padding.left, (1440 - kReadableWidth) / 2);
      expect(padding.right, padding.left);
      expect(1440 - padding.horizontal, kReadableWidth);
      expect(padding.top, 16);
    });
  });

  group('popoverPosition', () {
    const screen = Size(1200, 800);
    const child = Size(360, 300);

    test('opens to the left of a member in a list on the right', () {
      final at = popoverPosition(
        screen: screen,
        bounds: EdgeInsets.zero,
        anchor: const Rect.fromLTWH(960, 200, 240, 40),
        child: child,
      );
      expect(at, const Offset(960 - 8 - 360, 200));
    });

    test('opens to the right when that side has more room', () {
      final at = popoverPosition(
        screen: screen,
        bounds: EdgeInsets.zero,
        anchor: const Rect.fromLTWH(10, 100, 200, 40),
        child: child,
      );
      expect(at, const Offset(218, 100));
    });

    test('stays on screen near the bottom edge', () {
      final at = popoverPosition(
        screen: screen,
        bounds: EdgeInsets.zero,
        anchor: const Rect.fromLTWH(960, 760, 240, 40),
        child: child,
      );
      expect(at.dy, 800 - 8 - 300);
    });

    test('goes below an anchor as wide as the screen', () {
      final at = popoverPosition(
        screen: screen,
        bounds: EdgeInsets.zero,
        anchor: const Rect.fromLTWH(0, 100, 1200, 60),
        child: child,
      );
      expect(at, const Offset(600 - 180, 168));
    });

    test('goes above when there is no room below', () {
      final at = popoverPosition(
        screen: screen,
        bounds: EdgeInsets.zero,
        anchor: const Rect.fromLTWH(0, 600, 1200, 60),
        child: child,
      );
      expect(at.dy, 600 - 8 - 300);
    });
  });

  group('prefersBottomSheet', () {
    Future<bool> ask(WidgetTester tester, Size size) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      late bool answer;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              answer = prefersBottomSheet(context);
              return const SizedBox();
            },
          ),
        ),
      );
      return answer;
    }

    testWidgets('a phone gets a sheet, in either orientation', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      expect(await ask(tester, const Size(390, 844)), isTrue);
      expect(await ask(tester, const Size(844, 390)), isTrue);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('a tablet does not', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      expect(await ask(tester, const Size(1024, 768)), isFalse);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('a desktop does not, however narrow', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      expect(await ask(tester, const Size(400, 700)), isFalse);
      debugDefaultTargetPlatformOverride = null;
    });
  });
}
