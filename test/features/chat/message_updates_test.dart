// Edits, reactions and replies: what counts, what is refused, and how updates
// that are read and updates that are pushed come together.
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/core/crypto/message_payload.dart';
import 'package:raindrop_client/core/network/text_messages_api.dart';
import 'package:raindrop_client/features/chat/models/message.dart';
import 'package:raindrop_client/features/chat/models/message_updates.dart';

DateTime at(int second) => DateTime.utc(2026, 1, 1, 0, 0, second);

ChatUpdate update(
  String id, {
  String by = 'alice',
  String message = 'm1',
  ChatUpdateKind kind = ChatUpdateKind.edit,
  String body = 'edited',
  int second = 1,
}) => ChatUpdate(
  id: id,
  messageId: message,
  authorId: by,
  sentAt: at(second),
  kind: kind,
  body: body,
);

ChatUpdate reaction(
  String id,
  String emoji, {
  String by = 'bob',
  int second = 1,
}) => update(
  id,
  by: by,
  kind: ChatUpdateKind.reaction,
  body: emoji,
  second: second,
);

ChatMessage message({
  String? content = 'hello',
  List<ChatUpdate>? updates,
  MessageSecurity security = MessageSecurity.encrypted,
  bool deleted = false,
  List<ChatAttachment> attachments = const [],
}) => ChatMessage(
  id: 'm1',
  authorId: 'alice',
  content: content,
  sentAt: at(0),
  security: security,
  deleted: deleted,
  attachments: attachments,
  updates: updates,
);

void main() {
  group('the payload', () {
    test('of an edit, a reaction and a reply names its target', () {
      final edit = MessagePayload.tryDecode(
        MessagePayload.edit('m1', 'new', clientMessageId: 'c').encode(),
      )!;
      expect(
        (edit.type, edit.body, edit.targetMessageId),
        (MessagePayload.editType, 'new', 'm1'),
      );

      final reaction = MessagePayload.tryDecode(
        MessagePayload.reaction('m1', '👍', clientMessageId: 'c').encode(),
      )!;
      expect(
        (reaction.type, reaction.body, reaction.targetMessageId),
        (MessagePayload.reactionType, '👍', 'm1'),
      );

      final reply = MessagePayload.tryDecode(
        MessagePayload.text(
          'yes',
          clientMessageId: 'c',
          replyTo: 'm1',
        ).encode(),
      )!;
      expect(
        (reply.type, reply.targetMessageId),
        (MessagePayload.textType, 'm1'),
      );
      expect(
        MessagePayload.tryDecode(
          MessagePayload.text('hi', clientMessageId: 'c').encode(),
        )!.targetMessageId,
        isNull,
      );
    });

    test('keeps its target when it is signed', () {
      final signed = MessagePayload.edit(
        'm1',
        'x',
        clientMessageId: 'c',
      ).withAttestation(Uint8List(64));
      expect(signed.targetMessageId, 'm1');
    });
  });

  group('opening an update', () {
    final wire = MessageUpdate(
      updateId: 'u1',
      messageId: 'M1',
      channelId: 'c1',
      authorId: 'alice',
      sentAtUtc: at(5),
      ciphertext: Uint8List(0),
      epoch: 1,
      senderDeviceId: 'a1',
    );

    test('reads what it does and who did it', () {
      final opened = ChatUpdate.tryOpen(
        wire,
        MessagePayload.edit('m1', 'new', clientMessageId: 'c'),
      )!;
      expect(
        (opened.kind, opened.body, opened.authorId, opened.sentAt),
        (ChatUpdateKind.edit, 'new', 'alice', at(5)),
      );
    });

    test('refuses one its sender meant for another message', () {
      expect(
        ChatUpdate.tryOpen(
          wire,
          MessagePayload.edit('m2', 'new', clientMessageId: 'c'),
        ),
        isNull,
      );
    });

    test('refuses a message passed off as an update', () {
      expect(
        ChatUpdate.tryOpen(
          wire,
          MessagePayload.text('hi', clientMessageId: 'c', replyTo: 'm1'),
        ),
        isNull,
      );
      expect(
        ChatUpdate.tryOpen(
          wire,
          MessagePayload.text('hi', clientMessageId: 'c'),
        ),
        isNull,
      );
    });

    test('takes one character as a reaction, however it is made up', () {
      bool ok(String emoji) =>
          ChatUpdate.tryOpen(
            wire,
            MessagePayload.reaction('m1', emoji, clientMessageId: 'c'),
          ) !=
          null;
      expect(ok('👍'), isTrue);
      expect(ok('👍🏽'), isTrue);
      expect(ok('👩‍👩‍👧‍👦'), isTrue);
      expect(ok('🇷🇴'), isTrue);
      expect(ok(''), isFalse);
      expect(ok(' '), isFalse);
      expect(ok('rude words'), isFalse);
      expect(ok('👍👍'), isFalse);
      expect(ok('a${'́' * 100}'), isFalse, reason: 'one very tall letter');
    });
  });

  group('edits', () {
    test('the last one is what the message says', () {
      final m = message(
        updates: [
          update('u1', body: 'one'),
          update('u2', body: 'two', second: 2),
        ],
      );
      expect(m.text, 'two');
      expect(m.content, 'hello');
      expect(m.edited, isTrue);
    });

    test("somebody else's is not one", () {
      final m = message(updates: [update('u1', by: 'mallory')]);
      expect(m.text, 'hello');
      expect(m.edited, isFalse);
    });

    test('show what a device that joined later could not read', () {
      final m = message(
        content: null,
        security: MessageSecurity.undecryptable,
        updates: [update('u1', body: 'now you see me')],
      );
      expect(m.text, 'now you see me');
      expect(m.reportable, isFalse);
    });

    test('can be reported where the message cannot be read', () {
      final edit = ChatUpdate(
        id: 'u1',
        messageId: 'm1',
        authorId: 'alice',
        sentAt: at(5),
        kind: ChatUpdateKind.edit,
        body: 'now you see me',
        attestation: Uint8List(64),
      );
      final m = ChatMessage(
        id: 'm1',
        authorId: 'alice',
        content: null,
        sentAt: at(0),
        security: MessageSecurity.undecryptable,
        senderDeviceId: 'a1',
        updates: [edit],
      );
      expect(m.reportable, isTrue);
    });

    test('never show through a deletion, a wrong author or no proof', () {
      final edits = [update('u1')];
      expect(
        message(content: null, deleted: true, updates: edits).text,
        isNull,
      );
      for (final security in [
        MessageSecurity.wrongAuthor,
        MessageSecurity.unproven,
      ]) {
        final m = message(content: null, security: security, updates: edits);
        expect(m.text, isNull);
        expect(m.reportable, isFalse);
      }
    });

    test('nothing answers a message that is not proven', () {
      expect(canUpdateMessage(message()), isTrue);
      final hidden = message(content: null, security: MessageSecurity.unproven);
      expect(canUpdateMessage(hidden), isFalse);
      expect(canEditMessage(hidden, currentUserId: 'alice'), isFalse);
      expect(
        canDeleteMessage(hidden, currentUserId: 'bob', canManageMessages: true),
        isTrue,
      );
    });

    test('cannot empty a message, but can empty the caption of a file', () {
      final edits = [update('u1', body: '')];
      expect(message(updates: edits).text, 'hello');
      const file = ChatAttachment(
        name: 'a.png',
        size: 1,
        mimeType: 'image/png',
      );
      expect(message(updates: edits, attachments: [file]).text, '');
    });

    test('are for your own encrypted messages', () {
      expect(canEditMessage(message(), currentUserId: 'alice'), isTrue);
      expect(canEditMessage(message(), currentUserId: 'bob'), isFalse);
      expect(canEditMessage(message(), currentUserId: null), isFalse);
      expect(
        canEditMessage(message(deleted: true), currentUserId: 'alice'),
        isFalse,
      );
      expect(
        canEditMessage(
          message(security: MessageSecurity.plaintext),
          currentUserId: 'alice',
        ),
        isFalse,
      );
    });
  });

  group('reactions', () {
    test('are grouped by emoji, each member counted once', () {
      final m = message(
        updates: [
          reaction('u1', '👍'),
          reaction('u2', '🎉', by: 'carol'),
          reaction('u3', '👍', by: 'carol'),
          reaction('u4', '👍'),
        ],
      );
      expect(m.reactions.map((r) => r.emoji), ['👍', '🎉']);
      expect(m.reactions.first.userIds, ['bob', 'carol']);
      expect(m.reactions.first.by('bob').map((u) => u.id), ['u1', 'u4']);
      expect(m.text, 'hello');
      expect(m.edited, isFalse);
    });

    test('go with a deleted message', () {
      expect(
        message(deleted: true, updates: [reaction('u1', '👍')]).reactions,
        isEmpty,
      );
    });
  });

  group('merging messages', () {
    test('keeps the updates when the new copy does not say', () {
      final merged = mergeMessages(
        [
          message(updates: [reaction('u1', '👍')]),
        ],
        [message()],
      );
      expect(merged.single.reactions, hasLength(1));
    });

    test('takes what the new copy says, when it says', () {
      final merged = mergeMessages(
        [
          message(updates: [reaction('u1', '👍')]),
        ],
        [message(updates: const [])],
      );
      expect(merged.single.reactions, isEmpty);
    });
  });

  group('the update log', () {
    test('keeps what arrived while a page was on its way', () {
      final log = UpdateLog();
      log.add(reaction('old', '👍'));
      final since = log.mark();
      log.add(reaction('new', '🎉', second: 3));

      final updates = log.onto('m1', [
        reaction('read', '❤️', second: 2),
      ], since: since);
      expect(updates.map((u) => u.id), ['read', 'new']);
      expect(log.onto('m2', const [], since: since), isEmpty);
    });

    test('lets a page drop what was taken back while away', () {
      final log = UpdateLog()..add(reaction('gone', '👍'));
      expect(log.onto('m1', const [], since: log.mark()), isEmpty);
    });

    test('never brings back what was taken back', () {
      final log = UpdateLog();
      final since = log.mark();
      log
        ..add(reaction('u1', '👍'))
        ..remove('u1');
      expect(log.onto('m1', [reaction('u1', '👍')], since: since), isEmpty);
      expect(
        log
            .merge([reaction('u1', '👍')], [reaction('u2', '🎉')])
            .map((u) => u.id),
        ['u2'],
      );
    });

    test('orders by when the server took them, and holds each once', () {
      final log = UpdateLog();
      final merged = log.merge(
        [update('b', second: 2)],
        [
          update('a', second: 1),
          update('b', second: 2),
          update('c', second: 2),
        ],
      );
      expect(merged.map((u) => u.id), ['a', 'b', 'c']);
    });
  });
}
