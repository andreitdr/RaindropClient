import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/network/channels_api.dart';
import '../../../core/network/members_api.dart';
import '../../../core/network/roles_api.dart';
import '../../../core/widgets/adaptive.dart';
import '../../../core/widgets/readable_width.dart';
import '../../servers/controllers/server_permissions.dart';
import '../../servers/controllers/session_controller.dart';
import '../../servers/controllers/user_lookup.dart';
import '../../settings/widgets/settings_app_bar.dart';
import '../../settings/widgets/settings_section_label.dart';

/// The route of one server's removed members and invites.
String moderationRoute(String serverId) => '/servers/$serverId/moderation';

/// The kicks and bans in force on a server, read by a member who may kick or
/// ban. Null when they may not (the section is not shown), or not signed in.
final bansProvider = FutureProvider.autoDispose.family<List<Ban>?, String>((
  ref,
  serverId,
) async {
  final mine = await ref.watch(serverPermissionsProvider(serverId).future);
  if (mine == null ||
      !(mine.can(ChannelPermissionNames.kickMembers) ||
          mine.can(ChannelPermissionNames.banMembers))) {
    return null;
  }
  final session = await ref.watch(serverSessionProvider(serverId).future);
  if (session == null) return null;
  return session.membersApi.bans(session.token);
});

/// The invites that still work on a server, read by a member who may make
/// them. Null when they may not, or not signed in.
final invitesProvider = FutureProvider.autoDispose
    .family<List<Invite>?, String>((ref, serverId) async {
      final mine = await ref.watch(serverPermissionsProvider(serverId).future);
      if (mine == null || !mine.can(ChannelPermissionNames.createInvites)) {
        return null;
      }
      final session = await ref.watch(serverSessionProvider(serverId).future);
      if (session == null) return null;
      return session.membersApi.invites(session.token);
    });

/// Whether a member holding [mine] may see [ModerationScreen] at all.
bool mayModerate(MyRoles? mine) =>
    mine != null &&
    (mine.can(ChannelPermissionNames.kickMembers) ||
        mine.can(ChannelPermissionNames.banMembers) ||
        mine.can(ChannelPermissionNames.createInvites));

/// One server's removed members and invites (`/servers/:serverId/moderation`).
/// Kicks and bans are made from a member's sheet in the member list; here
/// they are listed and lifted. Invites are made and withdrawn here: on a
/// server whose registration is invite-only, nobody new joins without one.
class ModerationScreen extends ConsumerStatefulWidget {
  const ModerationScreen({super.key, required this.serverId});

  final String serverId;

  @override
  ConsumerState<ModerationScreen> createState() => _ModerationScreenState();
}

class _ModerationScreenState extends ConsumerState<ModerationScreen> {
  /// The invite made a moment ago, whose code is shown this once.
  CreatedInvite? _created;
  String? _error;
  bool _busy = false;

  String get _serverId => widget.serverId;

  @override
  Widget build(BuildContext context) {
    final bans = ref.watch(bansProvider(_serverId));
    final invites = ref.watch(invitesProvider(_serverId));
    final info = ref.watch(serverInfoProvider(_serverId)).valueOrNull;

    return Scaffold(
      appBar: settingsAppBar(
        context,
        title: const Text('Removed members and invites'),
      ),
      body: ListView(
        padding: readablePadding(context),
        children: [
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          if (bans.valueOrNull != null || bans.isLoading) ...[
            const SettingsSectionLabel('Kicked and banned'),
            _bans(bans),
            const SizedBox(height: 16),
          ],
          if (invites.valueOrNull != null || invites.isLoading) ...[
            const SettingsSectionLabel('Invites'),
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                info?.needsInvite ?? false
                    ? 'Nobody new joins this server without an invite. '
                          'Members who left come back without one.'
                    : 'Anyone who can reach this server may join it; an '
                          'invite only records who brought whom.',
              ),
            ),
            if (_created case final created?) _createdCard(created),
            _invites(invites),
          ],
        ],
      ),
    );
  }

  Widget _bans(AsyncValue<List<Ban>?> bans) => Card(
    margin: EdgeInsets.zero,
    child: switch (bans) {
      AsyncData(value: final list?) when list.isEmpty => const ListTile(
        title: Text('Nobody is kicked or banned.'),
      ),
      AsyncData(value: final list?) => Column(
        children: [for (final ban in list) _banTile(ban)],
      ),
      AsyncError(:final error) => ListTile(
        title: Text('The list could not be read: $error'),
      ),
      _ => const Padding(
        padding: EdgeInsets.all(16),
        child: Center(child: AdaptiveActivityIndicator()),
      ),
    },
  );

  Widget _banTile(Ban ban) {
    final name =
        ban.username ??
        ref
            .watch(
              userLookupProvider((serverId: _serverId, userId: ban.userId)),
            )
            .valueOrNull
            ?.username ??
        'Somebody who left';
    final lasts = ban.untilUtc == null
        ? 'Banned until lifted'
        : 'Kicked until ${_when(ban.untilUtc!)}';
    return ListTile(
      leading: Icon(ban.kind == RemovalKind.ban ? Icons.block : Icons.timer),
      title: Text(name),
      subtitle: Text(ban.reason == null ? lasts : '$lasts · ${ban.reason}'),
      trailing: TextButton(
        onPressed: _busy ? null : () => _unban(ban, name),
        child: const Text('Let back in'),
      ),
    );
  }

  Widget _invites(AsyncValue<List<Invite>?> invites) => Card(
    margin: EdgeInsets.zero,
    child: Column(
      children: [
        ListTile(
          leading: const Icon(Icons.person_add_alt),
          title: const Text('Make an invite'),
          subtitle: const Text('For any number of people, for a week'),
          onTap: _busy ? null : _createInvite,
        ),
        ...switch (invites) {
          AsyncData(value: final list?) => [
            for (final invite in list) ...[
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.confirmation_number_outlined),
                title: Text('Made ${_when(invite.createdAtUtc)}'),
                subtitle: Text(_describe(invite)),
                trailing: TextButton(
                  onPressed: _busy ? null : () => _revoke(invite),
                  child: const Text('Withdraw'),
                ),
              ),
            ],
          ],
          AsyncError(:final error) => [
            ListTile(title: Text('The invites could not be read: $error')),
          ],
          _ => const [
            Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: AdaptiveActivityIndicator()),
            ),
          ],
        },
      ],
    ),
  );

  Widget _createdCard(CreatedInvite created) => Card(
    margin: const EdgeInsets.only(bottom: 12),
    child: ListTile(
      leading: const Icon(Icons.key),
      title: SelectableText(
        created.code,
        style: const TextStyle(fontFamily: 'monospace', fontSize: 18),
      ),
      subtitle: const Text(
        'Give this to the person joining. It is shown only now.',
      ),
      trailing: IconButton(
        tooltip: 'Copy',
        icon: const Icon(Icons.copy),
        onPressed: () => Clipboard.setData(ClipboardData(text: created.code)),
      ),
    ),
  );

  static String _when(DateTime utc) =>
      DateFormat.yMMMd().add_jm().format(utc.toLocal());

  static String _describe(Invite invite) {
    final uses = invite.maxUses == null
        ? '${invite.uses} joined'
        : '${invite.uses} of ${invite.maxUses} joined';
    final until = invite.expiresAtUtc == null
        ? 'until withdrawn'
        : 'until ${_when(invite.expiresAtUtc!)}';
    return '$uses · works $until';
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
      ref
        ..invalidate(bansProvider(_serverId))
        ..invalidate(invitesProvider(_serverId));
    }
  }

  Future<void> _unban(Ban ban, String name) async {
    final confirmed = await showAdaptiveConfirm(
      context,
      title: 'Let $name back in?',
      message: 'They can sign in again straight away.',
      confirmLabel: 'Let back in',
    );
    if (!confirmed) return;
    await _run(() async {
      final session = await ref.read(serverSessionProvider(_serverId).future);
      if (session == null) return;
      await session.membersApi.unban(session.token, ban.userId);
    });
  }

  Future<void> _createInvite() => _run(() async {
    final session = await ref.read(serverSessionProvider(_serverId).future);
    if (session == null) return;
    final created = await session.membersApi.createInvite(
      session.token,
      expiresAt: DateTime.now().add(const Duration(days: 7)),
    );
    if (mounted) setState(() => _created = created);
  });

  Future<void> _revoke(Invite invite) => _run(() async {
    final session = await ref.read(serverSessionProvider(_serverId).future);
    if (session == null) return;
    await session.membersApi.revokeInvite(session.token, invite.inviteId);
    if (_created?.invite.inviteId == invite.inviteId && mounted) {
      setState(() => _created = null);
    }
  });
}
