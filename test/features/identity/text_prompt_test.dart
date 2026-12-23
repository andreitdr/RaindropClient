import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/features/identity/widgets/text_prompt.dart';

void main() {
  testWidgets('closes cleanly while the keyboard goes down under it', (
    tester,
  ) async {
    String? answer;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => answer = await askForText(
              context,
              title: 'Pair a device',
              label: 'Pairing code',
              action: 'Continue',
              initial: 'a',
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.reset);
    await tester.pump();

    await tester.enterText(find.byType(TextField), 'RDP2-X');
    await tester.tap(find.text('Continue'));
    // The dialog is on its way out; the keyboard, too.
    for (var inset = 250.0; inset >= 0; inset -= 50) {
      await tester.pump(const Duration(milliseconds: 20));
      tester.view.viewInsets = FakeViewPadding(bottom: inset);
    }
    await tester.pumpAndSettle();
    expect(answer, 'RDP2-X');
    expect(find.byType(TextField), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
