import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/network/channels_api.dart';
import '../../../core/network/members_api.dart';
import '../../../core/widgets/adaptive.dart';
import '../../servers/controllers/server_permissions.dart';
import '../../servers/controllers/session_controller.dart';

/// How long a kick lasts, as offered: the server refuses anything longer than
/// its owner allows (30 days unless they changed it).
const kickLengths = <(String, Duration)>[
  ('1 hour', Duration(hours: 1)),
  ('1 day', Duration(days: 1)),
  ('7 days', Duration(days: 7)),
];

/// Asks how long to remove [username] for; null when the person cancels.
Future<Duration?> askKickLength(BuildContext context, String username) =>
    showDialog<Duration>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text('Remove $username for how long?'),
        children: [
          for (final (label, length) in kickLengths)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, length),
              child: Text(label),
            ),
        ],
      ),
    );

/// Asks whether to ban [username] until a moderator lifts it.
Future<bool> confirmBan(BuildContext context, String username) =>
    showAdaptiveConfirm(
      context,
      title: 'Ban $username?',
      message:
          'They are signed out at once, leave every channel, and cannot come '
          'back until a moderator lifts the ban. Their account and messages '
          'stay.',
      confirmLabel: 'Ban',
      destructive: true,
    );

/// Kick and Ban for one member, shown in their sheet from the member list to
/// a caller holding `kick_members` or `ban_members`. The server has the last
/// word — it refuses removing an owner, or somebody who holds a permission
/// the caller does not — and its refusal is shown as it comes.
class MemberRemovalActions extends ConsumerStatefulWidget {
  const MemberRemovalActions({
    super.key,
    required this.serverId,
    required this.userId,
    required this.username,
  });

  final String serverId;
  final String userId;
  final String username;

  @override
  ConsumerState<MemberRemovalActions> createState() =>
      _MemberRemovalActionsState();
}

class _MemberRemovalActionsState extends ConsumerState<MemberRemovalActions> {
  bool _busy = false;
  String? _error;

  @override
  Widget build(BuildContext context) {
    final mine = ref
        .watch(serverPermissionsProvider(widget.serverId))
        .valueOrNull;
    final me = ref
        .watch(serverSessionProvider(widget.serverId))
        .valueOrNull
        ?.currentUser
        .userId;
    final mayKick = mine?.can(ChannelPermissionNames.kickMembers) ?? false;
    final mayBan = mine?.can(ChannelPermissionNames.banMembers) ?? false;
    if ((!mayKick && !mayBan) || me == widget.userId) {
      return const SizedBox.shrink();
    }

    final error = Theme.of(context).colorScheme.error;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Divider(),
          Wrap(
            spacing: 8,
            children: [
              if (mayKick)
                OutlinedButton.icon(
                  icon: const Icon(Icons.timer_off_outlined),
                  label: const Text('Kick…'),
                  onPressed: _busy ? null : _kick,
                ),
              if (mayBan)
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(foregroundColor: error),
                  icon: const Icon(Icons.block),
                  label: const Text('Ban…'),
                  onPressed: _busy ? null : _ban,
                ),
            ],
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_error!, style: TextStyle(color: error)),
            ),
        ],
      ),
    );
  }

  Future<void> _kick() async {
    final length = await askKickLength(context, widget.username);
    if (length == null || !mounted) return;
    await _remove(RemovalKind.kick, until: DateTime.now().add(length));
  }

  Future<void> _ban() async {
    final confirmed = await confirmBan(context, widget.username);
    if (!confirmed || !mounted) return;
    await _remove(RemovalKind.ban);
  }

  Future<void> _remove(RemovalKind kind, {DateTime? until}) async {
    final session = await ref.read(
      serverSessionProvider(widget.serverId).future,
    );
    if (session == null || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await session.membersApi.remove(
        session.token,
        userId: widget.userId,
        kind: kind,
        until: until,
      );
      if (mounted) Navigator.of(context).maybePop();
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}
