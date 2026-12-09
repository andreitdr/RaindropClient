import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/network/event_stream.dart';
import '../../../core/network/text_messages_api.dart';
import '../../servers/controllers/live_sync.dart';
import '../../servers/controllers/session_controller.dart';
import 'chat_controller.dart';

/// Whether messages can be pinned on this server (`messages.pins.v1`).
final pinsSupportedProvider = Provider.family<bool, String>(
  (ref, serverId) =>
      ref
          .watch(serverInfoProvider(serverId))
          .valueOrNull
          ?.capabilities
          .contains(pinsCapability) ??
      false,
);

/// A channel's pinned messages, most recently pinned first, as the server
/// gives them: still encrypted. The pins panel decrypts them; the timeline
/// needs only which ones are pinned ([pinnedIdsProvider]).
final pinsProvider = AsyncNotifierProvider.autoDispose
    .family<PinsController, List<PinnedMessage>, ChatScope>(PinsController.new);

/// The ids of a channel's pinned messages.
final pinnedIdsProvider = Provider.autoDispose.family<Set<String>, ChatScope>(
  (ref, scope) => {
    for (final p
        in ref.watch(pinsProvider(scope)).valueOrNull ??
            const <PinnedMessage>[])
      p.pin.messageId,
  },
);

class PinsController
    extends AutoDisposeFamilyAsyncNotifier<List<PinnedMessage>, ChatScope> {
  ServerSession? _session;

  @override
  Future<List<PinnedMessage>> build(ChatScope arg) async {
    final session = await ref.watch(serverSessionProvider(arg.serverId).future);
    _session = session;
    if (session == null || !ref.watch(pinsSupportedProvider(arg.serverId))) {
      return const [];
    }
    LiveSync(
      ref,
      serverId: arg.serverId,
      onEvent: (event) {
        // A pin, an unpin, or a pinned message deleted: the server says so
        // with the whole list; the messages come with a re-read.
        if (event.type == ServerEventTypes.pinsUpdated &&
            event.channelId == arg.channelId) {
          _reread();
        }
      },
      resync: _reread,
    );
    return _read(session);
  }

  /// Pins a message. Needs `manage_messages`; `too_many_pins` past 50.
  Future<void> pin(String messageId) async {
    final session = _requireSession();
    await session.textMessagesApi.pin(session.token, messageId: messageId);
    await _reread();
  }

  Future<void> unpin(String messageId) async {
    final session = _requireSession();
    await session.textMessagesApi.unpin(session.token, messageId: messageId);
    final current = state.valueOrNull;
    if (current != null) {
      state = AsyncData([
        for (final p in current)
          if (p.pin.messageId != messageId) p,
      ]);
    }
  }

  ServerSession _requireSession() =>
      _session ?? (throw StateError('Not signed in to this server.'));

  Future<List<PinnedMessage>> _read(ServerSession session) =>
      session.textMessagesApi.pins(session.token, channelId: arg.channelId);

  Future<void> _reread() async {
    final session = _session;
    if (session == null) return;
    try {
      state = AsyncData(await _read(session));
    } on ApiException {
      // Keep what is showing; the next event or reconnect tries again.
    }
  }
}
