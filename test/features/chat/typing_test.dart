// Who is writing, and telling the others that the person is.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/core/network/api_exception.dart';
import 'package:raindrop_client/core/network/event_stream.dart';
import 'package:raindrop_client/core/network/grpc/protocol.dart' as pb;
import 'package:raindrop_client/features/chat/controllers/typing.dart';
import 'package:raindrop_client/features/servers/controllers/server_events.dart';

const _scope = (serverId: 's1', channelId: 'c1');

ServerEvent typing(String userId, {String channel = 'c1'}) => ServerEvent(
  pb.ServerEvent(
    typing: pb.TypingEvent(channelId: channel, userId: userId),
  ),
);

ServerEvent message(String authorId) => ServerEvent(
  pb.ServerEvent(
    messageCreated: pb.ChannelMessage(channelId: 'c1', authorId: authorId),
  ),
);

void main() {
  group('who is writing', () {
    late ProviderContainer container;
    late TypingController controller;

    void start() {
      container = ProviderContainer(
        overrides: [serverEventsProvider.overrideWith((ref, id) => null)],
      );
      container.listen(typingProvider(_scope), (_, _) {});
      controller = container.read(typingProvider(_scope).notifier);
    }

    List<String> now() => container.read(typingProvider(_scope));

    testWidgets('is whoever was heard of lately, in this channel', (
      tester,
    ) async {
      start();
      controller
        ..onEvent(typing('alice'))
        ..onEvent(typing('bob'))
        ..onEvent(typing('alice'))
        ..onEvent(typing('carol', channel: 'c2'));
      expect(now(), ['alice', 'bob']);

      await tester.pump(const Duration(seconds: 4));
      controller.onEvent(typing('bob'));
      await tester.pump(const Duration(seconds: 3));
      expect(now(), ['bob'], reason: 'alice has not been heard of since');

      await tester.pump(const Duration(seconds: 4));
      expect(now(), isEmpty);
      container.dispose();
    });

    testWidgets('is nobody whose message has arrived', (tester) async {
      start();
      controller
        ..onEvent(typing('alice'))
        ..onEvent(typing('bob'))
        ..onEvent(message('alice'));
      expect(now(), ['bob']);
      container.dispose();
    });

    testWidgets('leaves nothing running once the channel is left', (
      tester,
    ) async {
      start();
      controller.onEvent(typing('alice'));
      // A timer still pending would fail the test.
      container.dispose();
    });
  });

  group('telling the others', () {
    late DateTime now;
    late List<String> told;
    late TypingNotifier notifier;

    setUp(() {
      now = DateTime(2026);
      told = [];
      notifier = TypingNotifier((c) async => told.add(c), now: () => now);
    });

    test('once, however fast the person writes', () {
      notifier
        ..typed('c1')
        ..typed('c1');
      now = now.add(const Duration(seconds: 3));
      notifier.typed('c1');
      expect(told, ['c1']);
      now = now.add(const Duration(seconds: 2));
      notifier.typed('c1');
      expect(told, ['c1', 'c1']);
    });

    test('at once in another channel, or after sending', () {
      notifier
        ..typed('c1')
        ..typed('c2');
      expect(told, ['c1', 'c2']);
      notifier
        ..sent()
        ..typed('c2');
      expect(told, ['c1', 'c2', 'c2']);
    });

    test('and nothing comes of it not working', () async {
      TypingNotifier(
        (_) async => throw const ApiException(0, 'network_error', 'offline'),
      ).typed('c1');
      await pumpEventQueue();
    });
  });

  test('says who in so many words', () {
    expect(typingText([]), isNull);
    expect(typingText(['Al']), 'Al is typing…');
    expect(typingText(['Al', 'Bo']), 'Al and Bo are typing…');
    expect(typingText(['Al', 'Bo', 'Cy']), 'Al, Bo and Cy are typing…');
    expect(typingText(['Al', 'Bo', 'Cy', 'Di']), 'Several people are typing…');
  });
}
