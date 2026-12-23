import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/models/server_profile.dart';
import '../../../core/widgets/readable_width.dart';
import '../../members/controllers/own_username.dart';
import '../../members/controllers/reports_controller.dart';
import '../../members/screens/moderation_screen.dart';
import '../../members/screens/reports_screen.dart';
import '../../members/widgets/open_reports_badge.dart';
import '../../members/widgets/username_dialog.dart';
import '../../roles/controllers/roles_controller.dart';
import '../../roles/screens/roles_screen.dart';
import '../../security/widgets/encryption_settings_section.dart';
import '../../servers/controllers/server_permissions.dart';
import '../../servers/controllers/servers_controller.dart';
import '../../servers/widgets/server_actions.dart';
import '../widgets/settings_app_bar.dart';
import '../widgets/settings_section_label.dart';
import '../widgets/settings_shell.dart';

/// Server settings (`/servers/:serverId/settings`): what belongs to one
/// server on this device — its end-to-end encryption, and the ways out of it.
/// Opened from the server's name above its channel list and from the rail's
/// menu.
///
/// It needs no session, so it opens for a server that is down or signed out
/// too: the encryption section says what it can, and removing the server
/// from this device never waits on it.
///
/// On a wide window this is the [SettingsShell], opened at this server.
class ServerSettingsScreen extends ConsumerWidget {
  const ServerSettingsScreen({super.key, required this.serverId});

  final String serverId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (useSettingsSideNav(context)) {
      return SettingsShell(initial: SettingsDestination.server(serverId));
    }

    final server = ref
        .watch(serversControllerProvider)
        .where((s) => s.id == serverId)
        .firstOrNull;

    if (server == null) {
      // Left or removed — from here or anywhere else. Nothing is left to
      // show, so go back to where the person came from.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!context.mounted) return;
        if (context.canPop()) {
          context.pop();
        } else {
          context.go('/');
        }
      });
      return const Scaffold();
    }

    return Scaffold(
      appBar: settingsAppBar(context, title: Text(server.displayName)),
      body: ListView(
        padding: readablePadding(context),
        children: [ServerSettingsBody(server: server)],
      ),
    );
  }
}

/// What Server settings holds for one server — its address, your username
/// there, the ways to its roles and moderation, its encryption, and leaving it —
/// without the page around it, so the wide [SettingsShell] shows the same.
class ServerSettingsBody extends ConsumerWidget {
  const ServerSettingsBody({super.key, required this.server});

  final ServerProfile server;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          margin: EdgeInsets.zero,
          child: ListTile(
            leading: const Icon(Icons.dns_outlined),
            title: Text(server.displayName),
            subtitle: Text('${server.host}:${server.port}'),
          ),
        ),
        if (ref.watch(ownUsernameProvider(server.id)) != null) ...[
          const SizedBox(height: 16),
          const SettingsSectionLabel('Your account'),
          Card(
            margin: EdgeInsets.zero,
            child: UsernameTile(serverId: server.id),
          ),
        ],
        // Only for a server that offers role management and is signed in:
        // the catalogue is what the Roles page is built from.
        if (ref.watch(permissionCatalogueProvider(server.id)).valueOrNull !=
            null) ...[
          const SizedBox(height: 16),
          const SettingsSectionLabel('Members'),
          Card(
            margin: EdgeInsets.zero,
            child: ListTile(
              leading: const Icon(Icons.shield_outlined),
              title: const Text('Roles'),
              subtitle: const Text(
                'What members of this server may do, and who holds which role.',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.push(rolesRoute(server.id)),
            ),
          ),
          if (mayModerate(
            ref.watch(serverPermissionsProvider(server.id)).valueOrNull,
          )) ...[
            const SizedBox(height: 8),
            Card(
              margin: EdgeInsets.zero,
              child: ListTile(
                leading: const Icon(Icons.person_off_outlined),
                title: const Text('Removed members and invites'),
                subtitle: const Text(
                  'Who is kicked or banned, and the invites that let new '
                  'members in.',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.push(moderationRoute(server.id)),
              ),
            ),
          ],
          if (ref.watch(reportsSupportedProvider(server.id)) &&
              mayReviewReports(
                ref.watch(serverPermissionsProvider(server.id)).valueOrNull,
              )) ...[
            const SizedBox(height: 8),
            Card(
              margin: EdgeInsets.zero,
              child: ListTile(
                leading: const Icon(Icons.flag_outlined),
                title: const Text('Reported messages'),
                subtitle: const Text(
                  'Messages members reported to the administrators.',
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    OpenReportsBadge(serverId: server.id, showFlag: false),
                    const Icon(Icons.chevron_right),
                  ],
                ),
                onTap: () => context.push(reportsRoute(server.id)),
              ),
            ),
          ],
        ],
        const SizedBox(height: 16),
        const SettingsSectionLabel('Encryption'),
        EncryptionSettingsSection(
          serverId: server.id,
          serverName: server.displayName,
        ),
        const SizedBox(height: 16),
        const SettingsSectionLabel('Leave this server'),
        _ExitCard(server: server),
      ],
    );
  }
}

class _ExitCard extends ConsumerWidget {
  const _ExitCard({required this.server});

  final ServerProfile server;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      margin: EdgeInsets.zero,
      child: Column(
        children: [
          ListTile(
            leading: Icon(Icons.logout, color: scheme.error),
            title: Text('Leave server', style: TextStyle(color: scheme.error)),
            subtitle: const Text(
              'Leave for good, keeping or erasing your account there.',
            ),
            onTap: () =>
                runServerAction(context, ref, server, ServerAction.leave),
          ),
          const Divider(height: 1),
          ListTile(
            leading: const Icon(Icons.remove_circle_outline),
            title: const Text('Remove server…'),
            subtitle: const Text(
              'This device forgets it, or all of yours do. Your account stays '
              'on the server.',
            ),
            onTap: () =>
                runServerAction(context, ref, server, ServerAction.remove),
          ),
        ],
      ),
    );
  }
}
