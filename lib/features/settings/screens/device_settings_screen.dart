import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/models/server_profile.dart';
import '../../../core/theme/theme_controller.dart';
import '../../../core/widgets/readable_width.dart';
import '../../identity/controllers/identity_controller.dart';
import '../../identity/controllers/vault_sync.dart';
import '../../servers/controllers/servers_controller.dart';
import '../../servers/widgets/server_actions.dart';
import '../../voice/widgets/voice_settings_section.dart';
import '../widgets/background_settings_section.dart';
import '../widgets/chat_settings_section.dart';
import '../widgets/device_settings_sections.dart';
import '../widgets/settings_app_bar.dart';
import '../widgets/settings_section_label.dart';
import '../widgets/settings_shell.dart';

/// Settings for this device (`/settings`), opened from the button beside
/// the person's name: the theme, the main view's layout, chat, voice and
/// video, what happens in the background, the way to Identity & devices, and
/// the servers this device is in.
///
/// What belongs to one server — its encryption, and leaving it — is that
/// server's own settings page (`ServerSettingsScreen`).
///
/// On a wide window this is the [SettingsShell] instead: the same sections,
/// one at a time, beside a navigation pane that also reaches Identity &
/// devices and every server's settings.
class DeviceSettingsScreen extends ConsumerWidget {
  const DeviceSettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (useSettingsSideNav(context)) {
      return const SettingsShell(initial: SettingsDestination.appearance);
    }

    final servers = ref.watch(serversControllerProvider);
    return Scaffold(
      appBar: settingsAppBar(context, title: const Text('Settings')),
      body: ListView(
        padding: readablePadding(context),
        children: [
          const SettingsSectionLabel('Theme'),
          const ThemeSettingsSection(),
          const SizedBox(height: 16),
          const SettingsSectionLabel('Layout'),
          const LayoutSettingsSection(),
          const SizedBox(height: 16),
          const SettingsSectionLabel('Chat'),
          const ChatSettingsSection(),
          const SizedBox(height: 16),
          const SettingsSectionLabel('Voice & video'),
          const VoiceSettingsSection(),
          const BackgroundSettingsSection(),
          const SizedBox(height: 16),
          const SettingsSectionLabel('Identity & devices'),
          const _IdentityLink(),
          const SizedBox(height: 16),
          const SettingsSectionLabel('Servers on this device'),
          Card(
            margin: EdgeInsets.zero,
            child: Column(
              children: [
                for (final server in servers) _ServerRow(server: server),
                if (servers.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child: Text('No servers connected yet.'),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The way into Identity & devices, which has a page of its own: it belongs
/// to the person, not to this device or to a server.
class _IdentityLink extends ConsumerWidget {
  const _IdentityLink();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final installId = ref.watch(installIdProvider).valueOrNull;
    final others = ref
        .watch(vaultProvider)
        .devices
        .values
        .where((d) => d.installId != installId)
        .length;
    final name = deviceName(ref.watch(appPrefsProvider));
    return Card(
      margin: EdgeInsets.zero,
      child: ListTile(
        leading: const Icon(Icons.devices_outlined),
        title: const Text('Identity & devices'),
        subtitle: Text(
          others > 0
              ? '$name and $others other ${others == 1 ? 'device' : 'devices'}'
              : name,
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => context.push('/settings/identity'),
      ),
    );
  }
}

/// One server this device is in: opens its settings, and its menu leaves
/// it or removes it from this device.
class _ServerRow extends ConsumerWidget {
  const _ServerRow({required this.server});

  final ServerProfile server;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ListTile(
      title: Text(server.displayName),
      subtitle: Text('${server.host}:${server.port}'),
      onTap: () => context.push(serverSettingsRoute(server.id)),
      trailing: PopupMenuButton<ServerAction>(
        tooltip: 'Leave or remove',
        icon: const Icon(Icons.more_vert, size: 20),
        itemBuilder: (context) =>
            serverActionItems(context, includeSettings: false),
        onSelected: (action) => runServerAction(context, ref, server, action),
      ),
    );
  }
}
