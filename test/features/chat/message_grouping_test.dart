import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/features/chat/models/message.dart';
import 'package:raindrop_client/features/chat/models/message_grouping.dart';

ChatMessage _at(
  DateTime local, {
  String by = 'alice',
  String? replyTo,
  MessageSecurity security = MessageSecurity.encrypted,
}) => ChatMessage(
  id: '$local$by',
  authorId: by,
  content: 'x',
  sentAt: local.toUtc(),
  replyTo: replyTo,
  security: security,
);

void main() {
  final noon = DateTime(2026, 12, 15, 12);
  final first = _at(noon);

  test('a person still talking goes on from their last message', () {
    expect(
      continuesPrevious(first, _at(noon.add(const Duration(minutes: 5)))),
      isTrue,
    );
  });

  test('somebody else, a pause or a reply starts anew', () {
    expect(continuesPrevious(null, first), isFalse);
    expect(continuesPrevious(first, _at(noon, by: 'bob')), isFalse);
    expect(
      continuesPrevious(
        first,
        _at(noon.add(const Duration(minutes: 5, seconds: 1))),
      ),
      isFalse,
    );
    expect(continuesPrevious(first, _at(noon, replyTo: 'm')), isFalse);
    // A clock that went back is not somebody still talking.
    expect(
      continuesPrevious(first, _at(noon.subtract(const Duration(minutes: 1)))),
      isFalse,
    );
  });

  test(
    'a message with a wrong author or no proof is never part of another',
    () {
      for (final security in [
        MessageSecurity.wrongAuthor,
        MessageSecurity.unproven,
      ]) {
        final hidden = _at(noon, security: security);
        expect(continuesPrevious(first, hidden), isFalse);
        expect(continuesPrevious(hidden, first), isFalse);
      }
    },
  );

  test('midnight, where the reader is, starts a day', () {
    final late = _at(DateTime(2026, 12, 15, 23, 59));
    final early = _at(DateTime(2026, 12, 16, 0, 1));
    expect(startsDay(null, late), isTrue);
    expect(startsDay(late, early), isTrue);
    expect(continuesPrevious(late, early), isFalse);
    expect(startsDay(first, late), isFalse);
  });
}
