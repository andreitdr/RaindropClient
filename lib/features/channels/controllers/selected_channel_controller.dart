import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/channel.dart';

/// Which channel the user last picked, or null before they have picked one.
///
/// It is deliberately *only* the user's choice, not the resolved channel:
/// the id may belong to another server, or to a channel that has since been
/// deleted, so whoever renders the chat pane resolves it against the loaded
/// list with [resolveChannel] and falls back to the first one available.
final selectedChannelIdProvider =
    NotifierProvider<SelectedChannelController, String?>(
      SelectedChannelController.new,
    );

class SelectedChannelController extends Notifier<String?> {
  @override
  String? build() => null;

  void select(String channelId) => state = channelId;
}

/// The channel to actually show: the selected one if it is in [channels],
/// otherwise the first text channel, otherwise the first channel of any kind.
/// A direct channel is opened only when chosen: it is somebody's conversation,
/// not where a server opens, and one that has just appeared is still being set
/// up by whoever opened it — joining its encryption before they add this device
/// would leave their first message unreadable here. Null when there is no
/// other channel.
Channel? resolveChannel(List<Channel> channels, String? selectedId) {
  for (final channel in channels) {
    if (channel.id == selectedId) return channel;
  }
  return channels
          .where((c) => c.type == ChannelType.text && !c.isDirect)
          .firstOrNull ??
      channels.where((c) => !c.isDirect).firstOrNull;
}
