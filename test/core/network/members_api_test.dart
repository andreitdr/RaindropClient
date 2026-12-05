import 'package:flutter_test/flutter_test.dart';
import 'package:protobuf/well_known_types/google/protobuf/timestamp.pb.dart';
import 'package:raindrop_client/core/network/grpc/protocol.dart' as pb;
import 'package:raindrop_client/core/network/members_api.dart';
import 'package:raindrop_client/core/network/users_api.dart';

void main() {
  final at = DateTime.utc(2026, 12, 5, 12);

  test('a kick reads its end, a ban has none', () {
    final kick = Ban.fromProto(
      pb.Ban(
        userId: 'u1',
        username: 'alice',
        kind: pb.RemovalKind.REMOVAL_KIND_KICK,
        until: Timestamp.fromDateTime(at.add(const Duration(hours: 1))),
        reason: 'cool off',
        removedBy: 'm1',
        removedAt: Timestamp.fromDateTime(at),
      ),
    );
    expect(kick.kind, RemovalKind.kick);
    expect(kick.untilUtc, at.add(const Duration(hours: 1)));
    expect(kick.reason, 'cool off');
    expect(kick.removedBy, 'm1');

    final ban = Ban.fromProto(
      pb.Ban(
        userId: 'u2',
        kind: pb.RemovalKind.REMOVAL_KIND_BAN,
        removedAt: Timestamp.fromDateTime(at),
      ),
    );
    expect(ban.kind, RemovalKind.ban);
    expect(ban.untilUtc, isNull);
    expect(ban.username, isNull);
    expect(ban.removedBy, isNull);
  });

  test('an invite without limits says so with nulls', () {
    final open = Invite.fromProto(
      pb.Invite(inviteId: 'i1', createdAt: Timestamp.fromDateTime(at), uses: 3),
    );
    expect(open.maxUses, isNull);
    expect(open.expiresAtUtc, isNull);
    expect(open.uses, 3);

    final limited = Invite.fromProto(
      pb.Invite(
        inviteId: 'i2',
        createdAt: Timestamp.fromDateTime(at),
        maxUses: 5,
        expiresAt: Timestamp.fromDateTime(at.add(const Duration(days: 7))),
      ),
    );
    expect(limited.maxUses, 5);
    expect(limited.expiresAtUtc, at.add(const Duration(days: 7)));
  });

  test('a server that does not say how it registers is open', () {
    final older = ServerInfo.fromProto(
      pb.GetServerInfoResponse(protocolVersion: '2'),
    );
    expect(older.registration, ServerInfo.registrationOpen);
    expect(older.needsInvite, isFalse);

    final invite = ServerInfo.fromProto(
      pb.GetServerInfoResponse(protocolVersion: '2', registration: 'invite'),
    );
    expect(invite.needsInvite, isTrue);
  });
}
