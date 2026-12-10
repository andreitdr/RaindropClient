/// The app's view of `raindrop.v1.ChannelService` (RaindropProto's
/// `channels.proto`).
///
/// What lives inside a channel is per-type and stays out of this file, the
/// same way the server splits `Channels/` from `Channels/Text/` — see
/// `text_messages_api.dart`.
library;

import 'grpc/protocol.dart' as pb;
import 'grpc/wire.dart';
import 'raindrop_channel.dart';

/// The wire names for a channel type. Anything else is a type this client is
/// too old to render, which is why [ChannelSummary.type] stays a string.
abstract final class ChannelTypeNames {
  static const text = 'text';
  static const voice = 'voice';

  /// A text channel between two members, and nobody else.
  static const direct = 'direct';
}

/// The permission names `ChannelSummary.yourPermissions` is drawn from, so
/// the UI can grey out what the server would refuse anyway. These mirror
/// `PermissionNames` in `RaindropServer/Roles/Permission.cs`; the server
/// resolves a member's roles into this list per channel, so the client never
/// has to know what a role is to know what it may do.
///
/// A server running a newer build may send a name that is not here, which is
/// why [ChannelSummary.yourPermissions] stays a list of strings — the extra
/// name is simply one this client does not act on. These are only for
/// deciding which buttons to offer: the role editor draws its permissions
/// from the server's own catalogue (`RoleService.ListPermissions`), never
/// from this list.
abstract final class ChannelPermissionNames {
  static const viewChannel = 'view_channel';
  static const sendMessages = 'send_messages';
  static const manageMessages = 'manage_messages';
  static const createChannels = 'create_channels';
  static const renameChannels = 'rename_channels';
  static const deleteChannels = 'delete_channels';
  static const manageRoles = 'manage_roles';
  static const administrator = 'administrator';
  static const connect = 'connect';
  static const speak = 'speak';
  static const muteMembers = 'mute_members';
  static const attachFiles = 'attach_files';
  static const video = 'video';
  static const screenShare = 'screen_share';
  static const kickMembers = 'kick_members';
  static const banMembers = 'ban_members';
  static const createInvites = 'create_invites';
}

/// The capability a server offers channel topics, order and categories under.
const channelLayoutCapability = 'channels.layout.v1';

/// The capability a server offers direct messages under; a server whose owner
/// turned them off leaves it out.
const directMessagesCapability = 'channels.direct.v1';

/// The capability a server advertises when its text channels can make their
/// messages disappear.
const disappearingMessagesCapability = 'messages.disappearing.v1';

class ChannelSummary {
  const ChannelSummary({
    required this.channelId,
    required this.type,
    required this.name,
    required this.createdBy,
    required this.createdAtUtc,
    required this.yourPermissions,
    this.position = 0,
    this.categoryId,
    this.topic,
    this.participantIds = const [],
    this.disappearAfter,
  });

  final String channelId;
  final String type;
  final String name;
  final String createdBy;
  final DateTime createdAtUtc;
  final List<String> yourPermissions;

  /// Its place among the channels of its category, lowest first.
  final int position;

  /// The category it is in; null for none.
  final String? categoryId;

  /// What it is about; null for nothing said.
  final String? topic;

  /// For a direct channel, its two members.
  final List<String> participantIds;

  /// How long a message sent here now lasts; null when messages stay.
  final Duration? disappearAfter;

  /// Messages go here: a text channel, or a direct one, which is a text
  /// channel only two members can see.
  bool get isText =>
      type == ChannelTypeNames.text || type == ChannelTypeNames.direct;

  bool get isDirect => type == ChannelTypeNames.direct;

  bool can(String permission) => yourPermissions.contains(permission);

  factory ChannelSummary.fromProto(pb.Channel m) => ChannelSummary(
    channelId: m.channelId,
    type: m.type,
    name: m.name,
    createdBy: m.createdBy,
    createdAtUtc: Wire.time(m.createdAt),
    yourPermissions: List.unmodifiable(m.yourPermissions),
    position: m.position,
    categoryId: m.hasCategoryId() ? m.categoryId : null,
    topic: m.hasTopic() ? m.topic : null,
    participantIds: List.unmodifiable(m.participantIds),
    disappearAfter: m.hasDisappearAfterSeconds()
        ? Duration(seconds: m.disappearAfterSeconds)
        : null,
  );
}

/// A heading channels are grouped under. Every member sees every category.
class CategorySummary {
  const CategorySummary({
    required this.categoryId,
    required this.name,
    required this.position,
  });

  final String categoryId;
  final String name;

  /// Its place among the categories, lowest first.
  final int position;

  factory CategorySummary.fromProto(pb.ChannelCategory m) => CategorySummary(
    categoryId: m.categoryId,
    name: m.name,
    position: m.position,
  );
}

/// Where a channel sits.
class ChannelPlacement {
  const ChannelPlacement({
    required this.channelId,
    required this.categoryId,
    required this.position,
  });

  final String channelId;

  /// Null for no category.
  final String? categoryId;
  final int position;

  factory ChannelPlacement.fromProto(pb.ChannelPlacement m) => ChannelPlacement(
    channelId: m.channelId,
    categoryId: m.hasCategoryId() ? m.categoryId : null,
    position: m.position,
  );

  pb.ChannelPlacement toProto() => pb.ChannelPlacement(
    channelId: channelId,
    categoryId: categoryId,
    position: position,
  );
}

/// The arrangement as this account sees it: every category, in order, and
/// where each channel it can see sits.
class ChannelLayout {
  const ChannelLayout({required this.categories, required this.channels});

  final List<CategorySummary> categories;
  final List<ChannelPlacement> channels;

  factory ChannelLayout.fromProto(pb.ChannelLayout m) => ChannelLayout(
    categories: [for (final c in m.categories) CategorySummary.fromProto(c)],
    channels: [for (final c in m.channels) ChannelPlacement.fromProto(c)],
  );
}

/// A server's channel list: the channels this account sees, in the server's
/// order, and every category.
class ChannelList {
  const ChannelList({required this.channels, required this.categories});

  final List<ChannelSummary> channels;
  final List<CategorySummary> categories;
}

/// The answer to deleting a channel. The server describes what it did in
/// [message]; a client acts on [channelId], which is also what the
/// `channel.deleted` event carries.
class ChannelDeleted {
  const ChannelDeleted({required this.channelId, required this.message});

  final String channelId;
  final String message;

  factory ChannelDeleted.fromProto(pb.DeleteChannelResponse m) =>
      ChannelDeleted(channelId: m.channelId, message: m.message);
}

/// `raindrop.v1.ChannelService`. One instance per connected server, built on
/// that server's [RaindropChannel].
class ChannelsApi {
  ChannelsApi(this._channel)
    : _channels = pb.ChannelServiceClient(_channel.channel);

  final RaindropChannel _channel;
  final pb.ChannelServiceClient _channels;

  /// Every channel on the server the caller may see, of every type, in the
  /// server's arrangement, and every category — what the channel sidebar
  /// draws from. An older server sends no categories and orders by name.
  Future<ChannelList> list(String token) async {
    final response = await _channel.call(
      (o) => _channels.listChannels(pb.ListChannelsRequest(), options: o),
      token: token,
    );
    return ChannelList(
      channels: [
        for (final c in response.channels) ChannelSummary.fromProto(c),
      ],
      categories: [
        for (final c in response.categories) CategorySummary.fromProto(c),
      ],
    );
  }

  /// Sets what a channel is about; empty clears it. Needs `rename_channels`
  /// in it. `topic_too_long` past 1024 characters.
  Future<ChannelSummary> setTopic(
    String token, {
    required String channelId,
    required String topic,
  }) async => ChannelSummary.fromProto(
    (await _channel.call(
      (o) => _channels.setChannelTopic(
        pb.SetChannelTopicRequest(channelId: channelId, topic: topic),
        options: o,
      ),
      token: token,
    )).channel,
  );

  /// Makes messages sent in a text channel from now on disappear [after] that
  /// long (a day, a week or four weeks), or stay with null. Needs
  /// `manage_messages` there, or being one of a direct channel's members.
  Future<ChannelSummary> setDisappearing(
    String token, {
    required String channelId,
    required Duration? after,
  }) async => ChannelSummary.fromProto(
    (await _channel.call(
      (o) => _channels.setDisappearingMessages(
        pb.SetDisappearingMessagesRequest(
          channelId: channelId,
          seconds: after?.inSeconds ?? 0,
        ),
        options: o,
      ),
      token: token,
    )).channel,
  );

  /// Moves channels and categories; what is not named keeps its place. Needs
  /// the server-wide `rename_channels`.
  Future<ChannelLayout> arrange(
    String token, {
    List<ChannelPlacement> channels = const [],
    Map<String, int> categories = const {},
  }) async => ChannelLayout.fromProto(
    (await _channel.call(
      (o) => _channels.arrangeChannels(
        pb.ArrangeChannelsRequest(
          channels: [for (final c in channels) c.toProto()],
          categories: [
            for (final e in categories.entries)
              pb.CategoryPlacement(categoryId: e.key, position: e.value),
          ],
        ),
        options: o,
      ),
      token: token,
    )).layout,
  );

  /// Adds a category at the end. `invalid_category_name`,
  /// `too_many_categories`.
  Future<CategorySummary> createCategory(
    String token, {
    required String name,
  }) async => CategorySummary.fromProto(
    (await _channel.call(
      (o) => _channels.createCategory(
        pb.CreateCategoryRequest(name: name),
        options: o,
      ),
      token: token,
    )).category,
  );

  Future<CategorySummary> renameCategory(
    String token, {
    required String categoryId,
    required String name,
  }) async => CategorySummary.fromProto(
    (await _channel.call(
      (o) => _channels.renameCategory(
        pb.RenameCategoryRequest(categoryId: categoryId, name: name),
        options: o,
      ),
      token: token,
    )).category,
  );

  /// The direct channel with [userId], made the first time it is asked for.
  /// `direct_messages_disabled`, `member_not_found`.
  Future<ChannelSummary> openDirect(
    String token, {
    required String userId,
  }) async => ChannelSummary.fromProto(
    (await _channel.call(
      (o) => _channels.openDirect(
        pb.OpenDirectRequest(userId: userId),
        options: o,
      ),
      token: token,
    )).channel,
  );

  /// Stops [userId] and this account writing to each other in direct
  /// messages. Says nothing to them.
  Future<void> block(String token, {required String userId}) => _channel.call(
    (o) => _channels.blockMember(
      pb.BlockMemberRequest(userId: userId),
      options: o,
    ),
    token: token,
  );

  Future<void> unblock(String token, {required String userId}) => _channel.call(
    (o) => _channels.unblockMember(
      pb.UnblockMemberRequest(userId: userId),
      options: o,
    ),
    token: token,
  );

  /// Whom this account has blocked.
  Future<List<String>> blocked(String token) async => List.unmodifiable(
    (await _channel.call(
      (o) => _channels.listBlocked(pb.ListBlockedRequest(), options: o),
      token: token,
    )).userIds,
  );

  /// Removes a category; its channels stay, in none.
  Future<void> deleteCategory(String token, {required String categoryId}) =>
      _channel.call(
        (o) => _channels.deleteCategory(
          pb.DeleteCategoryRequest(categoryId: categoryId),
          options: o,
        ),
        token: token,
      );

  /// Creates a channel and returns it as the creator sees it. Needs the
  /// server-wide `create_channels` permission. The server refuses any
  /// [type] it has no module for with `channel_type_unsupported`.
  Future<ChannelSummary> create(
    String token, {
    required String name,
    String type = ChannelTypeNames.text,
  }) async => ChannelSummary.fromProto(
    (await _channel.call(
      (o) => _channels.createChannel(
        pb.CreateChannelRequest(type: type, name: name),
        options: o,
      ),
      token: token,
    )).channel,
  );

  /// Renames a channel. Needs `rename_channels` in it.
  Future<ChannelSummary> rename(
    String token, {
    required String channelId,
    required String name,
  }) async => ChannelSummary.fromProto(
    (await _channel.call(
      (o) => _channels.renameChannel(
        pb.RenameChannelRequest(channelId: channelId, name: name),
        options: o,
      ),
      token: token,
    )).channel,
  );

  /// Deletes a channel and every message in it. Needs `delete_channels` in
  /// it.
  Future<ChannelDeleted> delete(
    String token, {
    required String channelId,
  }) async => ChannelDeleted.fromProto(
    await _channel.call(
      (o) => _channels.deleteChannel(
        pb.DeleteChannelRequest(channelId: channelId),
        options: o,
      ),
      token: token,
    ),
  );
}
