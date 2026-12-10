import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/features/channels/models/channel.dart';
import 'package:raindrop_client/features/chat/models/message.dart';
import 'package:raindrop_client/features/chat/widgets/disappearing.dart';
import 'package:raindrop_client/features/settings/widgets/chat_settings_section.dart';

void main() {
  final now = DateTime.utc(2026, 5, 1, 12);

  ChatMessage message(String id, {DateTime? expiresAt}) => ChatMessage(
    id: id,
    authorId: 'a',
    content: id,
    sentAt: DateTime.utc(2026, 5, 1),
    expiresAt: expiresAt,
  );

  test('a message whose time is up is left out, and only then', () {
    final stays = message('stays');
    final due = message('due', expiresAt: now);
    final later = message(
      'later',
      expiresAt: now.add(const Duration(hours: 1)),
    );
    final kept = withoutExpired([stays, due, later], now);
    expect(kept.map((m) => m.id), ['stays', 'later']);
    expect(due.expiredAt(now.subtract(const Duration(seconds: 1))), isFalse);

    final none = [stays, later];
    expect(identical(withoutExpired(none, now), none), isTrue);
  });

  test('the next message to go is the soonest still to come', () {
    expect(
      nextExpiry([
        message('a', expiresAt: now.add(const Duration(days: 1))),
        message('b', expiresAt: now.add(const Duration(minutes: 5))),
        message('c', expiresAt: now),
        message('d'),
      ], now),
      now.add(const Duration(minutes: 5)),
    );
    expect(nextExpiry([message('d')], now), isNull);
  });

  test('a copy keeps its time', () {
    final m = message('m', expiresAt: now);
    expect(m.copyWith(updates: const []).expiresAt, now);
  });

  test('the timer reads as a day, a week or weeks', () {
    expect(disappearingChoices.map(disappearingLabel), [
      '1 day',
      '1 week',
      '4 weeks',
    ]);
    expect(disappearingLabel(const Duration(days: 3)), '3 days');
    expect(keepLabel(365), '1 year');
    expect(keepLabel(30), '30 days');
  });

  test('a moderator, or either member of a direct channel, sets the timer', () {
    const text = Channel(id: 'c', name: 'c', type: ChannelType.text);
    expect(text.canSetDisappearing, isFalse);
    expect(
      const Channel(
        id: 'c',
        name: 'c',
        type: ChannelType.text,
        canManageMessages: true,
      ).canSetDisappearing,
      isTrue,
    );
    expect(
      const Channel(
        id: 'd',
        name: '@dm',
        type: ChannelType.text,
        participantIds: ['a', 'b'],
      ).canSetDisappearing,
      isTrue,
    );
    expect(
      const Channel(
        id: 'v',
        name: 'v',
        type: ChannelType.voice,
        canManageMessages: true,
      ).canSetDisappearing,
      isFalse,
    );
  });
}
