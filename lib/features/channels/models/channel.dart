import 'package:flutter/foundation.dart';

import '../../../core/network/channels_api.dart';

/// The channel types this client knows how to render. [unknown] is what a
/// type added to a newer server than this build arrives as — it is listed
/// and greyed out rather than crashing the sidebar.
enum ChannelType { text, voice, unknown }

/// A channel as the UI needs it: the server's [ChannelSummary] reduced to
/// what the sidebar and chat pane actually read, with the permission strings
/// resolved into the questions this feature asks of them.
class Channel {
  const Channel({
    required this.id,
    required this.name,
    required this.type,
    this.canSendMessages = false,
    this.canRename = false,
    this.canDelete = false,
    this.canManageMessages = false,
    this.canConnect = false,
    this.canSpeak = false,
    this.canAttachFiles = false,
    this.position = 0,
    this.categoryId,
    this.topic,
    this.participantIds = const [],
    this.disappearAfter,
  });

  final String id;
  final String name;
  final ChannelType type;

  /// Whether the server would accept a message from us here. The composer is
  /// disabled when it wouldn't, rather than letting the send fail with a 403.
  final bool canSendMessages;

  /// Whether we may rename this channel: the caller's roles grant
  /// `rename_channels`. Having created it counts for nothing.
  final bool canRename;

  /// Whether we may delete this channel and everything in it.
  final bool canDelete;

  /// Whether we may delete *other* members' messages here. Deleting our own
  /// needs no permission at all, so this never gates that.
  final bool canManageMessages;

  /// Whether we may join this channel's call. Only meaningful for voice.
  final bool canConnect;

  /// Whether we would be heard in this channel's call, rather than only
  /// listening. The server can still mute somebody for everyone on top.
  final bool canSpeak;

  /// Whether we may add files to the messages we post here. The composer
  /// hides its attach button when we may not.
  final bool canAttachFiles;

  /// Its place among the channels of its category, lowest first; ties go by
  /// name.
  final int position;

  /// The category it is in; null for none.
  final String? categoryId;

  /// What it is about; null for nothing said.
  final String? topic;

  /// For a direct channel (a [ChannelType.text] one only its two members can
  /// see), those two; empty for any other.
  final List<String> participantIds;

  bool get isDirect => participantIds.isNotEmpty;

  /// How long a message sent here now lasts; null when messages stay.
  final Duration? disappearAfter;

  /// Whether this account may change [disappearAfter]: a moderator here, or
  /// either member of a direct channel.
  bool get canSetDisappearing =>
      type == ChannelType.text && (isDirect || canManageMessages);

  /// The member a direct channel is with, seen by [me]; null for any other.
  String? otherParticipant(String? me) => !isDirect
      ? null
      : participantIds.firstWhere(
          (id) => id.toLowerCase() != me?.toLowerCase(),
          orElse: () => participantIds.first,
        );

  Channel placed({required String? categoryId, required int position}) =>
      Channel(
        id: id,
        name: name,
        type: type,
        canSendMessages: canSendMessages,
        canRename: canRename,
        canDelete: canDelete,
        canManageMessages: canManageMessages,
        canConnect: canConnect,
        canSpeak: canSpeak,
        canAttachFiles: canAttachFiles,
        position: position,
        categoryId: categoryId,
        topic: topic,
        participantIds: participantIds,
        disappearAfter: disappearAfter,
      );

  factory Channel.fromSummary(ChannelSummary summary) => Channel(
    id: summary.channelId,
    name: summary.name,
    type: switch (summary.type) {
      ChannelTypeNames.text => ChannelType.text,
      ChannelTypeNames.voice => ChannelType.voice,
      // Everything a text channel does, between two members.
      ChannelTypeNames.direct => ChannelType.text,
      _ => ChannelType.unknown,
    },
    canSendMessages: summary.can(ChannelPermissionNames.sendMessages),
    canRename: summary.can(ChannelPermissionNames.renameChannels),
    canDelete: summary.can(ChannelPermissionNames.deleteChannels),
    canManageMessages: summary.can(ChannelPermissionNames.manageMessages),
    canConnect: summary.can(ChannelPermissionNames.connect),
    canSpeak: summary.can(ChannelPermissionNames.speak),
    canAttachFiles: summary.can(ChannelPermissionNames.attachFiles),
    position: summary.position,
    categoryId: summary.categoryId,
    topic: summary.topic,
    participantIds: summary.isDirect ? summary.participantIds : const [],
    disappearAfter: summary.disappearAfter,
  );
}

/// One heading in the sidebar and the channels under it: either the channels
/// of one [type] in no category, or a [category]'s channels of any type.
class ChannelSection {
  const ChannelSection({
    required this.title,
    required this.channels,
    this.type,
    this.category,
  });

  final String title;
  final List<Channel> channels;

  /// For the channels in no category: which kind these are.
  final ChannelType? type;

  /// For a category's channels: which category.
  final CategorySummary? category;
}

const _typeTitles = {
  ChannelType.text: 'Text Channels',
  ChannelType.voice: 'Voice Channels',
  ChannelType.unknown: 'Other',
};

/// [channels] in the server's arrangement: those in no category (or in one
/// that is gone) first, then each category's in [categories]' order; within
/// each, by position, then name.
List<Channel> arrangeChannels(
  Iterable<Channel> channels,
  List<CategorySummary> categories,
) {
  final order = {for (final (i, c) in categories.indexed) c.categoryId: i};
  int section(Channel c) => order[c.categoryId] ?? -1;
  return [...channels]..sort((a, b) {
    final bySection = section(a).compareTo(section(b));
    if (bySection != 0) return bySection;
    final byPosition = a.position.compareTo(b.position);
    if (byPosition != 0) return byPosition;
    return a.name.toLowerCase().compareTo(b.name.toLowerCase());
  });
}

/// The sidebar's headings. The channels in no category come first, grouped
/// by type — a type with none is dropped, except the text and voice headings
/// when [alwaysShowText] and [alwaysShowVoice] are set, which is where a
/// member who may create channels finds the button for that kind. Then every
/// category, empty or not, with its channels of any type. [channels] must
/// already be in the server's order ([arrangeChannels]).
List<ChannelSection> sectionsOf(
  List<Channel> channels, {
  List<CategorySummary> categories = const [],
  bool alwaysShowText = false,
  bool alwaysShowVoice = false,
}) {
  // Direct channels are listed apart: see [directChannels].
  final known = {for (final c in categories) c.categoryId};
  final loose = [
    for (final c in channels)
      if (!c.isDirect && !known.contains(c.categoryId)) c,
  ];
  return [
    for (final type in ChannelType.values)
      if (loose.any((c) => c.type == type) ||
          (alwaysShowText && type == ChannelType.text) ||
          (alwaysShowVoice && type == ChannelType.voice))
        ChannelSection(
          type: type,
          title: _typeTitles[type]!,
          channels: [
            for (final c in loose)
              if (c.type == type) c,
          ],
        ),
    for (final category in categories)
      ChannelSection(
        category: category,
        title: category.name,
        channels: [
          for (final c in channels)
            if (!c.isDirect && c.categoryId == category.categoryId) c,
        ],
      ),
  ];
}

/// The direct channels among [channels], in the order given.
List<Channel> directChannels(List<Channel> channels) => [
  for (final c in channels)
    if (c.isDirect) c,
];

/// Moves [channelId] into [categoryId] (null: none), just before [beforeId],
/// or at the end of its kind there when [beforeId] is null or not in that
/// place. Returns the new places of every channel in the destination, numbered
/// from 0 in the order they are shown, which is what to send to the server;
/// empty when nothing would change.
///
/// Channels in no category are shown grouped by type, so one only moves among
/// those of its own type there.
List<ChannelPlacement> moveChannel(
  List<Channel> channels,
  List<CategorySummary> categories, {
  required String channelId,
  required String? categoryId,
  String? beforeId,
}) {
  // Direct channels sit in no arrangement.
  final arranged = arrangeChannels([
    for (final c in channels)
      if (!c.isDirect) c,
  ], categories);
  final moving = arranged.where((c) => c.id == channelId).firstOrNull;
  if (moving == null) return const [];
  final known = {for (final c in categories) c.categoryId};
  final target = known.contains(categoryId) ? categoryId : null;
  bool inTarget(Channel c) =>
      (known.contains(c.categoryId) ? c.categoryId : null) == target;

  // In the order shown: by type first when in no category.
  final place = [
    for (final c in arranged)
      if (c.id != channelId && inTarget(c)) c,
  ];
  if (target == null) {
    place.sort(
      (a, b) => a.type.index.compareTo(b.type.index),
    ); // stable: keeps the server's order within each type
  }

  var at = place.indexWhere(
    (c) => c.id == beforeId && (target != null || c.type == moving.type),
  );
  if (at < 0) {
    at = target == null
        ? place.lastIndexWhere((c) => c.type.index <= moving.type.index) + 1
        : place.length;
  }
  place.insert(at, moving);

  final before = [
    for (final c in arranged)
      if (inTarget(c)) c.id,
  ];
  final after = [for (final c in place) c.id];
  final wasHere = inTarget(moving);
  if (wasHere && _sameOrder(before, after, target == null, arranged)) {
    return const [];
  }
  return [
    for (final (i, c) in place.indexed)
      ChannelPlacement(channelId: c.id, categoryId: target, position: i),
  ];
}

bool _sameOrder(
  List<String> before,
  List<String> after,
  bool byType,
  List<Channel> arranged,
) {
  if (!byType) return listEquals(before, after);
  // In no category the server's order across types does not show; compare
  // within each type.
  final types = {for (final c in arranged) c.id: c.type};
  for (final type in ChannelType.values) {
    final a = [
      for (final id in before)
        if (types[id] == type) id,
    ];
    final b = [
      for (final id in after)
        if (types[id] == type) id,
    ];
    if (!listEquals(a, b)) return false;
  }
  return true;
}
