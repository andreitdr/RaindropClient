import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/features/identity/widgets/old_words_dialog.dart';

void main() {
  Future<List<Object?>> open(
    WidgetTester tester, {
    bool canSkip = false,
  }) async {
    final results = <Object?>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => results.add(
              await showOldWordsDialog(context, canSkip: canSkip),
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    return results;
  }

  testWidgets('making new words goes on without the old ones', (tester) async {
    final results = await open(tester, canSkip: true);
    await tester.tap(find.text('I don\'t have them'));
    await tester.pumpAndSettle();
    expect(results, [(words: null)]);
  });

  testWidgets('cancelling is not the same as having lost them', (tester) async {
    final results = await open(tester, canSkip: true);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(results, [null]);
  });

  testWidgets('retiring older words needs them', (tester) async {
    await open(tester);
    expect(find.text('Older recovery words'), findsOneWidget);
    expect(find.text('I don\'t have them'), findsNothing);
  });
}
