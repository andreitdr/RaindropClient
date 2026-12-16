import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/crypto/crypto_engine.dart';
import '../../../core/crypto/identity_crypto.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/network/event_stream.dart';
import '../../../core/network/members_api.dart';
import '../../../core/storage/secure_store.dart';
import '../../identity/controllers/identity_controller.dart';
import '../../security/controllers/channel_groups.dart';
import '../../security/controllers/device_setup_controller.dart';
import '../../servers/controllers/live_sync.dart';
import '../../servers/controllers/session_controller.dart';
import '../models/member_profile.dart';

/// Whether the server keeps members' profiles (`members.profiles.v1`).
final profilesSupportedProvider = Provider.family<bool, String>(
  (ref, serverId) =>
      ref
          .watch(serverInfoProvider(serverId))
          .valueOrNull
          ?.capabilities
          .contains(profilesCapability) ??
      false,
);

/// This person's profile key on a server: derived from their root secret and
/// the server's pinned identity key, so every device of theirs has the same
/// one. Null without an identity or a pin. It goes into every message they
/// send, and that is how others open their profile.
final ownProfileKeyProvider = FutureProvider.family<Uint8List?, String>((
  ref,
  serverId,
) async {
  // Followed, because replacing the identity changes the key.
  final identity = await ref.watch(identityProvider.future);
  final serverKey = await const SecureStore().pinnedIdentityKey(serverId);
  if (identity == null || serverKey == null) return null;
  return IdentityCrypto.profileKey(identity.root, serverKey);
});

/// The profiles this device can open on a server, by member id: its own,
/// and those of the members a message from whom it has read. Everybody else
/// shows their initial.
final profilesProvider =
    NotifierProvider.family<
      ProfilesController,
      Map<String, MemberProfile>,
      String
    >(ProfilesController.new);

/// One member's profile, or null when there is none to show.
final memberProfileProvider =
    Provider.family<MemberProfile?, ({String serverId, String userId})>(
      (ref, member) => ref.watch(
        profilesProvider(member.serverId).select((all) => all[member.userId]),
      ),
    );

class ProfilesController
    extends FamilyNotifier<Map<String, MemberProfile>, String> {
  ServerSession? _session;
  StreamSubscription<String>? _learned;

  /// When each member's profile was set, as far as this device has fetched
  /// it, so a re-read fetches only what changed.
  final _fetched = <String, DateTime>{};

  @override
  Map<String, MemberProfile> build(String serverId) {
    _fetched.clear();
    _session = null;
    unawaited(_learned?.cancel());
    _learned = null;
    ref.onDispose(() => unawaited(_learned?.cancel()));

    final session = ref.watch(serverSessionProvider(serverId)).valueOrNull;
    if (session == null || !ref.watch(profilesSupportedProvider(serverId))) {
      return const {};
    }
    _session = session;

    LiveSync(
      ref,
      serverId: serverId,
      onEvent: (event) {
        if (event.type != ServerEventTypes.memberProfile) return;
        final changed = event.proto.memberProfile;
        if (!changed.hasUpdatedAt()) {
          _forget(changed.userId);
        } else {
          unawaited(_fetch([changed.userId]));
        }
      },
      resync: _readAll,
    );

    // A message from somebody new carried their key: their profile opens now.
    ref.listen(channelGroupsProvider(serverId), (_, next) {
      unawaited(_learned?.cancel());
      _learned = next.valueOrNull?.profileKeysLearned.listen(
        (userId) => unawaited(_fetch([userId], force: true)),
      );
    }, fireImmediately: true);

    unawaited(_readAll());
    return const {};
  }

  String get _self => _session!.currentUser.userId;

  /// Every member whose profile this device can open and has not fetched as
  /// it now is.
  Future<void> _readAll() async {
    final session = _session;
    if (session == null) return;
    try {
      final roster = await session.membersApi.list(session.token);
      final wanted = <String>[];
      for (final member in roster) {
        final updated = member.profileUpdatedAtUtc;
        if (updated == null) {
          _forget(member.userId);
        } else if (_fetched[member.userId] != updated &&
            await _keyOf(member.userId) != null) {
          wanted.add(member.userId);
        }
      }
      await _fetch(wanted);
    } on ApiException catch (e) {
      debugPrint('profiles: could not read the roster: $e');
    }
  }

  /// Fetches and opens [userIds]' profiles; [force] even when this device has
  /// fetched them as they now are (a new key may open what did not before).
  Future<void> _fetch(List<String> userIds, {bool force = false}) async {
    final session = _session;
    if (session == null || userIds.isEmpty) return;
    try {
      final sealed = await session.membersApi.profiles(session.token, userIds);
      final opened = {...state};
      for (final id in userIds) {
        if (!sealed.any((p) => p.userId == id)) {
          opened.remove(id);
          _fetched.remove(id);
        }
      }
      for (final profile in sealed) {
        if (!force && _fetched[profile.userId] == profile.updatedAtUtc) {
          continue;
        }
        final key = await _keyOf(profile.userId);
        if (key == null) continue;
        try {
          final content = MemberProfile.tryDecode(
            await IdentityCrypto.openProfile(
              key: key,
              userId: profile.userId,
              blob: profile.sealed,
            ),
          );
          if (content == null) continue;
          opened[profile.userId] = content;
          _fetched[profile.userId] = profile.updatedAtUtc;
        } on CryptoException {
          // Sealed under a key this device does not have (yet): shown as
          // their initial until a message brings the right one.
          opened.remove(profile.userId);
        }
      }
      if (session == _session) state = opened;
    } on ApiException catch (e) {
      debugPrint('profiles: could not fetch $userIds: $e');
    }
  }

  void _forget(String userId) {
    _fetched.remove(userId);
    if (!state.containsKey(userId)) return;
    state = {...state}..remove(userId);
  }

  Future<Uint8List?> _keyOf(String userId) async {
    if (userId == _self) {
      return ref.read(ownProfileKeyProvider(arg).future);
    }
    try {
      final engine = await ref.read(cryptoEngineProvider(arg).future);
      return await engine.profileKey(userId);
    } on CryptoException catch (e) {
      debugPrint('profiles: no key for $userId: $e');
      return null;
    }
  }

  /// Saves this person's profile on the server, sealed; an empty one removes
  /// it. Everybody who has read a message from them sees it change.
  Future<void> setOwn(MemberProfile profile) async {
    final session = _session;
    if (session == null) throw StateError('Not connected to this server.');
    final self = _self;
    if (profile.isEmpty) {
      await session.membersApi.setProfile(session.token, Uint8List(0));
      _forget(self);
      return;
    }
    final key = await ref.read(ownProfileKeyProvider(arg).future);
    if (key == null) {
      throw StateError('This device has no identity to seal a profile with.');
    }
    final sealed = await IdentityCrypto.sealProfile(
      key: key,
      userId: self,
      plaintext: profile.encode(),
    );
    final at = await session.membersApi.setProfile(session.token, sealed);
    if (at != null) _fetched[self] = at;
    state = {...state, self: profile};
  }
}
