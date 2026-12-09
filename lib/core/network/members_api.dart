/// The app's view of `raindrop.v1.MemberService` (RaindropProto's
/// `members.proto`). The protocol's message is called `Member`; the `Summary`
/// suffix here keeps it distinct from the UI model in
/// `features/members/models/member.dart`, the same split `ChannelSummary`
/// and `Channel` already use.
library;

import 'dart:typed_data';

import 'package:protobuf/well_known_types/google/protobuf/timestamp.pb.dart';

import 'grpc/protocol.dart' as pb;
import 'grpc/wire.dart';
import 'raindrop_channel.dart';

/// The names for a member's presence. On the wire it is the enum
/// `raindrop.v1.Presence`; a value added on a newer server than this build
/// reads as `unknown`, which is why [MemberSummary.presence] stays a string
/// until the feature layer resolves it.
abstract final class PresenceStatusNames {
  static const online = 'online';
  static const offline = 'offline';
}

class MemberSummary {
  const MemberSummary({
    required this.userId,
    required this.username,
    required this.presence,
    this.profileUpdatedAtUtc,
  });

  /// The UUID this member is known by on this server — the same id messages
  /// carry, and how a client tells which row is the signed-in account.
  final String userId;

  final String username;

  /// Where they are right now, as a [PresenceStatusNames] value.
  ///
  /// Deliberately not called "status": a user's `state` elsewhere in this API
  /// is their membership lifecycle (`active`, `left_preserved`, `erased`),
  /// which is a different question.
  final String presence;

  /// When they last set their profile; null when they have none (or the
  /// server keeps no profiles).
  final DateTime? profileUpdatedAtUtc;

  factory MemberSummary.fromProto(pb.Member m) => MemberSummary(
    userId: m.userId,
    username: m.username,
    presence: Wire.presence(m.presence),
    profileUpdatedAtUtc: Wire.optionalTime(
      m.hasProfileUpdatedAt(),
      m.profileUpdatedAt,
    ),
  );
}

/// The capability a server advertises when it keeps members' profiles.
const profilesCapability = 'members.profiles.v1';

/// One member's profile as the server keeps it: sealed under their profile
/// key, which only reaches others inside their encrypted messages.
class SealedProfile {
  const SealedProfile({
    required this.userId,
    required this.sealed,
    required this.updatedAtUtc,
  });

  final String userId;
  final Uint8List sealed;
  final DateTime updatedAtUtc;
}

/// How a member was removed: for a while, or until somebody lifts it.
enum RemovalKind { kick, ban }

/// A kick or a ban in force (`raindrop.v1.Ban`).
class Ban {
  const Ban({
    required this.userId,
    required this.kind,
    required this.removedAtUtc,
    this.username,
    this.untilUtc,
    this.reason,
    this.removedBy,
  });

  final String userId;
  final String? username;
  final RemovalKind kind;

  /// When a kick ends; null for a ban.
  final DateTime? untilUtc;

  /// Why, for moderators. Never shown to the member removed.
  final String? reason;

  /// Who removed them; null when it was the server's owner, from the console
  /// or the dashboard.
  final String? removedBy;
  final DateTime removedAtUtc;

  factory Ban.fromProto(pb.Ban m) => Ban(
    userId: m.userId,
    username: m.hasUsername() ? m.username : null,
    kind: m.kind == pb.RemovalKind.REMOVAL_KIND_KICK
        ? RemovalKind.kick
        : RemovalKind.ban,
    untilUtc: Wire.optionalTime(m.hasUntil(), m.until),
    reason: m.hasReason() ? m.reason : null,
    removedBy: m.hasRemovedBy() ? m.removedBy : null,
    removedAtUtc: Wire.time(m.removedAt),
  );
}

/// An invite (`raindrop.v1.Invite`). The code is not part of it: only the
/// member who made it ever saw it ([CreatedInvite]).
class Invite {
  const Invite({
    required this.inviteId,
    required this.createdAtUtc,
    required this.uses,
    this.createdBy,
    this.expiresAtUtc,
    this.maxUses,
  });

  final String inviteId;
  final String? createdBy;
  final DateTime createdAtUtc;

  /// Null: it does not expire.
  final DateTime? expiresAtUtc;

  /// Null: any number of people may join with it.
  final int? maxUses;
  final int uses;

  factory Invite.fromProto(pb.Invite m) => Invite(
    inviteId: m.inviteId,
    createdBy: m.hasCreatedBy() ? m.createdBy : null,
    createdAtUtc: Wire.time(m.createdAt),
    expiresAtUtc: Wire.optionalTime(m.hasExpiresAt(), m.expiresAt),
    maxUses: m.hasMaxUses() ? m.maxUses : null,
    uses: m.uses,
  );
}

/// A new invite and its code — shown once, never sent again.
typedef CreatedInvite = ({String code, Invite invite});

/// `raindrop.v1.MemberService`. One instance per connected server, built on
/// that server's [RaindropChannel].
class MembersApi {
  MembersApi(this._channel)
    : _members = pb.MemberServiceClient(_channel.channel);

  final RaindropChannel _channel;
  final pb.MemberServiceClient _members;

  /// Every active member of the server. Members who have left are not
  /// included, whether their data was preserved or erased.
  ///
  /// The server already orders these by presence and then by username; the
  /// roster sorts again for itself rather than depending on that.
  Future<List<MemberSummary>> list(String token) async {
    final response = await _channel.call(
      (o) => _members.listMembers(pb.ListMembersRequest(), options: o),
      token: token,
    );
    return [for (final m in response.members) MemberSummary.fromProto(m)];
  }

  /// Removes [userId] from the server: a kick until [until] (needs
  /// `kick_members`) or a ban (needs `ban_members`; no [until]). Their
  /// sessions end at once. [reason] is for moderators only.
  Future<Ban> remove(
    String token, {
    required String userId,
    required RemovalKind kind,
    DateTime? until,
    String? reason,
  }) async {
    final response = await _channel.call(
      (o) => _members.removeMember(
        pb.RemoveMemberRequest(
          userId: userId,
          kind: kind == RemovalKind.kick
              ? pb.RemovalKind.REMOVAL_KIND_KICK
              : pb.RemovalKind.REMOVAL_KIND_BAN,
          until: until == null ? null : Timestamp.fromDateTime(until.toUtc()),
          reason: reason == null || reason.trim().isEmpty
              ? null
              : reason.trim(),
        ),
        options: o,
      ),
      token: token,
    );
    return Ban.fromProto(response.ban);
  }

  /// Lifts [userId]'s kick or ban; false when there was none.
  Future<bool> unban(String token, String userId) async => (await _channel.call(
    (o) =>
        _members.unbanMember(pb.UnbanMemberRequest(userId: userId), options: o),
    token: token,
  )).changed;

  /// Every kick and ban in force, newest first.
  Future<List<Ban>> bans(String token) async {
    final response = await _channel.call(
      (o) => _members.listBans(pb.ListBansRequest(), options: o),
      token: token,
    );
    return [for (final b in response.bans) Ban.fromProto(b)];
  }

  /// Makes an invite: for at most [maxUses] people, until [expiresAt]; either
  /// left out means no limit.
  Future<CreatedInvite> createInvite(
    String token, {
    int? maxUses,
    DateTime? expiresAt,
  }) async {
    final response = await _channel.call(
      (o) => _members.createInvite(
        pb.CreateInviteRequest(
          maxUses: maxUses,
          expiresAt: expiresAt == null
              ? null
              : Timestamp.fromDateTime(expiresAt.toUtc()),
        ),
        options: o,
      ),
      token: token,
    );
    return (code: response.code, invite: Invite.fromProto(response.invite));
  }

  /// Every invite that still works, newest first.
  Future<List<Invite>> invites(String token) async {
    final response = await _channel.call(
      (o) => _members.listInvites(pb.ListInvitesRequest(), options: o),
      token: token,
    );
    return [for (final i in response.invites) Invite.fromProto(i)];
  }

  /// The most profiles [profiles] asks for at once; the server refuses more.
  static const profilesPerRequest = 12;

  /// Stores the caller's sealed profile, or removes it when [sealed] is
  /// empty. Returns when it was stored; null when it was removed.
  Future<DateTime?> setProfile(String token, Uint8List sealed) async {
    final response = await _channel.call(
      (o) => _members.setProfile(
        pb.SetProfileRequest(sealedProfile: sealed),
        options: o,
      ),
      token: token,
    );
    return Wire.optionalTime(response.hasUpdatedAt(), response.updatedAt);
  }

  /// The sealed profiles of those of [userIds] who have one, asked for
  /// [profilesPerRequest] at a time.
  Future<List<SealedProfile>> profiles(
    String token,
    Iterable<String> userIds,
  ) async {
    final ids = userIds.toSet().toList();
    final result = <SealedProfile>[];
    for (var i = 0; i < ids.length; i += profilesPerRequest) {
      final batch = ids.skip(i).take(profilesPerRequest);
      final response = await _channel.call(
        (o) => _members.getProfiles(
          pb.GetProfilesRequest(userIds: batch),
          options: o,
        ),
        token: token,
      );
      for (final p in response.profiles) {
        result.add(
          SealedProfile(
            userId: p.userId,
            sealed: Uint8List.fromList(p.sealedProfile),
            updatedAtUtc: Wire.time(p.updatedAt),
          ),
        );
      }
    }
    return result;
  }

  /// Withdraws an invite; false when it no longer worked anyway.
  Future<bool> revokeInvite(String token, String inviteId) async =>
      (await _channel.call(
        (o) => _members.revokeInvite(
          pb.RevokeInviteRequest(inviteId: inviteId),
          options: o,
        ),
        token: token,
      )).changed;
}
