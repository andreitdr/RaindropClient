import '../../../core/storage/app_prefs.dart';

/// When this device last rotated its keys in a channel's group, and how many
/// messages it has sent there since.
class KeyRotationState {
  const KeyRotationState({required this.rotatedAt, required this.sent});

  final DateTime rotatedAt;
  final int sent;
}

/// When a device moves its own keys in a channel's group on (a commit with
/// `selfUpdate`), so that somebody who once copied them stops reading new
/// messages: after [every] or [everyMessages] sent there, whichever comes
/// first, and never more often than [atMostEvery].
///
/// Only a device that sends rotates, and only after a message it sent, so an
/// idle device makes no commits. The limits are what keep it cheap: every
/// rotation is a commit every member processes, and a device further behind
/// than the server's commit log (1000 commits) has to rejoin and misses the
/// messages in between. At most one rotation a day per sending device and
/// channel keeps a busy channel far inside that.
abstract final class KeyRotation {
  static const every = Duration(days: 7);
  static const everyMessages = 500;
  static const atMostEvery = Duration(days: 1);

  /// What to record after one more message sent at [now], and whether to
  /// rotate now. The first message counts from [now]: joining the group gave
  /// this device fresh keys already. A [before] in the future (the clock was
  /// put back) starts the count again from [now].
  static ({KeyRotationState state, bool rotate}) afterSend(
    KeyRotationState? before,
    DateTime now,
  ) {
    if (before == null || before.rotatedAt.isAfter(now)) {
      return (state: KeyRotationState(rotatedAt: now, sent: 1), rotate: false);
    }
    final sent = before.sent + 1;
    final since = now.difference(before.rotatedAt);
    return (
      state: KeyRotationState(rotatedAt: before.rotatedAt, sent: sent),
      rotate: since >= atMostEvery && (since >= every || sent >= everyMessages),
    );
  }
}

/// Where each channel's [KeyRotationState] is kept between runs.
abstract interface class KeyRotationLog {
  Future<KeyRotationState?> read(String channelId);
  Future<void> write(String channelId, KeyRotationState state);
}

/// A [KeyRotationLog] in [AppPrefs], per server. Nothing secret: a time and a
/// count.
class PrefsKeyRotationLog implements KeyRotationLog {
  PrefsKeyRotationLog(this._prefs, this._serverId);

  final AppPrefs _prefs;
  final String _serverId;

  String _key(String channelId) => '$_serverId/$channelId';

  @override
  Future<KeyRotationState?> read(String channelId) async {
    final entry = _prefs.keyRotations[_key(channelId)];
    return entry == null
        ? null
        : KeyRotationState(rotatedAt: entry.rotatedAt, sent: entry.sent);
  }

  @override
  Future<void> write(String channelId, KeyRotationState state) =>
      _prefs.setKeyRotation(_key(channelId), state.rotatedAt, state.sent);
}
