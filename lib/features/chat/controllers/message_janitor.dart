import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/crypto/crypto_engine.dart';
import '../../../core/theme/theme_controller.dart';
import '../../security/controllers/channel_groups.dart';

/// How long this device keeps the messages it has read, on every server: null
/// for as long as they last, or a number of days. Whatever is older is erased
/// for good — the server's copy is ciphertext this device cannot open again.
final keepMessagesProvider = NotifierProvider<KeepMessagesController, int?>(
  KeepMessagesController.new,
);

class KeepMessagesController extends Notifier<int?> {
  /// The choices Settings offers, in days.
  static const choices = [30, 90, 365];

  @override
  int? build() => ref.read(appPrefsProvider).keepMessagesDays;

  Future<void> set(int? days) async {
    state = days;
    await ref.read(appPrefsProvider).setKeepMessagesDays(days);
  }
}

/// Erases, on one server, the messages whose time is up in a channel whose
/// messages disappear, and, when the person chose so, those older than they
/// keep. At once, and then every [MessageJanitor.interval]. The chat already
/// hides a message whose time is up; this takes it off the device, its search
/// entry with it.
final messageJanitorProvider = Provider.family<void, String>((ref, serverId) {
  final groups = ref.watch(channelGroupsProvider(serverId)).valueOrNull;
  if (groups == null) return;
  final janitor = MessageJanitor(
    groups.engine,
    () => ref.read(keepMessagesProvider),
  );
  ref.listen(keepMessagesProvider, (_, _) => unawaited(janitor.run()));
  ref.onDispose(janitor.dispose);
  unawaited(janitor.run());
});

class MessageJanitor {
  /// [_keepDays] says, each round, how many days messages are kept.
  MessageJanitor(this._engine, this._keepDays) {
    _timer = Timer.periodic(interval, (_) => unawaited(run()));
  }

  /// How often a round runs.
  static const interval = Duration(minutes: 1);

  final CryptoEngine _engine;
  final int? Function() _keepDays;
  late final Timer _timer;
  Future<void>? _running;

  /// One round; rounds that overlap share one.
  Future<void> run() => _running ??= _run().whenComplete(() => _running = null);

  Future<void> _run() async {
    final now = DateTime.now();
    try {
      await _engine.forgetExpiredMessages(now);
      if (_keepDays() case final days?) {
        await _engine.forgetMessagesSentBefore(
          now.subtract(Duration(days: days)),
        );
      }
    } on CryptoException catch (e) {
      debugPrint('message janitor: $e');
    }
  }

  void dispose() => _timer.cancel();
}
