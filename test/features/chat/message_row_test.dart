// What a message offers, and what the composer does about the message it
// answers or changes.
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/core/crypto/message_payload.dart';
import 'package:raindrop_client/core/network/users_api.dart';
import 'package:raindrop_client/core/theme/app_colors.dart';
import 'package:raindrop_client/features/channels/models/channel.dart';
import 'package:raindrop_client/features/chat/controllers/chat_controller.dart';
import 'package:raindrop_client/features/chat/models/message.dart';
import 'package:raindrop_client/features/chat/models/message_updates.dart';
import 'package:raindrop_client/features/chat/widgets/chat_composer.dart';
import 'package:raindrop_client/features/chat/widgets/message_row.dart';
import 'package:raindrop_client/features/members/models/member.dart';
import 'package:raindrop_client/features/notifications/controllers/message_notifier.dart';
import 'package:raindrop_client/features/servers/controllers/session_controller.dart';
import 'package:raindrop_client/features/servers/controllers/user_lookup.dart';

const _scope = (serverId: 's1', channelId: 'c1');
final _toggled = <(String, String)>[];

/// Records what the rows ask for.
class _FakeChat extends ChatController {
  @override
  Future<ChatTimeline> build(ChatScope arg) async =>
      const ChatTimeline(messages: []);

  @override
  Future<void> toggleReaction(ChatMessage message, String emoji) async =>
      _toggled.add((message.id, emoji));
}

/// Nobody is signed in: nothing here needs it.
class _NoSession extends ServerSessionController {
  @override
  Future<ServerSession?> build(String serverId) async => null;
}

ChatUpdate _update(
  String id,
  ChatUpdateKind kind,
  String body, {
  String by = 'alice',
}) => ChatUpdate(
  id: id,
  messageId: 'm1',
  authorId: by,
  sentAt: DateTime.utc(2026),
  kind: kind,
  body: body,
);

ChatMessage _message({
  String id = 'm1',
  String content = 'hello there',
  List<ChatUpdate> updates = const [],
  String? replyTo,
  List<MessageMention> mentions = const [],
}) => ChatMessage(
  id: id,
  authorId: 'alice',
  content: content,
  sentAt: DateTime.utc(2026),
  updates: updates,
  replyTo: replyTo,
  mentions: mentions,
);

void main() {
  setUp(_toggled.clear);

  Widget app(Widget child) => ProviderScope(
    overrides: [
      chatProvider.overrideWith(_FakeChat.new),
      userLookupProvider.overrideWith(
        (ref, who) async => PublicUserProfile(
          userId: who.userId,
          username: 'Name of ${who.userId}',
          state: 'active',
        ),
      ),
      serverSessionProvider.overrideWith(_NoSession.new),
    ],
    child: MaterialApp(
      theme: ThemeData(extensions: const [AppSurfaces.light]),
      home: Scaffold(body: child),
    ),
  );

  MessageRow row(
    ChatMessage message, {
    bool canReact = true,
    VoidCallback? onReply,
    VoidCallback? onEdit,
    ChatMessage? repliedTo,
  }) => MessageRow(
    scope: _scope,
    message: message,
    currentUserId: 'bob',
    canDelete: false,
    canReact: canReact,
    onReply: onReply,
    onEdit: onEdit,
    repliedTo: repliedTo,
  );

  Future<void> hover(WidgetTester tester) async {
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.byType(MessageRow)));
    await tester.pumpAndSettle();
  }

  group('a message', () {
    testWidgets('shows its last edit, and what it said before on request', (
      tester,
    ) async {
      await tester.pumpWidget(
        app(
          row(
            _message(updates: [_update('u1', ChatUpdateKind.edit, 'goodbye')]),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('goodbye'), findsOneWidget);
      expect(find.text('hello there'), findsNothing);

      await tester.tap(find.text('(edited)'));
      await tester.pumpAndSettle();
      expect(find.text('Edit history'), findsOneWidget);
      expect(find.text('hello there'), findsOneWidget);
    });

    testWidgets('shows a mention as the name the member goes by', (
      tester,
    ) async {
      await tester.pumpWidget(
        app(
          row(
            _message(
              content: 'hi @mallory, ok?',
              mentions: const [
                MessageMention(userId: 'carol', start: 3, length: 8),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('hi @Name of carol, ok?', findRichText: true),
        findsOneWidget,
      );
    });

    testWidgets('stands out to whom it mentions, and only to them', (
      tester,
    ) async {
      Future<double> tint(String userId) async {
        await tester.pumpWidget(
          app(
            row(
              _message(
                content: '@x',
                mentions: [MessageMention(userId: userId, start: 0, length: 2)],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final box = tester.firstWidget<AnimatedContainer>(
          find.descendant(
            of: find.byType(MessageRow),
            matching: find.byType(AnimatedContainer),
          ),
        );
        return (box.decoration! as BoxDecoration).color!.a;
      }

      expect(await tint('bob'), greaterThan(0));
      expect(await tint('carol'), 0);
    });

    testWidgets('counts reactions, and tapping one toggles it', (tester) async {
      await tester.pumpWidget(
        app(
          row(
            _message(
              updates: [
                _update('u1', ChatUpdateKind.reaction, '👍', by: 'bob'),
                _update('u2', ChatUpdateKind.reaction, '👍', by: 'carol'),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('2'), findsOneWidget);
      await tester.tap(find.text('👍'));
      expect(_toggled, [('m1', '👍')]);
    });

    testWidgets('shows reactions to somebody who may not react, inert', (
      tester,
    ) async {
      await tester.pumpWidget(
        app(
          row(
            _message(updates: [_update('u1', ChatUpdateKind.reaction, '👍')]),
            canReact: false,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('👍'));
      expect(_toggled, isEmpty);
    });

    testWidgets('that is a reply shows what to, and goes there', (
      tester,
    ) async {
      await tester.pumpWidget(
        app(
          row(
            _message(id: 'm2', content: 'yes', replyTo: 'm1'),
            repliedTo: _message(content: 'shall we?'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final line = find.textContaining('shall we?', findRichText: true);
      expect(line, findsOneWidget);

      await tester.tap(line);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(MessageRow)),
      );
      expect(container.read(pendingJumpProvider)?.messageId, 'm1');
    });

    testWidgets('that replies to one far away still offers to go there', (
      tester,
    ) async {
      await tester.pumpWidget(app(row(_message(id: 'm2', replyTo: 'm1'))));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Show the message', findRichText: true),
        findsOneWidget,
      );
    });
  });

  testWidgets(
    'a message that could not be reported says so, and nothing else',
    (tester) async {
      await tester.pumpWidget(
        app(
          row(
            ChatMessage(
              id: 'm1',
              authorId: 'alice',
              content: null,
              sentAt: DateTime.utc(2026),
              security: MessageSecurity.unproven,
              senderDeviceId: 'a1',
              updates: [_update('u1', ChatUpdateKind.edit, 'goodbye')],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('not properly signed'), findsOneWidget);
      expect(find.text('goodbye'), findsNothing);
      expect(find.text('(edited)'), findsNothing);
    },
  );

  group('on a desktop', () {
    setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.macOS);

    testWidgets('the pointer brings up what can be done, and only that', (
      tester,
    ) async {
      var replied = false;
      await tester.pumpWidget(
        app(row(_message(), onReply: () => replied = true)),
      );
      await tester.pumpAndSettle();
      expect(find.byTooltip('Reply'), findsNothing);

      await hover(tester);
      expect(find.byTooltip('React'), findsOneWidget);
      expect(find.byTooltip('Edit message'), findsNothing);
      await tester.tap(find.byTooltip('Reply'));
      expect(replied, isTrue);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('an emoji from the grid reacts and closes it', (tester) async {
      await tester.pumpWidget(
        app(Align(alignment: Alignment.topCenter, child: row(_message()))),
      );
      await tester.pumpAndSettle();
      await hover(tester);
      await tester.tap(find.byTooltip('React'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('😀'));
      await tester.pumpAndSettle();
      expect(_toggled, [('m1', '😀')]);
      expect(find.text('😃'), findsNothing);
      debugDefaultTargetPlatformOverride = null;
    });
  });

  group('on touch', () {
    testWidgets('a long press offers quick reactions and the rest', (
      tester,
    ) async {
      var edited = false;
      await tester.pumpWidget(
        app(row(_message(), onReply: () {}, onEdit: () => edited = true)),
      );
      await tester.pumpAndSettle();

      await tester.longPress(find.text('hello there'));
      await tester.pumpAndSettle();
      expect(find.text('Reply'), findsOneWidget);
      await tester.tap(find.text('🎉'));
      await tester.pumpAndSettle();
      expect(_toggled, [('m1', '🎉')]);

      await tester.longPress(find.text('hello there'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Edit message'));
      await tester.pumpAndSettle();
      expect(edited, isTrue);
    });
  });

  group('the composer', () {
    late TextEditingController controller;
    late FocusNode focus;
    late List<String> did;

    setUp(() {
      controller = TextEditingController();
      focus = FocusNode();
      did = [];
    });

    const people = [
      Member(id: '1', username: 'alice', presence: PresenceStatus.online),
      Member(id: '2', username: 'alan', presence: PresenceStatus.offline),
    ];

    Future<void> show(WidgetTester tester, {Widget? about}) async {
      await tester.pumpWidget(
        app(
          ChatComposer(
            label: '#general',
            controller: controller,
            focusNode: focus,
            channel: const Channel(
              id: 'c1',
              name: 'general',
              type: ChannelType.text,
              canSendMessages: true,
            ),
            sending: false,
            onSend: () => did.add('send'),
            files: const [],
            onAttach: () {},
            onRemoveFile: (_) {},
            about: about,
            onCancelAbout: () => did.add('cancel'),
            onEditLast: () => did.add('edit last'),
            editing: about != null,
            onChanged: (text) => did.add('typed $text'),
            suggest: (prefix) => [
              for (final m in people)
                if (m.username.startsWith(prefix)) m,
            ],
          ),
        ),
      );
      focus.requestFocus();
      await tester.pumpAndSettle();
    }

    testWidgets('edits the last message on the up arrow, when empty', (
      tester,
    ) async {
      await show(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      expect(did, ['edit last']);

      controller.text = 'half a thought';
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      expect(did, ['edit last']);
    });

    testWidgets('lets go of what it is about on escape, or its button', (
      tester,
    ) async {
      await show(tester, about: const Text('Replying to Alice'));
      expect(find.text('Replying to Alice'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.tap(find.byTooltip('Cancel'));
      expect(did, ['cancel', 'cancel']);
    });

    testWidgets('saves rather than sends while editing, with no new files', (
      tester,
    ) async {
      await show(tester, about: const Text('Editing'));
      expect(find.byTooltip('Save'), findsOneWidget);
      expect(find.byTooltip('Add files'), findsNothing);
    });

    testWidgets('leaves escape and typing alone otherwise', (tester) async {
      await show(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      expect(did, isEmpty);
      await tester.enterText(find.byType(TextField), 'hi');
      expect(controller.text, 'hi');
      expect(did, ['typed hi']);
    });

    testWidgets(
      'says nothing was typed when text is put there for the person',
      (tester) async {
        await show(tester);
        controller.text = 'a draft';
        await tester.pump();
        expect(did, isEmpty);
      },
    );

    testWidgets('offers members after an at sign, and takes the one tapped', (
      tester,
    ) async {
      await show(tester);
      await tester.enterText(find.byType(TextField), 'hi @al');
      await tester.pump();
      expect(find.text('alice'), findsOneWidget);
      expect(find.text('alan'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'hi @ali');
      await tester.pump();
      expect(find.text('alan'), findsNothing);

      await tester.tap(find.text('alice'));
      await tester.pump();
      expect(controller.text, 'hi @alice ');
      expect(find.text('alice'), findsNothing);
    });

    testWidgets('takes the one the arrows chose on enter, without sending', (
      tester,
    ) async {
      await show(tester);
      await tester.enterText(find.byType(TextField), '@al');
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(controller.text, '@alan ');
      expect(did, isNot(contains('send')));
      expect(did, isNot(contains('edit last')));
    });

    testWidgets('stops offering on escape, until the next at sign', (
      tester,
    ) async {
      await show(tester, about: const Text('Replying'));
      await tester.enterText(find.byType(TextField), '@a');
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(find.text('alice'), findsNothing);
      expect(did, isNot(contains('cancel')), reason: 'only the offers go');

      await tester.enterText(find.byType(TextField), '@al');
      await tester.pump();
      expect(find.text('alice'), findsNothing);

      await tester.enterText(find.byType(TextField), '@al @a');
      await tester.pump();
      expect(find.text('alice'), findsOneWidget);
    });
  });
}
