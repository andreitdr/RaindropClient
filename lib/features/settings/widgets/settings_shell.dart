import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/server_profile.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/readable_width.dart';
import '../../identity/widgets/identity_settings_section.dart';
import '../../servers/controllers/servers_controller.dart';
import '../../voice/widgets/voice_settings_section.dart';
import '../screens/server_settings_screen.dart';
import 'background_settings_section.dart';
import 'chat_settings_section.dart';
import 'device_settings_sections.dart';
import 'settings_app_bar.dart';

/// The narrowest window that gets the settings' navigation pane: Material's
/// expanded width class. Below it a settings page is one list, as on a phone.
const double kSettingsSideNavMinWidth = 840;

/// The width of the settings' navigation pane.
const double kSettingsNavWidth = 240;

/// Whether settings show as [SettingsShell] — a navigation pane beside one
/// section at a time — rather than as one long list. By width rather than
/// by platform, like the main view: every desktop window but a narrow one,
/// and a tablet held sideways.
bool useSettingsSideNav(BuildContext context) =>
    MediaQuery.sizeOf(context).width >= kSettingsSideNavMinWidth;

/// One entry of the settings' navigation pane.
@immutable
class SettingsDestination {
  const SettingsDestination._(this.id);

  /// One server's settings ([ServerSettingsBody]).
  factory SettingsDestination.server(String serverId) =>
      SettingsDestination._('$_serverPrefix$serverId');

  static const _serverPrefix = 'server:';

  static const appearance = SettingsDestination._('appearance');
  static const layout = SettingsDestination._('layout');
  static const chat = SettingsDestination._('chat');
  static const voice = SettingsDestination._('voice');
  static const identity = SettingsDestination._('identity');

  /// This device's own sections, in the order the pane lists them.
  static const device = [appearance, layout, chat, voice];

  final String id;

  /// The server this is the settings of, or null for anything else.
  String? get serverId =>
      id.startsWith(_serverPrefix) ? id.substring(_serverPrefix.length) : null;

  @override
  bool operator ==(Object other) =>
      other is SettingsDestination && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

/// Settings on a wide window: a navigation pane on the left — this device's
/// sections, Identity & devices, and every server on this device — and the
/// chosen one on the right, in the same readable column the narrow pages use.
///
/// `/settings`, `/settings/identity` and `/servers/:serverId/settings` all
/// show it, each opened at their own [initial] entry. Moving between entries
/// is not navigation: the back button still returns to wherever settings were
/// opened from, and what the entries open (the theme editor, roles,
/// moderation, …) is pushed over it as before.
class SettingsShell extends ConsumerStatefulWidget {
  const SettingsShell({super.key, required this.initial});

  final SettingsDestination initial;

  @override
  ConsumerState<SettingsShell> createState() => _SettingsShellState();
}

class _SettingsShellState extends ConsumerState<SettingsShell> {
  late SettingsDestination _selected = widget.initial;

  void _select(SettingsDestination destination) =>
      setState(() => _selected = destination);

  @override
  Widget build(BuildContext context) {
    final servers = ref.watch(serversControllerProvider);
    // A server left or removed — here or anywhere else — has nothing left
    // to show; this device's first section takes its place.
    final serverId = _selected.serverId;
    final server = serverId == null
        ? null
        : servers.where((s) => s.id == serverId).firstOrNull;
    final selected = serverId != null && server == null
        ? SettingsDestination.appearance
        : _selected;

    return Scaffold(
      appBar: settingsAppBar(context, title: const Text('Settings')),
      body: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: kSettingsNavWidth,
            child: _SettingsNav(
              selected: selected,
              servers: servers,
              onSelected: _select,
            ),
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) => ListView(
                // Keyed by the entry, so another one starts at its top and
                // with its own controls' state rather than the last one's.
                key: ValueKey(selected.id),
                padding: readablePaddingFor(constraints.maxWidth)
                    .copyWith(top: 24, bottom: 32),
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 0, 4, 16),
                    child: Text(
                      server?.displayName ?? _titleOf(selected),
                      style: Theme.of(context).textTheme.headlineSmall,
                    ),
                  ),
                  _content(selected, server),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _content(SettingsDestination selected, ServerProfile? server) {
    if (server != null) return ServerSettingsBody(server: server);
    return switch (selected) {
      SettingsDestination.layout => const LayoutSettingsSection(),
      SettingsDestination.chat => const ChatSettingsSection(),
      SettingsDestination.voice => const Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [VoiceSettingsSection(), BackgroundSettingsSection()],
      ),
      SettingsDestination.identity => const IdentitySettingsSection(),
      _ => const ThemeSettingsSection(),
    };
  }
}

String _titleOf(SettingsDestination destination) => switch (destination) {
  SettingsDestination.layout => 'Layout',
  SettingsDestination.chat => 'Chat',
  SettingsDestination.voice => 'Voice & video',
  SettingsDestination.identity => 'Identity & devices',
  _ => 'Appearance',
};

IconData _iconOf(SettingsDestination destination) => switch (destination) {
  SettingsDestination.layout => Icons.dashboard_customize_outlined,
  SettingsDestination.chat => Icons.chat_bubble_outline,
  SettingsDestination.voice => Icons.headset_mic_outlined,
  SettingsDestination.identity => Icons.devices_outlined,
  _ => Icons.palette_outlined,
};

/// The navigation pane: grouped entries on the sidebar's colour, the way the
/// main view's channel list sits beside the chat.
class _SettingsNav extends StatelessWidget {
  const _SettingsNav({
    required this.selected,
    required this.servers,
    required this.onSelected,
  });

  final SettingsDestination selected;
  final List<ServerProfile> servers;
  final ValueChanged<SettingsDestination> onSelected;

  @override
  Widget build(BuildContext context) {
    Widget entry(
      SettingsDestination destination,
      IconData icon,
      String label,
    ) => _NavEntry(
      icon: icon,
      label: label,
      selected: destination == selected,
      onTap: () => onSelected(destination),
    );

    // Material rather than a coloured box: the entries' highlight and ink
    // are drawn on the nearest Material, which a box would cover.
    return Material(
      color: context.surfaces.sidebar,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(8, 8, 8, 16),
        children: [
          const _NavHeading('This device'),
          for (final destination in SettingsDestination.device)
            entry(destination, _iconOf(destination), _titleOf(destination)),
          const _NavHeading('You'),
          entry(
            SettingsDestination.identity,
            _iconOf(SettingsDestination.identity),
            _titleOf(SettingsDestination.identity),
          ),
          const _NavHeading('Servers'),
          for (final server in servers)
            entry(
              SettingsDestination.server(server.id),
              Icons.dns_outlined,
              server.displayName,
            ),
          if (servers.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Text(
                'No servers connected yet.',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _NavHeading extends StatelessWidget {
  const _NavHeading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 16, 12, 6),
      child: Text(
        text.toUpperCase(),
        style: theme.textTheme.labelSmall?.copyWith(
          fontWeight: FontWeight.w700,
          letterSpacing: 0.6,
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

class _NavEntry extends StatelessWidget {
  const _NavEntry({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: ListTile(
        dense: true,
        selected: selected,
        selectedColor: scheme.onSurface,
        selectedTileColor: scheme.primary.withValues(alpha: 0.14),
        iconColor: scheme.onSurfaceVariant,
        textColor: scheme.onSurfaceVariant,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        contentPadding: const EdgeInsets.symmetric(horizontal: 12),
        minLeadingWidth: 20,
        horizontalTitleGap: 12,
        leading: Icon(icon, size: 20),
        title: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
        onTap: onTap,
      ),
    );
  }
}
