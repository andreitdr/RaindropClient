// Mentions: finding them in what was written, offering them while it is being
// written, and not believing everything a message says about them.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/core/crypto/message_payload.dart';
import 'package:raindrop_client/core/network/grpc/protocol.dart' as pb;
import 'package:raindrop_client/features/chat/models/mentions.dart';
import 'package:raindrop_client/features/chat/models/message.dart';
import 'package:raindrop_client/features/chat/models/message_updates.dart';
import 'package:raindrop_client/features/members/models/member.dart';

Member member(
  String name, {
  PresenceStatus presence = PresenceStatus.offline,
}) => Member(id: 'id-$name', username: name, presence: presence);

final members = [
  member('alice'),
  member('al'),
  member('Bob', presence: PresenceStatus.online),
  member('bob.smith'),
];

/// What [body] mentions, as `text→user`.
List<String> found(String body) => [
  for (final m in findMentions(body, members))
    '${body.substring(m.start, m.start + m.length)}→${m.userId}',
];

void main() {
  group('finding mentions', () {
    test('wherever they are, whatever the case', () {
      expect(found('@alice hi @BOB'), ['@alice→id-alice', '@BOB→id-Bob']);
      expect(found('(@al)'), ['@al→id-al']);
      expect(found('line\n@al'), ['@al→id-al']);
    });

    test('the whole name, not the start of one', () {
      expect(found('@al @alice @alicex'), ['@al→id-al', '@alice→id-alice']);
      expect(found('@bob.smith'), ['@bob.smith→id-bob.smith']);
    });

    test('with the punctuation after it left out', () {
      expect(found('ask @alice.'), ['@alice→id-alice']);
      expect(found('@bob.smith, @bob...'), [
        '@bob.smith→id-bob.smith',
        '@bob→id-Bob',
      ]);
      expect(found('@al-'), ['@al→id-al']);
    });

    test('not in an address, and not of nobody', () {
      expect(found('mail me@alice'), isEmpty);
      expect(found('@nobody @ @@'), isEmpty);
      expect(found('@@alice'), ['@alice→id-alice']);
    });

    test('counted in UTF-16, as Dart indexes strings', () {
      const body = '👋🏽 @alice';
      final m = findMentions(body, members).single;
      expect(body.substring(m.start, m.start + m.length), '@alice');
    });
  });

  group('the mention being written', () {
    MentionQuery? at(String text, [int? caret]) => MentionQuery.of(
      TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: caret ?? text.length),
      ),
    );

    test('is the one the caret is at the end of', () {
      expect(at('@')?.prefix, '');
      expect(at('hi @al')?.prefix, 'al');
      expect(at('hi @al')?.start, 3);
      expect(at('@al and', 3)?.prefix, 'al');
      expect(at('@al and'), isNull);
      expect(at('me@al'), isNull);
      expect(at('hi'), isNull);
      expect(at(''), isNull);
    });

    test('is none while text is selected', () {
      expect(
        MentionQuery.of(
          const TextEditingValue(
            text: '@al',
            selection: TextSelection(baseOffset: 0, extentOffset: 3),
          ),
        ),
        isNull,
      );
      expect(MentionQuery.of(const TextEditingValue(text: '@al')), isNull);
    });

    test('offers whoever starts that way, those around first', () {
      List<String> offered(String prefix) => [
        for (final m in suggestMentions(prefix, members, currentUserId: null))
          m.username,
      ];
      expect(offered('al'), ['al', 'alice']);
      expect(offered('B'), ['Bob', 'bob.smith']);
      expect(offered('zed'), isEmpty);
      expect(offered('').first, 'Bob');
      expect(
        suggestMentions(
          '',
          members,
          currentUserId: 'id-Bob',
        ).map((m) => m.username),
        isNot(contains('Bob')),
      );
    });

    test('is completed in place, with a space to go on from', () {
      final value = at('hi @al there', 6)!.complete('alice');
      expect(value.text, 'hi @alice there');
      expect(value.selection.baseOffset, 'hi @alice '.length);

      final end = at('hi @al')!.complete('alice');
      expect(end.text, 'hi @alice ');
      expect(end.selection.baseOffset, end.text.length);
    });
  });

  group('the payload', () {
    test('carries mentions, also signed, also in an edit', () {
      const mentions = [MessageMention(userId: 'u', start: 0, length: 6)];
      for (final payload in [
        MessagePayload.text('@alice', clientMessageId: 'c', mentions: mentions),
        MessagePayload.edit(
          'm1',
          '@alice',
          clientMessageId: 'c',
          mentions: mentions,
        ),
        MessagePayload.files(
          '@alice',
          const [],
          clientMessageId: 'c',
          mentions: mentions,
        ).withAttestation(Uint8List(64)),
      ]) {
        final decoded = MessagePayload.tryDecode(payload.encode())!;
        expect(decoded.mentions.single.userId, 'u');
        expect(decoded.mentions.single.length, 6);
      }
    });

    test('is not believed about what is not there', () {
      List<MessageMention> read(String body, List<(int, int)> ranges) =>
          MessagePayload.tryDecode(
            Uint8List.fromList([
              MessagePayload.version,
              ...pb.MessagePayload(
                type: 'text',
                body: body,
                mentions: [
                  for (final (start, length) in ranges)
                    pb.Mention(userId: 'u', start: start, length: length),
                ],
              ).writeToBuffer(),
            ]),
          )!.mentions;

      expect(read('@alice', [(0, 6)]), hasLength(1));
      expect(read('@alice', [(0, 7)]), isEmpty, reason: 'past the end');
      expect(read('@alice', [(9, 2)]), isEmpty);
      expect(read('@alice', [(0, 4294967295)]), isEmpty);
      expect(read('@alice', [(0, 1)]), isEmpty, reason: 'only an at sign');
      expect(read('hello!', [(0, 6)]), isEmpty, reason: 'not a mention');
      expect(
        read('@alice @bob', [(0, 8), (7, 4)]),
        hasLength(1),
        reason: 'overlapping',
      );
      expect(read('@alice @bob', [(7, 4), (0, 6)]).map((m) => m.start), [0, 7]);
      expect(
        read('@a ' * 200, [for (var i = 0; i < 200; i++) (i * 3, 2)]).length,
        lessThanOrEqualTo(MessageMention.maximum),
      );
    });
  });

  group('a message', () {
    const of = MessageMention(userId: 'bob', start: 0, length: 4);

    ChatMessage message({List<ChatUpdate> updates = const []}) => ChatMessage(
      id: 'm1',
      authorId: 'alice',
      content: '@bob',
      sentAt: DateTime.utc(2026),
      mentions: const [of],
      updates: updates,
    );

    test('mentions whom it says', () {
      expect(message().mentionsUser('bob'), isTrue);
      expect(message().mentionsUser('carol'), isFalse);
      expect(message().mentionsUser(null), isFalse);
    });

    test('mentions whom it says now, once edited', () {
      final edited = message(
        updates: [
          ChatUpdate(
            id: 'u1',
            messageId: 'm1',
            authorId: 'alice',
            sentAt: DateTime.utc(2026),
            kind: ChatUpdateKind.edit,
            body: '@carol',
            mentions: const [
              MessageMention(userId: 'carol', start: 0, length: 6),
            ],
          ),
        ],
      );
      expect(edited.mentionsUser('bob'), isFalse);
      expect(edited.mentionsUser('carol'), isTrue);
    });
  });
}
