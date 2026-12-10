import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/features/channels/models/channel.dart';
import 'package:raindrop_client/features/chat/widgets/chat_view.dart';

void main() {
  const long = 'e2ee179684385540827212345';

  Future<void> pump(WidgetTester tester, {String? topic}) async {
    tester.view.physicalSize = const Size(402, 874);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ChatTopBar(
            channel: Channel(
              id: 'c',
              name: long,
              type: ChannelType.text,
              topic: topic,
            ),
            title: long,
            status: const Text('4 weeks'),
            leading: IconButton(icon: const Icon(Icons.menu), onPressed: () {}),
            actions: [
              for (final icon in const [
                Icons.search,
                Icons.push_pin,
                Icons.people,
              ])
                IconButton(icon: Icon(icon), onPressed: () {}),
            ],
          ),
        ),
      ),
    );
  }

  testWidgets('a long name on a phone gives way to the buttons', (
    tester,
  ) async {
    await pump(tester);
    expect(tester.takeException(), isNull);
    expect(find.byIcon(Icons.people), findsOneWidget);
    expect(find.text('4 weeks'), findsOneWidget);
  });

  testWidgets('and to a topic beside it', (tester) async {
    await pump(tester, topic: 'what this channel is about');
    expect(tester.takeException(), isNull);
    expect(find.textContaining('what this channel'), findsOneWidget);
  });
}
