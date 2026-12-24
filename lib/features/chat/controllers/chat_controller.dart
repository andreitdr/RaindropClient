import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/crypto/crypto_engine.dart';
import '../../../core/crypto/message_payload.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/network/event_stream.dart';
import '../../../core/network/notifications_api.dart';
import '../../../core/network/text_messages_api.dart';
import '../../members/controllers/profiles.dart';
import '../../security/controllers/channel_groups.dart';
import '../../servers/controllers/live_sync.dart';
import '../../servers/controllers/session_controller.dart';
import '../models/message.dart';
import '../models/message_updates.dart';
import 'attachment_transfers.dart';

/// Whether messages on this server can be edited and reacted to: the server
/// keeps updates, and this device can encrypt them.
final messageUpdatesProvider = Provider.family<bool, String>((ref, serverId) {
  final info = ref.watch(serverInfoProvider(serverId)).valueOrNull;
  return (info?.capabilities.contains(messageUpdatesCapability) ?? false) &&
      ref.watch(repliesProvider(serverId));
});

/// Whether messages on this server can be replied to: what a reply is to
/// travels inside the encryption, so this device has to be able to encrypt.
final repliesProvider = Provider.family<bool, String>(
  (ref, serverId) =>
      ref.watch(channelGroupsProvider(serverId)).valueOrNull != null,
);

/// Whether reporting a message on this server can show the administrators its
/// files too (`moderation.report_files.v1`).
final reportsRevealFilesProvider = FutureProvider.family<bool, String>(
  (ref, serverId) async =>
      (await ref.watch(serverInfoProvider(serverId).future))?.capabilities
          .contains(reportFilesCapability) ??
      false,
);

/// The keys a report of [message] reveals: those of its files and of their
/// previews, each once, in the message's order.
List<({String attachmentId, Uint8List key})> revealedFilesOf(
  ChatMessage message,
) {
  final seen = <String>{};
  return [
    for (final attachment in message.attachments)
      if (attachment.descriptor case final file?) ...[
        if (seen.add(file.attachmentId))
          (attachmentId: file.attachmentId, key: file.key),
        if (file.thumbnail case final preview?)
          if (seen.add(preview.attachmentId))
            (attachmentId: preview.attachmentId, key: preview.key),
      ],
  ];
}

/// Which channel on which server a timeline belongs to. Both halves matter:
/// the same client can be signed into several servers at once, and channel
/// ids are only unique within one.
typedef ChatScope = ({String serverId, String channelId});

/// How often the newest page is re-read *while the event stream is down*.
///
/// New messages and deletions normally arrive as `message.created` and
/// `message.deleted` events (see [LiveSync]); this poll only runs while the
/// stream is reconnecting, or against a server too old to have one. Three
/// seconds is frequent enough to feel like a chat and cheap enough that an
/// idle client costs one small query per channel it has open.
const _fallbackPollInterval = Duration(seconds: 3);

/// How many messages the first load and each re-read ask for. The server caps
/// this at its own maximum (200 by default) whatever we send.
const _pageSize = 50;

/// One channel's messages, as far as this client knows them.
class ChatTimeline {
  const ChatTimeline({
    required this.messages,
    this.pending = const [],
    this.olderCursor,
    this.newerCursor,
    this.loadingOlder = false,
    this.loadingNewer = false,
  });

  /// Confirmed messages, oldest first — the order they are rendered in.
  final List<ChatMessage> messages;

  /// Optimistic messages that are still in flight or have failed. They sit
  /// after [messages] because they are, by definition, the newest thing the
  /// user did; they carry a local id until the server hands back a real one.
  final List<ChatMessage> pending;

  /// The opaque cursor for the page *before* [messages], or null once the
  /// beginning of the channel has been reached.
  final String? olderCursor;

  /// The opaque cursor for the page *after* [messages], set only while the
  /// timeline shows an older stretch of history — opened at a message from a
  /// notification — that does not reach the present yet.
  final String? newerCursor;

  final bool loadingOlder;
  final bool loadingNewer;

  bool get hasOlder => olderCursor != null;

  /// Whether newer messages exist than the ones held: the person is reading
  /// back in history, and what arrives now is past the end of what is shown.
  bool get isDetached => newerCursor != null;

  /// What the chat pane renders, top to bottom.
  List<ChatMessage> get all => [...messages, ...pending];

  ChatTimeline copyWith({
    List<ChatMessage>? messages,
    List<ChatMessage>? pending,
    String? olderCursor,
    bool clearOlderCursor = false,
    String? newerCursor,
    bool clearNewerCursor = false,
    bool? loadingOlder,
    bool? loadingNewer,
  }) => ChatTimeline(
    messages: messages ?? this.messages,
    pending: pending ?? this.pending,
    olderCursor: clearOlderCursor ? null : (olderCursor ?? this.olderCursor),
    newerCursor: clearNewerCursor ? null : (newerCursor ?? this.newerCursor),
    loadingOlder: loadingOlder ?? this.loadingOlder,
    loadingNewer: loadingNewer ?? this.loadingNewer,
  );
}

/// Sending and receiving text messages for one channel.
///
/// Auto-disposing on purpose: the event subscription (and any fallback poll)
/// lives as long as the provider, so leaving a channel stops listening to it.
final chatProvider = AsyncNotifierProvider.autoDispose
    .family<ChatController, ChatTimeline, ChatScope>(ChatController.new);

class ChatController
    extends AutoDisposeFamilyAsyncNotifier<ChatTimeline, ChatScope> {
  static const _uuid = Uuid();

  ServerSession? _session;

  /// The channel groups when the server and this device do end-to-end
  /// encryption; null against a server that does not, where messages are
  /// plaintext as before.
  ChannelGroups? _groups;
  bool _disposed = false;
  bool _polling = false;

  /// False until the first page has been read. Events that arrive before
  /// then are held in [_early] and folded into that page, so nothing sent
  /// while it was loading is lost.
  bool _loaded = false;
  final _early = <ChatMessage>[];

  /// The messages shown without their text because this device could not read
  /// them (and those whose edits or reactions it could not), as the server sent
  /// them. Another of the person's devices may hand the key over later, and
  /// [historyArrived] then looks them up again without asking the server.
  final _unread = <String, ChannelMessage>{};

  /// Which build of this controller is running, for work that outlasts one.
  int _build = 0;
  bool _rereading = false;
  bool _rereadAgain = false;

  /// The edits and reactions that arrived while this channel has been open.
  var _updates = UpdateLog();

  /// The reactions being sent or taken back right now, so a second tap does not
  /// undo a first one that has not arrived yet.
  final _reacting = <(String messageId, String emoji)>{};

  /// Fires when the next message held here disappears.
  Timer? _expiry;

  /// Every timeline this controller shows leaves out the messages whose time
  /// is up, and the next one to go is timed, so a disappearing message leaves
  /// the screen when it leaves the server. Erasing the device's copy is
  /// `MessageJanitor`'s.
  @override
  set state(AsyncValue<ChatTimeline> value) {
    final timeline = value.valueOrNull;
    if (timeline == null) {
      super.state = value;
      return;
    }
    final now = DateTime.now().toUtc();
    final kept = withoutExpired(timeline.messages, now);
    super.state = identical(kept, timeline.messages)
        ? value
        : AsyncData(timeline.copyWith(messages: kept));
    _timeExpiry(kept);
  }

  void _timeExpiry(List<ChatMessage> messages) {
    _expiry?.cancel();
    _expiry = null;
    if (_disposed) return;
    final now = DateTime.now().toUtc();
    final next = nextExpiry(messages, now);
    if (next == null) return;
    _expiry = Timer(
      next.difference(now) + const Duration(milliseconds: 50),
      () {
        final current = state;
        if (!_disposed && current.hasValue) state = current;
      },
    );
  }

  @override
  Future<ChatTimeline> build(ChatScope arg) async {
    // Riverpod reuses this instance when the provider rebuilds (a new session,
    // say), so everything per-build starts over here.
    _disposed = false;
    _loaded = false;
    _early.clear();
    _unread.clear();
    _build++;
    _rereading = false;
    _rereadAgain = false;
    _updates = UpdateLog();
    _reacting.clear();
    ref.onDispose(() {
      _disposed = true;
      _expiry?.cancel();
    });

    final session = await ref.watch(serverSessionProvider(arg.serverId).future);
    _session = session;
    if (session == null) return const ChatTimeline(messages: []);
    _groups = await ref.watch(channelGroupsProvider(arg.serverId).future);

    // Subscribed before the first read, not after: an event that lands while
    // the page is in flight is buffered rather than missed.
    LiveSync(
      ref,
      serverId: arg.serverId,
      onEvent: _apply,
      resync: _resync,
      fallbackPoll: _fallbackPollInterval,
    );

    final since = _updates.mark();
    final page = await session.textMessagesApi.history(
      session.token,
      channelId: arg.channelId,
      limit: _pageSize,
    );

    // Joining the channel's group before reading, so messages sent since this
    // device joined can be decrypted. A device that cannot join (no access to
    // the group yet) still sees the timeline, with placeholders.
    try {
      await _groups?.ensureJoined(arg.channelId);
    } on Object catch (e) {
      debugPrint('chat: could not join the encryption group: $e');
    }

    final decoded = await _decodeAll(page.messages);
    _loaded = true;
    final messages = withoutExpired(
      mergeMessages(_asOf(since, decoded), _early),
      DateTime.now().toUtc(),
    );
    _early.clear();
    _timeExpiry(messages);

    return ChatTimeline(messages: messages, olderCursor: page.nextCursor);
  }

  // ── Receiving ────────────────────────────────────────────────────────────

  /// A change pushed for this channel. `message.created` and `message.deleted`
  /// carry the whole message — the tombstone, for a deletion — so either is
  /// simply merged on id, exactly like a page that was read; an update changes
  /// the message it is to, if that is held.
  void _apply(ServerEvent event) {
    if (event.channelId != arg.channelId) return;
    try {
      switch (event.type) {
        case ServerEventTypes.messageCreated:
          final wire = ChannelMessage.fromProto(event.proto.messageCreated);
          unawaited(_applyDecoded(wire));
        case ServerEventTypes.messageDeleted:
          final wire = ChannelMessage.fromProto(event.proto.messageDeleted);
          unawaited(_applyDecoded(wire));
        case ServerEventTypes.messageUpdated:
          final wire = MessageUpdate.fromProto(event.proto.messageUpdated);
          unawaited(_applyUpdate(wire));
        case ServerEventTypes.messageUpdateRemoved:
          final removed = event.proto.messageUpdateRemoved;
          _updates.remove(removed.updateId);
          _updateMessage(removed.messageId, const []);
      }
    } on Object {
      return; // A payload this build cannot read is one it ignores.
    }
  }

  Future<void> _applyUpdate(MessageUpdate wire) async {
    final ChatUpdate? update;
    try {
      update = await _openUpdate(wire);
    } on ApiException catch (e) {
      debugPrint('chat: could not read an update that arrived: $e');
      return;
    }
    if (update == null || _disposed) return;
    _updates.add(update);
    _updateMessage(update.messageId, [update]);
  }

  /// Adds [updates] to the message they are to, if it is held, and drops any of
  /// its that were taken back.
  void _updateMessage(String messageId, List<ChatUpdate> updates) {
    final current = state.valueOrNull;
    if (_disposed || current == null) return;
    state = AsyncData(
      current.copyWith(
        messages: [
          for (final m in current.messages)
            if (m.id == messageId)
              m.copyWith(updates: _updates.merge(m.updates ?? [], updates))
            else
              m,
        ],
      ),
    );
  }

  /// [messages], from a page asked for at [since], with what was done to them
  /// while it was on its way. Right before they are shown, and not a moment
  /// sooner, or what arrives in between is lost.
  List<ChatMessage> _asOf(int since, List<ChatMessage> messages) => [
    for (final m in messages)
      if (m.updates case final updates?)
        m.copyWith(updates: _updates.onto(m.id, updates, since: since))
      else
        m,
  ];

  Future<void> _applyDecoded(ChannelMessage wire) async {
    final ChatMessage message;
    try {
      message = await _decode(wire);
    } on ApiException catch (e) {
      // Reading it needs the server, which is out of reach: the re-read after
      // reconnecting brings it.
      debugPrint('chat: could not read a message that arrived: $e');
      return;
    }
    if (_disposed) return;

    final current = state.valueOrNull;
    if (!_loaded || current == null) {
      _early.add(message);
      return;
    }

    // Reading back in history, a new message belongs after a gap that has
    // not been read yet; it is picked up on the way back to the present. A
    // change to one on screen — a deletion — still applies.
    if (current.isDetached &&
        !current.messages.any((held) => held.id == message.id)) {
      return;
    }

    state = AsyncData(
      current.copyWith(
        messages: mergeMessages(current.messages, [message]),
        pending: _withoutEchoOf(current.pending, message),
      ),
    );
  }

  /// Our own message, pushed back to us before the send's response arrived.
  /// The server's copy now shows, so the optimistic one it replaces goes —
  /// the first one still sending with the same text. When the response
  /// arrives it finds nothing left to remove and merges on id, a no-op.
  List<ChatMessage> _withoutEchoOf(
    List<ChatMessage> pending,
    ChatMessage message,
  ) {
    if (message.authorId != _session?.currentUser.userId) return pending;
    // An encrypted message names the local id it was sent under; a plaintext
    // one can only be matched on its text.
    final echo =
        pending.where((m) => m.id == message.clientMessageId).firstOrNull ??
        pending
            .where(
              (m) =>
                  m.status == MessageStatus.sending &&
                  m.attachments.isEmpty &&
                  m.content == message.content,
            )
            .firstOrNull;
    return echo == null
        ? pending
        : pending.where((m) => m.id != echo.id).toList();
  }

  /// Another of the person's devices handed over messages of this channel, or
  /// news of deleted ones. What could not be read is looked up again in this
  /// device's cache, in place: a read from the server would drop a message
  /// still being sent, the older pages and the place in the list. The server
  /// lists every message already held, so nothing is fetched for them.
  ///
  /// A deletion needs nothing here: the server sends the tombstone, which
  /// replaces the message as it always does.
  void historyArrived() {
    if (_disposed) return;
    if (state.hasError) {
      // Never loaded: there is nothing to read in place.
      ref.invalidateSelf();
      return;
    }
    if (state.valueOrNull == null) return;
    if (_unread.isEmpty) {
      // Nothing waits for a key, but a copy shown may now be held.
      unawaited(_resync());
      return;
    }
    // One at a time, and once more if another call came meanwhile.
    if (_rereading) {
      _rereadAgain = true;
      return;
    }
    unawaited(_rereadUnread());
  }

  Future<void> _rereadUnread() async {
    final build = _build;
    _rereading = true;
    try {
      do {
        _rereadAgain = false;
        await _lookUpAgain();
      } while (_rereadAgain && !_disposed && build == _build);
    } on ApiException catch (e) {
      debugPrint('chat: could not look the unread messages up again: $e');
    } finally {
      if (build == _build) _rereading = false;
    }
  }

  Future<void> _lookUpAgain() async {
    final build = _build;
    final before = state.valueOrNull;
    if (before == null) return;
    final shown = {for (final m in before.messages) m.id};
    _unread.removeWhere((id, _) => !shown.contains(id));
    final since = _updates.mark();
    final decoded = await _decodeAll(_unread.values.toList());
    final latest = state.valueOrNull;
    if (_disposed || build != _build || latest == null) return;

    final held = {for (final m in latest.messages) m.id: m};
    final changed = <ChatMessage>[];
    for (final read in _asOf(since, decoded)) {
      final was = held[read.id];
      if (was == null || was.deleted) continue;
      final updates = _updates.merge(was.updates ?? [], read.updates ?? []);
      final readNow =
          was.security == MessageSecurity.undecryptable &&
          read.security != MessageSecurity.undecryptable;
      final sameUpdates = listEquals(
        [for (final u in updates) u.id],
        [for (final u in was.updates ?? <ChatUpdate>[]) u.id],
      );
      if (!readNow && sameUpdates) continue;
      changed.add((readNow ? read : was).copyWith(updates: updates));
    }
    if (changed.isEmpty) return;
    state = AsyncData(
      latest.copyWith(messages: mergeMessages(latest.messages, changed)),
    );
  }

  /// Re-reads the newest page and folds it into what we already have — after
  /// every (re)connect of the event stream, and as the fallback poll while it
  /// is down. Rereading rather than asking for "messages since X" is also how
  /// deletions that happened while disconnected arrive, since a deleted
  /// message comes back as a tombstone at its original position.
  Future<void> _resync() async {
    final session = _session;
    final current = state.valueOrNull;
    // Skip if a poll is still running or the last one left us in an error
    // state — the next tick tries again either way. Reading back in history,
    // the newest page would leave a gap: it is read on the way back instead.
    if (session == null || current == null || _polling || current.isDetached) {
      return;
    }
    _polling = true;
    try {
      final since = _updates.mark();
      final page = await session.textMessagesApi.history(
        session.token,
        channelId: arg.channelId,
        limit: _pageSize,
      );
      final decoded = await _decodeAll(page.messages);
      if (_disposed) return;
      final latest = state.valueOrNull;
      if (latest == null) return;
      state = AsyncData(
        latest.copyWith(
          messages: mergeMessages(latest.messages, _asOf(since, decoded)),
        ),
      );
    } on ApiException {
      // A re-read that fails is not worth surfacing: the timeline on screen is
      // still the last good one, and the stream or the next poll brings the
      // rest.
    } finally {
      _polling = false;
    }
  }

  /// Fetches the page before the oldest message held, for scrolling back
  /// through history. Does nothing once the channel's beginning is reached.
  Future<void> loadOlder() async {
    final session = _session;
    final current = state.valueOrNull;
    if (session == null ||
        current == null ||
        current.loadingOlder ||
        !current.hasOlder) {
      return;
    }

    state = AsyncData(current.copyWith(loadingOlder: true));
    try {
      final since = _updates.mark();
      final page = await session.textMessagesApi.history(
        session.token,
        channelId: arg.channelId,
        before: current.olderCursor,
        limit: _pageSize,
      );
      final decoded = await _decodeAll(page.messages);
      if (_disposed) return;
      final latest = state.valueOrNull ?? current;
      state = AsyncData(
        latest.copyWith(
          messages: mergeMessages(latest.messages, _asOf(since, decoded)),
          olderCursor: page.nextCursor,
          clearOlderCursor: page.nextCursor == null,
          loadingOlder: false,
        ),
      );
    } on ApiException {
      if (_disposed) return;
      final latest = state.valueOrNull ?? current;
      state = AsyncData(latest.copyWith(loadingOlder: false));
      rethrow;
    }
  }

  /// Fetches the page after the newest message held, on the way back to the
  /// present from a stretch of older history. Once it reaches the newest
  /// message the timeline follows the channel live again.
  Future<void> loadNewer() async {
    final session = _session;
    final current = state.valueOrNull;
    if (session == null ||
        current == null ||
        current.loadingNewer ||
        !current.isDetached) {
      return;
    }

    state = AsyncData(current.copyWith(loadingNewer: true));
    try {
      final since = _updates.mark();
      final page = await session.textMessagesApi.history(
        session.token,
        channelId: arg.channelId,
        after: current.newerCursor,
        limit: _pageSize,
      );
      final decoded = await _decodeAll(page.messages);
      if (_disposed) return;
      final latest = state.valueOrNull ?? current;
      state = AsyncData(
        latest.copyWith(
          messages: mergeMessages(latest.messages, _asOf(since, decoded)),
          newerCursor: page.newerCursor,
          clearNewerCursor: page.newerCursor == null,
          loadingNewer: false,
        ),
      );
      // Back at the present: whatever arrived meanwhile is read now.
      if (page.newerCursor == null) await _resync();
    } on ApiException {
      if (_disposed) return;
      final latest = state.valueOrNull ?? current;
      state = AsyncData(latest.copyWith(loadingNewer: false));
      rethrow;
    }
  }

  /// Leaves older history for the newest messages, read afresh.
  void jumpToPresent() {
    if (state.valueOrNull?.isDetached ?? false) ref.invalidateSelf();
  }

  /// Makes sure [messageId] is in the timeline, for opening the channel at
  /// it: it may be held already, a few pages back, or — on a server that
  /// can read around a message — further back still, in which case the
  /// timeline shows the stretch around it until the person reads back to the
  /// present. Answers whether the message is there now.
  Future<bool> jumpTo(String messageId) async {
    bool held() =>
        state.valueOrNull?.messages.any((m) => m.id == messageId) ?? false;

    // A few pages back is cheaper, and keeps the timeline whole.
    for (var page = 0; page < 3 && !held(); page++) {
      final current = state.valueOrNull;
      if (current == null || !current.hasOlder) break;
      try {
        await loadOlder();
      } on ApiException {
        break;
      }
    }
    if (held()) return true;

    final session = _session;
    if (session == null || _disposed) return false;
    final info = await ref.read(serverInfoProvider(arg.serverId).future);
    if (!(info?.capabilities.contains(historyAroundCapability) ?? false)) {
      return false;
    }

    try {
      final since = _updates.mark();
      final page = await session.textMessagesApi.history(
        session.token,
        channelId: arg.channelId,
        aroundMessageId: messageId,
        limit: _pageSize,
      );
      final decoded = await _decodeAll(page.messages);
      if (_disposed) return false;
      final latest = state.valueOrNull;
      state = AsyncData(
        ChatTimeline(
          messages: _asOf(since, decoded),
          // What was being sent stays; it is shown once back at the present.
          pending: latest?.pending ?? const [],
          olderCursor: page.nextCursor,
          newerCursor: page.newerCursor,
        ),
      );
      return held();
    } on ApiException {
      return false;
    }
  }

  // ── Sending ──────────────────────────────────────────────────────────────

  /// Posts a message, showing it immediately and replacing it with the
  /// server's copy — the real id and timestamp — once that comes back. A
  /// failure leaves it in the timeline as [MessageStatus.failed] rather than
  /// throwing away what the user typed.
  ///
  /// [files] go with it, encrypted and uploaded first; each shows its upload
  /// progress in the pending message. Files need end-to-end encryption, since
  /// their keys travel inside the message: without it they are refused.
  ///
  /// [replyTo] is the id of the message it answers, if any, and [mentions] the
  /// members [content] mentions (as it is, with nothing to trim).
  Future<void> send(
    String content, {
    List<ChatAttachment> files = const [],
    String? replyTo,
    List<MessageMention> mentions = const [],
  }) async {
    final session = _session;
    final current = state.valueOrNull;
    if (session == null || current == null) return;

    final text = content.trim();
    if (text.isEmpty && files.isEmpty) return;
    if (files.isNotEmpty && _groups == null) {
      throw const AttachmentRefused(
        'Files are end-to-end encrypted, and this device cannot encrypt here yet.',
      );
    }

    final optimistic = ChatMessage(
      id: 'local-${_uuid.v4()}',
      authorId: session.currentUser.userId,
      content: text,
      sentAt: DateTime.now().toUtc(),
      status: MessageStatus.sending,
      attachments: files,
      payloadType: files.isEmpty
          ? MessagePayload.textType
          : MessagePayload.filesType,
      // Without encryption there is nowhere to say it.
      replyTo: _groups == null ? null : replyTo,
      mentions: mentions,
    );
    state = AsyncData(
      current.copyWith(pending: [...current.pending, optimistic]),
    );

    await _deliver(optimistic);
  }

  /// Tries a failed message again, from the timeline rather than the composer.
  Future<void> retry(String localId) async {
    final current = state.valueOrNull;
    if (current == null) return;
    final message = current.pending
        .where((m) => m.id == localId && m.status == MessageStatus.failed)
        .firstOrNull;
    if (message == null) return;

    state = AsyncData(
      current.copyWith(
        pending: _replacePending(
          current.pending,
          message.copyWith(status: MessageStatus.sending),
        ),
      ),
    );
    await _deliver(message);
  }

  /// Drops a failed message. The message itself was never sent; files that
  /// were already uploaded for it are thrown away on the server too.
  void discard(String localId) {
    final current = state.valueOrNull;
    if (current == null) return;
    final message = current.pending.where((m) => m.id == localId).firstOrNull;
    final uploaded = [
      for (final a in message?.attachments ?? const <ChatAttachment>[])
        if (a.descriptor case final d?) ...[
          d.attachmentId,
          if (d.thumbnail case final t?) t.attachmentId,
        ],
    ];
    if (uploaded.isNotEmpty) {
      unawaited(
        ref.read(attachmentTransfersProvider(arg.serverId)).cancel(uploaded),
      );
    }
    state = AsyncData(
      current.copyWith(
        pending: current.pending.where((m) => m.id != localId).toList(),
      ),
    );
  }

  Future<void> _deliver(ChatMessage optimistic) async {
    final session = _session!;
    var sending = optimistic;
    try {
      final groups = _groups;
      if (optimistic.attachments.isNotEmpty) {
        sending = await _uploadAll(optimistic);
        final transfers = ref.read(attachmentTransfersProvider(arg.serverId));
        for (final file in sending.attachments) {
          if ((file.descriptor, file.localPath) case (final d?, final path?)) {
            transfers.rememberSent(d.attachmentId, path, file.extension);
          }
        }
      }
      final stored = groups == null
          ? await session.textMessagesApi.send(
              session.token,
              channelId: arg.channelId,
              content: optimistic.content ?? '',
            )
          : await _sendEncrypted(session, groups, sending);
      if (_disposed) return;
      final latest = state.valueOrNull;
      if (latest == null) return;
      // The optimistic copy goes and the server's takes its place, so an
      // event or re-read that already picked it up cannot leave it twice.
      state = AsyncData(
        latest.copyWith(
          messages: mergeMessages(latest.messages, [await _decode(stored)]),
          pending: latest.pending.where((m) => m.id != optimistic.id).toList(),
        ),
      );
    } on Exception {
      if (_disposed) return;
      final latest = state.valueOrNull;
      if (latest == null) return;
      // What was uploaded stays with the message, so a retry sends it
      // without uploading it again.
      final current =
          latest.pending.where((m) => m.id == optimistic.id).firstOrNull ??
          sending;
      state = AsyncData(
        latest.copyWith(
          pending: _replacePending(
            latest.pending,
            current.copyWith(status: MessageStatus.failed),
          ),
        ),
      );
      rethrow;
    }
  }

  /// Encrypts and uploads every file of [message] that is not up yet, showing
  /// each one's progress on the pending message, and returns the message with
  /// every file's descriptor in place.
  Future<ChatMessage> _uploadAll(ChatMessage message) async {
    final transfers = ref.read(attachmentTransfersProvider(arg.serverId));
    var current = message;

    void show(ChatMessage updated) {
      current = updated;
      final latest = state.valueOrNull;
      if (_disposed || latest == null) return;
      state = AsyncData(
        latest.copyWith(pending: _replacePending(latest.pending, updated)),
      );
    }

    for (var i = 0; i < current.attachments.length; i++) {
      if (current.attachments[i].descriptor != null) continue;
      var lastShown = -1.0;
      final descriptor = await transfers.upload(
        channelId: arg.channelId,
        file: current.attachments[i],
        onProgress: (progress) {
          // A redraw per percent, not per packet.
          if (progress - lastShown < 0.01 && progress < 1) return;
          lastShown = progress;
          show(
            current.copyWith(
              attachments: [
                for (var j = 0; j < current.attachments.length; j++)
                  j == i
                      ? current.attachments[j].copyWith(progress: progress)
                      : current.attachments[j],
              ],
            ),
          );
        },
      );
      show(
        current.copyWith(
          attachments: [
            for (var j = 0; j < current.attachments.length; j++)
              j == i
                  ? current.attachments[j].copyWith(
                      descriptor: descriptor,
                      progress: 1,
                    )
                  : current.attachments[j],
          ],
        ),
      );
    }
    return current;
  }

  // ── Deleting ─────────────────────────────────────────────────────────────

  /// Deletes the message with [messageId] and shows the tombstone the server
  /// answers with. Not optimistic: the server decides who may delete what, so
  /// the message stays as it is until it says yes. The `message.deleted`
  /// event that follows carries the same tombstone and merges on id.
  ///
  /// Throws the server's [ApiException] — `missing_permission` for somebody
  /// else's message without `manage_messages` — for the caller to show.
  Future<void> delete(String messageId) async {
    final session = _session;
    if (session == null) return;

    final tombstone = await session.textMessagesApi.delete(
      session.token,
      messageId: messageId,
    );
    if (_disposed) return;
    final latest = state.valueOrNull;
    if (latest == null) return;
    state = AsyncData(
      latest.copyWith(
        messages: mergeMessages(latest.messages, [await _decode(tombstone)]),
      ),
    );
  }

  // ── Editing and reacting ─────────────────────────────────────────────────

  /// Changes what this account's [message] says to [text], which mentions
  /// [mentions], at once; a failure changes it back and throws.
  Future<void> edit(
    ChatMessage message,
    String text, {
    List<MessageMention> mentions = const [],
  }) async {
    final body = text.trim();
    if (body == message.text) return;
    if (body.isEmpty && message.attachments.isEmpty) return;
    await _sendUpdate(
      MessagePayload.edit(
        message.id,
        body,
        clientMessageId: 'local-${_uuid.v4()}',
        mentions: mentions,
      ),
      ChatUpdateKind.edit,
      message,
    );
  }

  /// Reacts to [message] with [emoji], or takes the reaction back if this
  /// account already has. Shown at once; a failure undoes it and throws.
  Future<void> toggleReaction(ChatMessage message, String emoji) async {
    final session = _session;
    if (session == null || !_reacting.add((message.id, emoji))) return;
    try {
      final mine = [
        for (final reaction
            in _held(message.id)?.reactions ?? message.reactions)
          if (reaction.emoji == emoji)
            ...reaction.by(session.currentUser.userId),
      ];
      if (mine.isEmpty) {
        await _sendUpdate(
          MessagePayload.reaction(
            message.id,
            emoji,
            clientMessageId: 'local-${_uuid.v4()}',
          ),
          ChatUpdateKind.reaction,
          message,
        );
      } else {
        await _takeBack(session, message.id, mine);
      }
    } finally {
      _reacting.remove((message.id, emoji));
    }
  }

  ChatMessage? _held(String messageId) =>
      state.valueOrNull?.messages.where((m) => m.id == messageId).firstOrNull;

  Future<void> _takeBack(
    ServerSession session,
    String messageId,
    List<ChatUpdate> updates,
  ) async {
    final ids = {for (final u in updates) u.id};
    _setUpdates(messageId, (held) => held.where((u) => !ids.contains(u.id)));
    try {
      for (final update in updates) {
        await session.textMessagesApi.deleteUpdate(
          session.token,
          updateId: update.id,
        );
        _updates.remove(update.id);
        unawaited(_groups?.forget(arg.channelId, {update.id: null}));
      }
    } on Exception {
      _setUpdates(messageId, (held) => _updates.merge([...held], updates));
      rethrow;
    }
  }

  void _setUpdates(
    String messageId,
    Iterable<ChatUpdate> Function(List<ChatUpdate> held) change,
  ) {
    final current = state.valueOrNull;
    if (_disposed || current == null) return;
    state = AsyncData(
      current.copyWith(
        messages: [
          for (final m in current.messages)
            if (m.id == messageId)
              m.copyWith(updates: change(m.updates ?? const []).toList())
            else
              m,
        ],
      ),
    );
  }

  Future<void> _sendUpdate(
    MessagePayload unsigned,
    ChatUpdateKind kind,
    ChatMessage message,
  ) async {
    final session = _session;
    final groups = _groups;
    if (session == null || groups == null) return;

    // Last, whatever this device's clock says, or an edit made after another
    // would not show until the server had timed it.
    final now = DateTime.now().toUtc();
    final last = _held(message.id)?.updates?.lastOrNull?.sentAt;
    final local = ChatUpdate(
      id: unsigned.clientMessageId,
      messageId: message.id,
      authorId: session.currentUser.userId,
      sentAt: last != null && !now.isAfter(last)
          ? last.add(const Duration(milliseconds: 1))
          : now,
      kind: kind,
      body: unsigned.body,
      mentions: unsigned.mentions,
    );
    _updates.add(local);
    _updateMessage(message.id, [local]);

    try {
      final payload = kind == ChatUpdateKind.edit
          ? await _attested(groups, unsigned)
          : unsigned;
      final stored = await _postEncrypted(
        groups,
        payload,
        (ciphertext) => session.textMessagesApi.sendUpdate(
          session.token,
          messageId: message.id,
          update: ciphertext,
        ),
        (stored) => (
          id: stored.updateId,
          sentAt: stored.sentAtUtc,
          expiresAt: stored.expiresAtUtc,
        ),
      );
      if (_disposed) return;
      _updates.remove(local.id);
      final update = ChatUpdate.tryOpen(stored, payload);
      if (update != null) _updates.add(update);
      _updateMessage(message.id, [?update]);
    } on Exception {
      _updates.remove(local.id);
      _updateMessage(message.id, const []);
      rethrow;
    }
  }

  // ── Reporting ────────────────────────────────────────────────────────────

  /// Reports somebody else's encrypted message to the server's administrators.
  /// This reveals its text to the server: that is the point of a report, and
  /// the UI asks first. The author's attestation goes with it, so the server
  /// can check the text is what their device really wrote.
  ///
  /// [edit] reports what the message was edited to say, rather than what it
  /// first said.
  ///
  /// [revealFiles] sends the keys of the message's files too, so the
  /// administrators can open them: only where the server takes them
  /// ([reportsRevealFilesProvider]) and the member was told so.
  Future<void> report(
    ChatMessage message, {
    ChatUpdate? edit,
    String? reason,
    bool revealFiles = false,
  }) async {
    final session = _session;
    final attestation = edit == null ? message.attestation : edit.attestation;
    if (session == null || attestation == null) return;
    // The rule the author signed by ([MessagePayload.attestsFiles]): a message
    // of files that names none is attested as if it were text.
    final withFiles =
        edit == null &&
        message.payloadType == MessagePayload.filesType &&
        message.attachments.isNotEmpty;
    await session.textMessagesApi.report(
      session.token,
      messageId: message.id,
      updateId: edit?.id,
      body: edit?.body ?? message.content ?? '',
      clientMessageId: (edit?.clientMessageId ?? message.clientMessageId)!,
      clientSentAt: (edit?.clientSentAt ?? message.clientSentAt)!,
      type: edit != null
          ? MessagePayload.editType
          : message.payloadType ?? MessagePayload.textType,
      attestation: attestation,
      senderCertificate: edit == null
          ? message.senderCertificate
          : edit.senderCertificate,
      reason: reason,
      // The v2 attestation covers the files too, so they go with it.
      attachments: withFiles ? _payloadOf(message).attestedFiles : null,
      // An edit changes the text alone: the files are still the message's.
      revealedFiles: revealFiles ? revealedFilesOf(message) : const [],
    );
  }

  // ── Helpers ──────────────────────────────────────────────────────────────

  /// Encrypts [optimistic] in the channel's group and posts the ciphertext.
  Future<ChannelMessage> _sendEncrypted(
    ServerSession session,
    ChannelGroups groups,
    ChatMessage optimistic,
  ) async {
    final payload = await _attested(
      groups,
      _payloadOf(optimistic).withProfileKey(await _ownProfileKey()),
    );
    return _postEncrypted(
      groups,
      payload,
      (ciphertext) => session.textMessagesApi.sendEncrypted(
        session.token,
        channelId: arg.channelId,
        message: ciphertext,
        attachmentIds: [
          for (final file in payload.attestedFiles) file.attachmentId,
        ],
      ),
      (stored) => (
        id: stored.messageId,
        sentAt: stored.sentAtUtc,
        expiresAt: stored.expiresAtUtc,
      ),
    );
  }

  /// This person's profile key here, which every message carries so its
  /// readers can open their profile; null when there is none to give.
  Future<Uint8List?> _ownProfileKey() async {
    if (!ref.read(profilesSupportedProvider(arg.serverId))) return null;
    try {
      return await ref.read(ownProfileKeyProvider(arg.serverId).future);
    } on CryptoException catch (e) {
      debugPrint('chat: no profile key to send: $e');
      return null;
    }
  }

  /// [unsigned], attested, so a recipient can prove to administrators who
  /// wrote it — under the v2 context when there are files, which covers them too.
  Future<MessagePayload> _attested(
    ChannelGroups groups,
    MessagePayload unsigned,
  ) async {
    final canonical = unsigned.attestationBytes(arg.channelId);
    return unsigned.withAttestation(
      unsigned.attestsFiles
          ? await groups.engine.signMessageAttestationV2(canonical)
          : await groups.engine.signMessageAttestation(canonical),
    );
  }

  /// Encrypts [payload], has [post] send it, and keeps it in the cache under
  /// the id and time the server [named] it by. One refused as stale (the group
  /// moved on while it was being encrypted) is encrypted again once, in the
  /// group's new epoch.
  Future<T> _postEncrypted<T>(
    ChannelGroups groups,
    MessagePayload payload,
    Future<T> Function(Uint8List ciphertext) post,
    ({String id, DateTime sentAt, DateTime? expiresAt}) Function(T stored)
    named,
  ) async {
    final bytes = payload.encode();
    for (var attempt = 0; ; attempt++) {
      final ciphertext = await groups.encrypt(arg.channelId, bytes);
      try {
        final stored = await post(ciphertext);
        final (:id, :sentAt, :expiresAt) = named(stored);
        await groups.rememberSent(
          channelId: arg.channelId,
          messageId: id,
          sentAt: sentAt,
          ciphertext: ciphertext,
          expiresAt: expiresAt,
        );
        return stored;
      } on ApiException catch (e) {
        groups.abandon(ciphertext);
        if (e.code != 'stale_epoch' || attempt > 0) rethrow;
        await groups.catchUp(arg.channelId);
      }
    }
  }

  /// The payload [message] is sent as: its text alone, or its caption and its
  /// uploaded files. Built again the same way for a report, so the attested
  /// bytes match.
  MessagePayload _payloadOf(ChatMessage message) {
    final files = [for (final a in message.attachments) ?a.descriptor];
    return files.isEmpty
        ? MessagePayload.text(
            message.content ?? '',
            clientMessageId: message.id,
            replyTo: message.replyTo,
            mentions: message.mentions,
          )
        : MessagePayload.files(
            message.content ?? '',
            files,
            clientMessageId: message.id,
            replyTo: message.replyTo,
            mentions: message.mentions,
          );
  }

  /// [messages] as the timeline would show them, with their edits: for those
  /// found another way than paging (pins). Decrypting goes through the same
  /// ordering as the timeline's, so it never reads one out of turn.
  Future<List<ChatMessage>> describe(List<ChannelMessage> messages) =>
      _decodeAll(messages);

  /// The messages of a page, with their updates: a page is where those are
  /// read from.
  Future<List<ChatMessage>> _decodeAll(List<ChannelMessage> messages) async {
    final deleted = {
      for (final m in messages)
        if (m.deleted && m.encrypted) m.messageId: m.sentAtUtc,
    };
    if (deleted.isNotEmpty) unawaited(_groups?.forget(arg.channelId, deleted));
    final decoded = <ChatMessage>[];
    for (final m in messages) {
      final opened = [for (final u in m.updates) await _openUpdate(u)];
      final message = await _decode(m);
      // An edit or reaction not read yet keeps the message in [_unread] too.
      if (opened.contains(null) && !m.deleted) _unread[m.messageId] = m;
      decoded.add(message.copyWith(updates: [...opened.nonNulls]));
    }
    return decoded;
  }

  /// An edit or reaction, or null for one that does nothing here: not for this
  /// device to read, not from who the server says, not attested, or not meant
  /// for the message it is attached to.
  Future<ChatUpdate?> _openUpdate(MessageUpdate wire) async {
    final opened = await _groups?.decryptOrHeld(
      channelId: wire.channelId,
      messageId: wire.updateId,
      sentAt: wire.sentAtUtc,
      ciphertext: wire.ciphertext,
      epoch: wire.epoch,
      authorId: wire.authorId,
      senderDeviceId: wire.senderDeviceId,
      expiresAt: wire.expiresAtUtc,
    );
    final bytes = opened?.payload;
    final payload = bytes == null ? null : MessagePayload.tryDecode(bytes);
    return payload == null
        ? null
        : ChatUpdate.tryOpen(
            wire,
            payload,
            senderCertificate: opened?.senderCertificate,
          );
  }

  /// A message as the chat shows it: plaintext as it came, an encrypted one
  /// decrypted (or a placeholder when this device cannot), a tombstone as a
  /// tombstone.
  Future<ChatMessage> _decode(ChannelMessage m) async {
    if (!m.encrypted) {
      return ChatMessage(
        id: m.messageId,
        authorId: m.authorId,
        content: m.content,
        sentAt: m.sentAtUtc,
        deleted: m.deleted,
        security: MessageSecurity.plaintext,
      );
    }

    final ciphertext = m.ciphertext;
    final groups = _groups;
    MessagePayload? payload;
    var held = false;
    var wrongAuthor = false;
    var unproven = false;
    Uint8List? certificate;
    if (!m.deleted && ciphertext != null && groups != null) {
      final decrypted = await groups.decryptOrHeld(
        channelId: m.channelId,
        messageId: m.messageId,
        sentAt: m.sentAtUtc,
        ciphertext: ciphertext,
        epoch: m.epoch!,
        authorId: m.authorId,
        senderDeviceId: m.senderDeviceId,
        expiresAt: m.expiresAtUtc,
      );
      held = decrypted.held;
      wrongAuthor = decrypted.wrongAuthor;
      unproven = decrypted.unproven;
      certificate = decrypted.senderCertificate;
      final bytes = decrypted.payload;
      payload = bytes == null ? null : MessagePayload.tryDecode(bytes);
    }

    // Decrypted but of a kind this build cannot show: say so, rather than
    // calling it unreadable.
    final understood =
        payload != null &&
        (payload.type == MessagePayload.textType ||
            payload.type == MessagePayload.filesType);
    final readable = understood && !m.deleted;
    if (payload == null && !held && !wrongAuthor && !unproven && !m.deleted) {
      _unread[m.messageId] = m;
    } else {
      _unread.remove(m.messageId);
    }
    return ChatMessage(
      id: m.messageId,
      authorId: m.authorId,
      content: readable ? payload.body : null,
      sentAt: m.sentAtUtc,
      deleted: m.deleted,
      security: m.deleted || payload != null
          ? MessageSecurity.encrypted
          : held
          ? MessageSecurity.awaitingIdentity
          : wrongAuthor
          ? MessageSecurity.wrongAuthor
          : unproven
          ? MessageSecurity.unproven
          : MessageSecurity.undecryptable,
      unsupported: payload != null && !understood && !m.deleted,
      senderDeviceId: m.senderDeviceId,
      attestation: readable ? payload.attestation : null,
      senderCertificate: readable ? certificate : null,
      clientMessageId: payload?.clientMessageId,
      clientSentAt: readable ? payload.sentAt : null,
      payloadType: readable ? payload.type : null,
      replyTo: readable ? payload.targetMessageId : null,
      mentions: readable ? payload.mentions : const [],
      attachments: readable ? _attachmentsOf(payload, m.attachments) : const [],
      expiresAt: m.expiresAtUtc,
    );
  }

  /// The files a decrypted message describes, each paired with what the
  /// server stored for it. One the server does not list for this message is
  /// kept, marked unavailable, rather than fetched: the payload may only name
  /// files the message really carries.
  static List<ChatAttachment> _attachmentsOf(
    MessagePayload payload,
    List<MessageAttachmentRef> stored,
  ) {
    final byId = {
      for (final ref in stored) ref.attachmentId.toLowerCase(): ref,
    };
    return [
      for (final file in payload.files)
        ChatAttachment(
          name: file.name,
          size: file.size,
          mimeType: file.mimeType,
          descriptor: file,
          serverRef: byId[file.attachmentId.toLowerCase()],
        ),
    ];
  }

  static List<ChatMessage> _replacePending(
    List<ChatMessage> pending,
    ChatMessage replacement,
  ) => [
    for (final m in pending)
      if (m.id == replacement.id) replacement else m,
  ];
}
