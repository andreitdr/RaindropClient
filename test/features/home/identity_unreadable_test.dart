import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/core/storage/app_prefs.dart';
import 'package:raindrop_client/core/storage/identity_store.dart';
import 'package:raindrop_client/core/theme/theme_controller.dart';
import 'package:raindrop_client/features/home/screens/home_shell.dart';
import 'package:raindrop_client/features/identity/controllers/identity_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Refused the first time, as when the person clicks Deny; then the keystore
/// answers, with nothing in it.
class _RefusedOnce extends IdentityController {
  static var asked = 0;

  @override
  Future<ClientIdentity?> build() async {
    if (asked++ == 0) throw StateError('refused');
    return null;
  }
}

void main() {
  testWidgets('an identity that cannot be read is not offered to be replaced', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final prefs = AppPrefs(await SharedPreferences.getInstance());
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appPrefsProvider.overrideWithValue(prefs),
          identityProvider.overrideWith(_RefusedOnce.new),
        ],
        child: const MaterialApp(home: HomeShell()),
      ),
    );
    await tester.pump();

    expect(find.text('Raindrop could not read your identity'), findsOneWidget);
    expect(find.text("I'm new to Raindrop"), findsNothing);

    await tester.tap(find.text('Try again'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Raindrop could not read your identity'), findsNothing);
    expect(find.text("I'm new to Raindrop"), findsOneWidget);
  });
}
