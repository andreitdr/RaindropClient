import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/core/platform/platform_info.dart';

void main() {
  group('macOSVersionOf', () {
    // What `Platform.operatingSystemVersion` gives on a Mac.
    test('reads the major and minor version', () {
      expect(macOSVersionOf('Version 27.3 (Build 27D60)'), (27, 3));
      expect(macOSVersionOf('Version 26.4.1 (Build 25E253)'), (26, 4));
    });

    test('reads a version with no minor part as .0', () {
      expect(macOSVersionOf('Version 28 (Build 28A100)'), (28, 0));
    });

    test('names nothing in a string that is not a macOS version', () {
      expect(macOSVersionOf('"Windows 10 Pro" 10.0 (Build 22631)'), isNull);
      expect(macOSVersionOf(''), isNull);
    });
  });

  group('macOSVersionHasLiveActivities', () {
    test('is true from macOS 27.3 on', () {
      expect(
        macOSVersionHasLiveActivities('Version 27.3 (Build 27D60)'),
        isTrue,
      );
      expect(
        macOSVersionHasLiveActivities('Version 27.10 (Build 27Z1)'),
        isTrue,
      );
      expect(
        macOSVersionHasLiveActivities('Version 28.0 (Build 28A1)'),
        isTrue,
      );
    });

    test('is false before it', () {
      expect(
        macOSVersionHasLiveActivities('Version 27.2.1 (Build 27C5)'),
        isFalse,
      );
      expect(
        macOSVersionHasLiveActivities('Version 26.4 (Build 25E5)'),
        isFalse,
      );
    });

    // An unreadable version never offers what the Mac may not have: the call
    // still shows, at the notch or in the menu bar.
    test('is false for a version it cannot read', () {
      expect(macOSVersionHasLiveActivities('Darwin 27.3.0'), isFalse);
    });
  });
}
