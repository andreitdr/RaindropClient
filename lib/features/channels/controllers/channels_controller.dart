import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/network/channels_api.dart';
import '../../../core/network/event_stream.dart';
import '../../servers/controllers/live_sync.dart';
import '../../servers/controllers/session_controller.dart';
import '../models/channel.dart';

/// A connected server's channel list, fetched from `ChannelService.ListChannels`, one
/// entry per server id, and kept current by the event stream: channels
/// created, renamed or deleted anywhere arrive as events, and a role change —
/// which can change which channels this account sees, and what it may do in
/// them — re-reads the list.
final channelsProvider =
    AsyncNotifierProvider.family<ChannelsController, List<Channel>, String>(
      ChannelsController.new,
    );

/// A server's channel categories, in order: empty on a server without
/// `channels.layout.v1`, and on one that has none yet. Kept by the
/// [ChannelsController], which reads them with the channels.
/// Whom this account has blocked on a server, in direct messages.
final blockedMembersProvider =
    AsyncNotifierProvider.family<BlockedMembersController, Set<String>, String>(
      BlockedMembersController.new,
    );

class BlockedMembersController
    extends FamilyAsyncNotifier<Set<String>, String> {
  ServerSession? _session;

  @override
  Future<Set<String>> build(String serverId) async {
    final session = await ref.watch(serverSessionProvider(serverId).future);
    _session = session;
    final info = await ref.watch(serverInfoProvider(serverId).future);
    if (session == null ||
        !(info?.capabilities.contains(directMessagesCapability) ?? false)) {
      return const {};
    }
    return {...await session.channelsApi.blocked(session.token)};
  }

  /// Blocks or unblocks [userId]. The direct channel's composer follows by
  /// itself: the server sends the channel again with what may be done in it.
  Future<void> setBlocked(String userId, bool blocked) async {
    final session = _session ?? (throw StateError('Not signed in.'));
    blocked
        ? await session.channelsApi.block(session.token, userId: userId)
        : await session.channelsApi.unblock(session.token, userId: userId);
    final current = state.valueOrNull ?? const <String>{};
    state = AsyncData(
      blocked ? {...current, userId} : ({...current}..remove(userId)),
    );
  }
}

final channelCategoriesProvider =
    Provider.family<List<CategorySummary>, String>((ref, serverId) {
      ref.watch(channelsProvider(serverId));
      return ref.read(channelsProvider(serverId).notifier).categories;
    });

class ChannelsController extends FamilyAsyncNotifier<List<Channel>, String> {
  ServerSession? _session;
  bool _resyncing = false;

  /// The server's categories, in order; see [channelCategoriesProvider].
  List<CategorySummary> get categories => _categories;
  List<CategorySummary> _categories = const [];

  /// False until the first list has been read; events before then are held
  /// in [_early] and applied to it.
  bool _loaded = false;
  final _early = <ServerEvent>[];

  @override
  Future<List<Channel>> build(String serverId) async {
    // Riverpod reuses this instance on rebuild, so per-build state resets.
    _loaded = false;
    _early.clear();
    _categories = const [];

    // Re-fetches on its own when the session changes — signing out empties
    // the list, signing back in refills it.
    final session = await ref.watch(serverSessionProvider(serverId).future);
    _session = session;
    if (session == null) return const [];

    // No fallback poll: the list changes rarely, and it never polled before
    // there was a stream. A reconnect re-reads it anyway.
    LiveSync(ref, serverId: serverId, onEvent: _apply, resync: _resync);

    var channels = await _read(session);
    _loaded = true;
    // A role change seen while loading may or may not be reflected in what
    // was just read, so it earns one more read once the list is showing.
    var reread = false;
    for (final event in _early) {
      channels = _applyTo(channels, _categories, event) ?? channels;
      reread |= _changesPermissions(event);
    }
    _early.clear();
    if (reread) Future.microtask(_resync);
    return channels;
  }

  Future<void> refresh() async {
    state = await AsyncValue.guard(() => build(arg));
  }

  // ── Changing channels ────────────────────────────────────────────────────
  //
  // Each of these throws the server's [ApiException] for the caller to show,
  // and folds the answer into the list itself rather than waiting for the
  // echoed `channel.*` event. The event arrives too — the server tells the
  // member who caused a change as well — and merges on id, so the two cannot
  // leave a channel showing twice.

  /// Creates a channel called [name] — text unless [type] says otherwise —
  /// and returns it as the server made it. Needs the server-wide
  /// `create_channels` permission.
  Future<Channel> create(
    String name, {
    ChannelType type = ChannelType.text,
  }) async {
    final session = _requireSession();
    final channel = Channel.fromSummary(
      await session.channelsApi.create(
        session.token,
        name: name,
        type: type == ChannelType.voice
            ? ChannelTypeNames.voice
            : ChannelTypeNames.text,
      ),
    );
    _upsert(channel);
    return channel;
  }

  /// Renames the channel with [channelId]. Needs `rename_channels` in it.
  Future<void> rename(String channelId, String name) async {
    final session = _requireSession();
    _upsert(
      Channel.fromSummary(
        await session.channelsApi.rename(
          session.token,
          channelId: channelId,
          name: name,
        ),
      ),
    );
  }

  /// Deletes the channel with [channelId] and every message in it. Needs
  /// `delete_channels` in it. If it was the selected channel, the shell falls
  /// back to another one by itself — see `resolveChannel`.
  Future<void> delete(String channelId) async {
    final session = _requireSession();
    await session.channelsApi.delete(session.token, channelId: channelId);
    final current = state.valueOrNull;
    if (current == null) return;
    state = AsyncData([
      for (final c in current)
        if (c.id != channelId) c,
    ]);
  }

  /// The direct channel with [userId], made the first time; shown at once.
  Future<Channel> openDirect(String userId) async {
    final session = _requireSession();
    final channel = Channel.fromSummary(
      await session.channelsApi.openDirect(session.token, userId: userId),
    );
    _upsert(channel);
    return channel;
  }

  /// Sets what a channel is about; empty clears it. Needs `rename_channels`
  /// in it.
  Future<void> setTopic(String channelId, String topic) async {
    final session = _requireSession();
    _upsert(
      Channel.fromSummary(
        await session.channelsApi.setTopic(
          session.token,
          channelId: channelId,
          topic: topic,
        ),
      ),
    );
  }

  /// Makes messages sent in a channel from now on disappear [after] that long,
  /// or stay with null. See [Channel.canSetDisappearing].
  Future<void> setDisappearing(String channelId, Duration? after) async {
    final session = _requireSession();
    _upsert(
      Channel.fromSummary(
        await session.channelsApi.setDisappearing(
          session.token,
          channelId: channelId,
          after: after,
        ),
      ),
    );
  }

  /// Moves a channel into [categoryId] (null: none), before [beforeId] or at
  /// the end. Shown at once, and put back if the server refuses. Needs the
  /// server-wide `rename_channels`.
  Future<void> move(
    String channelId, {
    required String? categoryId,
    String? beforeId,
  }) async {
    final session = _requireSession();
    final current = state.valueOrNull;
    if (current == null) return;
    final placements = moveChannel(
      current,
      _categories,
      channelId: channelId,
      categoryId: categoryId,
      beforeId: beforeId,
    );
    if (placements.isEmpty) return;
    state = AsyncData(_placed(current, placements));
    try {
      _applyLayout(
        await session.channelsApi.arrange(session.token, channels: placements),
      );
    } on Object {
      final now = state.valueOrNull;
      if (now != null) {
        state = AsyncData(
          _placed(now, [
            for (final c in current)
              if (placements.any((p) => p.channelId == c.id))
                ChannelPlacement(
                  channelId: c.id,
                  categoryId: c.categoryId,
                  position: c.position,
                ),
          ]),
        );
      }
      rethrow;
    }
  }

  /// Adds a category at the end.
  Future<void> createCategory(String name) async {
    final session = _requireSession();
    final category = await session.channelsApi.createCategory(
      session.token,
      name: name,
    );
    if (!_categories.any((c) => c.categoryId == category.categoryId)) {
      _setCategories([..._categories, category]);
    }
  }

  Future<void> renameCategory(String categoryId, String name) async {
    final session = _requireSession();
    final renamed = await session.channelsApi.renameCategory(
      session.token,
      categoryId: categoryId,
      name: name,
    );
    _setCategories([
      for (final c in _categories) c.categoryId == categoryId ? renamed : c,
    ]);
  }

  /// Removes a category; its channels stay, in none.
  Future<void> deleteCategory(String categoryId) async {
    final session = _requireSession();
    await session.channelsApi.deleteCategory(
      session.token,
      categoryId: categoryId,
    );
    _setCategories([
      for (final c in _categories)
        if (c.categoryId != categoryId) c,
    ]);
  }

  /// Moves a category one place up ([by] -1) or down (1).
  Future<void> moveCategory(String categoryId, int by) async {
    final session = _requireSession();
    final order = [..._categories];
    final from = order.indexWhere((c) => c.categoryId == categoryId);
    final to = from + by;
    if (from < 0 || to < 0 || to >= order.length) return;
    order.insert(to, order.removeAt(from));
    _applyLayout(
      await session.channelsApi.arrange(
        session.token,
        categories: {for (final (i, c) in order.indexed) c.categoryId: i},
      ),
    );
  }

  void _setCategories(List<CategorySummary> categories) {
    _categories = List.unmodifiable(categories);
    final current = state.valueOrNull;
    if (current != null) {
      state = AsyncData(arrangeChannels(current, _categories));
    }
  }

  /// Takes the server's word for where everything sits.
  void _applyLayout(ChannelLayout layout) {
    _categories = List.unmodifiable(layout.categories);
    final current = state.valueOrNull;
    if (current != null) state = AsyncData(_placed(current, layout.channels));
  }

  List<Channel> _placed(List<Channel> channels, List<ChannelPlacement> places) {
    final byId = {for (final p in places) p.channelId: p};
    return arrangeChannels([
      for (final c in channels)
        if (byId[c.id] case final p?)
          c.placed(categoryId: p.categoryId, position: p.position)
        else
          c,
    ], _categories);
  }

  ServerSession _requireSession() =>
      _session ?? (throw StateError('Not signed in to this server.'));

  void _upsert(Channel channel) {
    final current = state.valueOrNull;
    if (current == null) return;
    state = AsyncData(
      arrangeChannels([
        for (final c in current)
          if (c.id != channel.id) c,
        channel,
      ], _categories),
    );
  }

  void _apply(ServerEvent event) {
    final current = state.valueOrNull;
    if (!_loaded || current == null) {
      _early.add(event);
      return;
    }

    if (event.type == ServerEventTypes.channelLayout) {
      try {
        _applyLayout(ChannelLayout.fromProto(event.proto.channelLayout));
      } on Object {
        _resync();
      }
      return;
    }

    final next = _applyTo(current, _categories, event);
    if (next != null) {
      state = AsyncData(next);
    } else if (_changesPermissions(event)) {
      _resync();
    }
  }

  /// Folds a channel event into [channels], or answers null for an event
  /// that is not about a single channel.
  static List<Channel>? _applyTo(
    List<Channel> channels,
    List<CategorySummary> categories,
    ServerEvent event,
  ) {
    switch (event.type) {
      case ServerEventTypes.channelCreated:
      case ServerEventTypes.channelRenamed:
      case ServerEventTypes.channelUpdated:
        final Channel channel;
        try {
          // The server sends each member the channel as *they* see it, with
          // their own permissions, so this is exactly the row a re-read gives.
          channel = Channel.fromSummary(
            ChannelSummary.fromProto(switch (event.type) {
              ServerEventTypes.channelCreated => event.proto.channelCreated,
              ServerEventTypes.channelRenamed => event.proto.channelRenamed,
              _ => event.proto.channelUpdated,
            }),
          );
        } on Object {
          return null;
        }
        return arrangeChannels([
          for (final c in channels)
            if (c.id != channel.id) c,
          channel,
        ], categories);

      case ServerEventTypes.channelDeleted:
        final id = event.channelId;
        return [
          for (final c in channels)
            if (c.id != id) c,
        ];

      default:
        return null;
    }
  }

  /// Role events are not about one channel, but can change which channels
  /// this account sees and what it may do in them. Working that out here
  /// would be re-deriving the server's resolver, so the list is re-read.
  static bool _changesPermissions(ServerEvent event) => switch (event.type) {
    ServerEventTypes.roleCreated ||
    ServerEventTypes.roleUpdated ||
    ServerEventTypes.roleDeleted ||
    ServerEventTypes.memberRoles => true,
    _ => false,
  };

  Future<void> _resync() async {
    final session = _session;
    if (session == null || _resyncing) return;
    _resyncing = true;
    try {
      state = AsyncData(await _read(session));
    } on ApiException {
      // Leave the list on screen; the next event or reconnect tries again.
    } finally {
      _resyncing = false;
    }
  }

  Future<List<Channel>> _read(ServerSession session) async {
    final list = await session.channelsApi.list(session.token);
    _categories = List.unmodifiable(list.categories);
    // An older server orders by name and has no places; this keeps that.
    return arrangeChannels(list.channels.map(Channel.fromSummary), _categories);
  }
}
