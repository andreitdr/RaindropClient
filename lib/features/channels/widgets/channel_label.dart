import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../servers/controllers/session_controller.dart';
import '../../servers/controllers/user_lookup.dart';
import '../models/channel.dart';

/// What to call [channel] on screen without its mark: its name, or for a
/// direct channel the other member's. For build methods only: it watches.
String channelTitle(WidgetRef ref, String serverId, Channel channel) {
  if (!channel.isDirect) return channel.name;
  final me = ref
      .watch(serverSessionProvider(serverId))
      .valueOrNull
      ?.currentUser
      .userId;
  final other = channel.otherParticipant(me);
  return other == null
      ? 'Direct message'
      : displayNameFor(ref, (serverId: serverId, userId: other));
}

/// [channelTitle] with its mark: `#general`, or `@alice`.
String channelLabel(WidgetRef ref, String serverId, Channel channel) =>
    '${channel.isDirect ? '@' : '#'}${channelTitle(ref, serverId, channel)}';

/// The icon a channel is drawn with.
IconData channelIcon(Channel channel) => channel.isDirect
    ? Icons.alternate_email
    : channel.type == ChannelType.voice
    ? Icons.volume_up_outlined
    : Icons.tag;
