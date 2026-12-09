import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/network/event_stream.dart';
import '../../../core/network/text_messages_api.dart';
import '../../../core/theme/theme_controller.dart';
import '../../servers/controllers/server_events.dart';
import '../../servers/controllers/session_controller.dart';
import 'chat_controller.dart';

/// Whether the others are told when the person is writing: this device's
/// choice, kept in `AppPrefs`.
final sendTypingProvider = NotifierProvider<SendTypingController, bool>(
  SendTypingController.new,
);

class SendTypingController extends Notifier<bool> {
  @override
  bool build() => ref.read(appPrefsProvider).sendTyping;

  void set(bool send) {
    state = send;
    unawaited(ref.read(appPrefsProvider).setSendTyping(send));
  }
}

/// Who is writing in a channel right now, the first to start first: the ids of
/// everybody heard of in the last few seconds, less those whose message has
/// arrived.
final typingProvider = NotifierProvider.autoDispose
    .family<TypingController, List<String>, ChatScope>(TypingController.new);

class TypingController
    extends AutoDisposeFamilyNotifier<List<String>, ChatScope> {
  /// How long somebody is taken to be writing after being heard of: a little
  /// longer than [TypingNotifier.interval], so one late event does not make
  /// them flicker.
  static const shownFor = Duration(seconds: 6);

  final _expiry = <String, Timer>{};

  @override
  List<String> build(ChatScope arg) {
    _forgetAll();
    ref.onDispose(_forgetAll);

    final events = ref.watch(serverEventsProvider(arg.serverId))?.events;
    final subscription = events?.listen(onEvent);
    ref.onDispose(() => unawaited(subscription?.cancel()));
    return const [];
  }

  void onEvent(ServerEvent event) {
    if (event.channelId != arg.channelId) return;
    switch (event.type) {
      case ServerEventTypes.typing:
        final userId = event.userId!;
        _expiry.remove(userId)?.cancel();
        _expiry[userId] = Timer(shownFor, () => _stopped(userId));
        if (!state.contains(userId)) state = [...state, userId];
      case ServerEventTypes.messageCreated:
        _stopped(event.proto.messageCreated.authorId);
    }
  }

  void _stopped(String userId) {
    _expiry.remove(userId)?.cancel();
    if (state.contains(userId)) {
      state = [
        for (final id in state)
          if (id != userId) id,
      ];
    }
  }

  void _forgetAll() {
    for (final timer in _expiry.values) {
      timer.cancel();
    }
    _expiry.clear();
  }
}

/// Tells a server that the person is writing, for as long as they are.
final typingNotifierProvider = Provider.family<TypingNotifier, String>((
  ref,
  serverId,
) {
  return TypingNotifier((channelId) async {
    if (!ref.read(sendTypingProvider)) return;
    final info = ref.read(serverInfoProvider(serverId)).valueOrNull;
    if (!(info?.capabilities.contains(typingCapability) ?? false)) return;
    final session = ref.read(serverSessionProvider(serverId)).valueOrNull;
    await session?.textMessagesApi.notifyTyping(
      session.token,
      channelId: channelId,
    );
  });
});

class TypingNotifier {
  TypingNotifier(this._notify, {this._now = DateTime.now});

  /// How often it is worth saying again.
  static const interval = Duration(seconds: 4);

  final Future<void> Function(String channelId) _notify;
  final DateTime Function() _now;

  ({String channelId, DateTime at})? _last;

  /// The person wrote something in [channelId].
  void typed(String channelId) {
    final last = _last;
    final now = _now();
    if (last != null &&
        last.channelId == channelId &&
        now.difference(last.at) < interval) {
      return;
    }
    _last = (channelId: channelId, at: now);
    unawaited(_quietly(channelId));
  }

  /// What was being written is sent: the next thing is something new.
  void sent() => _last = null;

  Future<void> _quietly(String channelId) async {
    try {
      await _notify(channelId);
    } on ApiException {
      // Nobody is told, and nobody minds.
    }
  }
}

/// "Alice and Bob are typing", or null for nobody.
String? typingText(List<String> names) => switch (names) {
  [] => null,
  [final one] => '$one is typing…',
  [final one, final two] => '$one and $two are typing…',
  [final one, final two, final three] => '$one, $two and $three are typing…',
  _ => 'Several people are typing…',
};
