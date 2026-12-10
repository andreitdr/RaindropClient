import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/core/network/channels_api.dart';
import 'package:raindrop_client/features/channels/controllers/selected_channel_controller.dart';
import 'package:raindrop_client/features/channels/models/channel.dart';

Channel channel(
  String id, {
  ChannelType type = ChannelType.text,
  String? category,
  int position = 0,
}) => Channel(
  id: id,
  name: id,
  type: type,
  categoryId: category,
  position: position,
);

const food = CategorySummary(categoryId: 'food', name: 'Food', position: 1);
const work = CategorySummary(categoryId: 'work', name: 'Work', position: 0);
const categories = [work, food];

List<String> ids(Iterable<Channel> channels) => [
  for (final c in channels) c.id,
];

Map<String, (String?, int)> places(List<ChannelPlacement> placements) => {
  for (final p in placements) p.channelId: (p.categoryId, p.position),
};

void main() {
  group('arrangeChannels', () {
    test(
      'no category first, then each category in order; by place, then name',
      () {
        final arranged = arrangeChannels([
          channel('lunch', category: 'food', position: 1),
          channel('breakfast', category: 'food', position: 0),
          channel('zebra'),
          channel('apple'),
          channel('first', position: -1),
          channel('standup', category: 'work'),
          channel('lost', category: 'gone', position: 5),
        ], categories);
        expect(ids(arranged), [
          'first',
          'apple',
          'zebra',
          'lost',
          'standup',
          'breakfast',
          'lunch',
        ]);
      },
    );
  });

  group('sectionsOf', () {
    test('kinds in no category, then every category, even empty', () {
      final sections = sectionsOf(
        arrangeChannels([
          channel('general'),
          channel('call', type: ChannelType.voice),
          channel('menu', category: 'food'),
          channel('kitchen', type: ChannelType.voice, category: 'food'),
        ], categories),
        categories: categories,
      );
      expect(
        [for (final s in sections) s.title],
        ['Text Channels', 'Voice Channels', 'Work', 'Food'],
      );
      expect(sections[2].channels, isEmpty);
      expect(ids(sections[3].channels), ['kitchen', 'menu']);
    });
  });

  group('moveChannel', () {
    final channels = [
      channel('a', category: 'food', position: 0),
      channel('b', category: 'food', position: 1),
      channel('c', category: 'food', position: 2),
      channel('general', position: 0),
      channel('random', position: 1),
      channel('call', type: ChannelType.voice, position: 2),
    ];

    test('before another channel, renumbering the place it lands in', () {
      expect(
        places(
          moveChannel(
            channels,
            categories,
            channelId: 'c',
            categoryId: 'food',
            beforeId: 'a',
          ),
        ),
        {'c': ('food', 0), 'a': ('food', 1), 'b': ('food', 2)},
      );
    });

    test('into another category, at the end', () {
      expect(
        places(
          moveChannel(
            channels,
            categories,
            channelId: 'random',
            categoryId: 'food',
          ),
        ),
        {
          'a': ('food', 0),
          'b': ('food', 1),
          'c': ('food', 2),
          'random': ('food', 3),
        },
      );
    });

    test('out of a category, at the end of its own kind', () {
      expect(
        places(
          moveChannel(channels, categories, channelId: 'a', categoryId: null),
        ),
        {
          'general': (null, 0),
          'random': (null, 1),
          'a': (null, 2),
          'call': (null, 3),
        },
      );
    });

    test('in no category it only moves among its own kind', () {
      // Dropped before a voice channel: a text channel goes at the end of the
      // text channels instead.
      expect(
        places(
          moveChannel(
            channels,
            categories,
            channelId: 'general',
            categoryId: null,
            beforeId: 'call',
          ),
        ),
        {'random': (null, 0), 'general': (null, 1), 'call': (null, 2)},
      );
    });

    test('nothing to send when nothing would change', () {
      expect(
        moveChannel(
          channels,
          categories,
          channelId: 'b',
          categoryId: 'food',
          beforeId: 'c',
        ),
        isEmpty,
      );
      expect(
        moveChannel(
          channels,
          categories,
          channelId: 'random',
          categoryId: null,
        ),
        isEmpty,
      );
      expect(
        moveChannel(
          channels,
          categories,
          channelId: 'nowhere',
          categoryId: null,
        ),
        isEmpty,
      );
    });

    test('a category that is gone means none', () {
      expect(
        places(
          moveChannel(channels, categories, channelId: 'a', categoryId: 'gone'),
        )['a'],
        (null, 2),
      );
    });
  });

  group('direct channels', () {
    const dm = Channel(
      id: 'dm',
      name: '@dm:00',
      type: ChannelType.text,
      participantIds: ['me', 'them'],
    );
    final channels = [
      dm,
      channel('general'),
      channel('food1', category: 'food'),
    ];

    test('are listed apart, not in any section or arrangement', () {
      final sections = sectionsOf(
        arrangeChannels(channels, categories),
        categories: categories,
      );
      expect(
        sections.expand((s) => s.channels).map((c) => c.id),
        isNot(contains('dm')),
      );
      expect(ids(directChannels(channels)), ['dm']);
      expect(
        moveChannel(channels, categories, channelId: 'dm', categoryId: 'food'),
        isEmpty,
      );
    });

    test('are with the other member, and never where a server opens', () {
      expect(dm.otherParticipant('me'), 'them');
      expect(dm.otherParticipant('ME'), 'them');
      expect(channel('general').otherParticipant('me'), isNull);
      expect(resolveChannel(channels, null)!.id, 'general');
      expect(resolveChannel([dm], null), isNull);
      expect(resolveChannel(channels, 'dm')!.id, 'dm');
    });
  });
}
