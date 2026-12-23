import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/theme_controller.dart';
import '../models/member_media.dart';

/// Per-member volume, local mute, hidden camera and share volume, for every
/// member on every
/// server this client has adjusted, keyed by [memberMediaKey]. Only members who
/// differ from the default are stored, so the map does not grow a row per
/// member anybody has ever been in a call with.
///
/// None of it reaches the server, and nobody is told. The person's other
/// devices have the same (`VaultFollower`).
final memberAudioProvider =
    NotifierProvider<MemberMediaController, Map<String, MemberMedia>>(
      MemberMediaController.new,
    );

class MemberMediaController extends Notifier<Map<String, MemberMedia>> {
  @override
  Map<String, MemberMedia> build() => {
    for (final entry in ref.read(appPrefsProvider).memberAudioJson.entries)
      if (entry.value is Map)
        entry.key: MemberMedia.fromJson(
          Map<String, dynamic>.from(entry.value as Map),
        ),
  };

  MemberMedia of(String serverId, String userId) =>
      state[memberMediaKey(serverId, userId)] ?? const MemberMedia();

  void setVolume(String serverId, String userId, double volume) =>
      _set(serverId, userId, of(serverId, userId).copyWith(volume: volume));

  void setMuted(String serverId, String userId, bool muted) =>
      _set(serverId, userId, of(serverId, userId).copyWith(muted: muted));

  void setVideoHidden(String serverId, String userId, bool hidden) => _set(
    serverId,
    userId,
    of(serverId, userId).copyWith(videoHidden: hidden),
  );

  void setScreenVolume(String serverId, String userId, double volume) => _set(
    serverId,
    userId,
    of(serverId, userId).copyWith(screenVolume: volume),
  );

  void _set(String serverId, String userId, MemberMedia media) =>
      replace(memberMediaKey(serverId, userId), media);

  /// Sets everything about the member with [key] ([memberMediaKey]).
  void replace(String key, MemberMedia media) {
    state = {
      for (final entry in state.entries)
        if (entry.key != key) entry.key: entry.value,
      if (!media.isDefault) key: media,
    };
    ref.read(appPrefsProvider).setMemberAudioJson({
      for (final entry in state.entries) entry.key: entry.value.toJson(),
    });
  }
}
