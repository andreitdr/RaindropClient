import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/layout/layout_config.dart';
import '../../../core/layout/layout_controller.dart';
import '../../../core/layout/layout_scope.dart';
import '../../../core/widgets/rail_button.dart';
import '../../channels/controllers/channels_controller.dart';
import '../../channels/controllers/selected_channel_controller.dart';
import '../../channels/models/channel.dart';
import '../../chat/controllers/pins.dart';
import '../../chat/widgets/pins_panel.dart';
import '../../search/widgets/message_search_panel.dart';
import '../../voice/widgets/voice_controls.dart';
import 'main_layout_ids.dart';

/// The channel list's width as it ships: wide enough for a username of 25
/// characters, on its own row in the user panel, to show whole.
const kChannelsDefaultWidth = 300.0;

/// The main view as it ships — and as it looked before it could be changed.
const mainDefaultLayout = LayoutConfig(
  panes: [
    PaneLayout(id: MainPanes.servers, width: 76),
    PaneLayout(id: MainPanes.channels, width: kChannelsDefaultWidth),
    PaneLayout(id: MainPanes.content),
    PaneLayout(id: MainPanes.members, width: 240),
  ],
  slots: {
    // Settings sit beside the person's name: they are this device's, not a
    // server's. A server's own settings open from its name.
    MainSlots.railFooter: [MainButtons.addServer],
    // Not the speaker button, though it is in the registry for anybody who
    // wants it here: at this pane's width a fourth button leaves no room for
    // the name beside it. On a phone it rides in the call bar instead, which
    // is where it is wanted anyway — see VoiceSelfControls.
    MainSlots.userPanel: [
      MainButtons.mute,
      MainButtons.deafen,
      MainButtons.camera,
      MainButtons.settings,
    ],
    MainSlots.topBar: [
      MainButtons.search,
      MainButtons.pins,
      MainButtons.members,
    ],
  },
);

/// What the main view's layout may and may not do.
///
/// - The rail, the channel list and the chat can move but not be hidden: they
///   are how servers, channels and messages are reached. Only the member list
///   can go.
/// - A button dropped anywhere on a pane joins that pane's toolbar; the
///   member list has none, so it takes no buttons.
/// - The rail keeps its width (its server icons are a fixed size); the
///   channel list resizes between 220 and 440, the member list between 180
///   and 400; the chat takes what is left.
/// - Settings must stay in at least one slot: the layout editor is behind it.
const mainLayoutRules = LayoutRules(
  defaults: mainDefaultLayout,
  panes: {
    MainPanes.servers: PaneRule(required: true, slot: MainSlots.railFooter),
    MainPanes.channels: PaneRule(
      required: true,
      slot: MainSlots.userPanel,
      minWidth: 220,
      maxWidth: 440,
    ),
    MainPanes.content: PaneRule(
      required: true,
      fill: true,
      slot: MainSlots.topBar,
    ),
    MainPanes.members: PaneRule(minWidth: 180, maxWidth: 400),
  },
  requiredButtons: {MainButtons.settings},
);

/// The narrowest the chat is let get before the member list folds away
/// behind its button (at the default widths: a 1056px window).
const kMinContentWidth = 440.0;

/// What the layout editor calls each pane.
const mainPaneLabels = {
  MainPanes.servers: 'Servers',
  MainPanes.channels: 'Channels',
  MainPanes.content: 'Chat',
  MainPanes.members: 'Members',
};

/// Every button the main view's slots can hold.
final mainLayoutButtons = <String, LayoutButtonSpec>{
  MainButtons.addServer: LayoutButtonSpec(
    id: MainButtons.addServer,
    label: 'Add a server',
    icon: Icons.add,
    build: (context, style) => _NavButton(
      style: style,
      icon: Icons.add,
      tooltip: 'Add a server',
      outlined: true,
      route: '/connect',
    ),
  ),
  MainButtons.settings: LayoutButtonSpec(
    id: MainButtons.settings,
    label: 'User settings',
    icon: Icons.settings_outlined,
    build: (context, style) => _NavButton(
      style: style,
      icon: Icons.settings_outlined,
      tooltip: 'User settings',
      route: '/settings',
    ),
  ),
  MainButtons.mute: LayoutButtonSpec(
    id: MainButtons.mute,
    label: 'Mute',
    icon: Icons.mic,
    build: (context, style) => VoiceMuteButton(style: style),
  ),
  MainButtons.deafen: LayoutButtonSpec(
    id: MainButtons.deafen,
    label: 'Deafen',
    icon: Icons.headset,
    build: (context, style) => VoiceDeafenButton(style: style),
  ),
  MainButtons.camera: LayoutButtonSpec(
    id: MainButtons.camera,
    label: 'Camera',
    icon: Icons.videocam,
    build: (context, style) => VoiceCameraButton(style: style),
  ),
  MainButtons.screenShare: LayoutButtonSpec(
    id: MainButtons.screenShare,
    label: 'Share screen',
    icon: Icons.screen_share,
    build: (context, style) => VoiceScreenShareButton(style: style),
  ),
  MainButtons.speakerphone: LayoutButtonSpec(
    id: MainButtons.speakerphone,
    label: 'Speaker',
    icon: Icons.volume_up,
    build: (context, style) => VoiceSpeakerphoneButton(style: style),
  ),
  MainButtons.search: LayoutButtonSpec(
    id: MainButtons.search,
    label: 'Search messages',
    icon: Icons.search,
    build: (context, style) => _SearchButton(style: style),
  ),
  MainButtons.pins: LayoutButtonSpec(
    id: MainButtons.pins,
    label: 'Pinned messages',
    icon: Icons.push_pin_outlined,
    build: (context, style) => _PinsButton(style: style),
  ),
  MainButtons.members: LayoutButtonSpec(
    id: MainButtons.members,
    label: 'Show members',
    icon: Icons.people_outline,
    build: (context, style) => _MembersToggleButton(style: style),
  ),
};

class _NavButton extends StatelessWidget {
  const _NavButton({
    required this.style,
    required this.icon,
    required this.tooltip,
    required this.route,
    this.outlined = false,
  });

  final SlotStyle style;
  final IconData icon;
  final String tooltip;
  final String route;
  final bool outlined;

  @override
  Widget build(BuildContext context) {
    return switch (style) {
      SlotStyle.rail => RailButton(
        icon: icon,
        tooltip: tooltip,
        outlined: outlined,
        onTap: () => context.push(route),
      ),
      SlotStyle.compact => IconButton(
        icon: Icon(icon, size: 20),
        tooltip: tooltip,
        visualDensity: VisualDensity.compact,
        onPressed: () => context.push(route),
      ),
    };
  }
}

/// Shows or hides the member list — only while the window is too narrow to
/// show it on its own; otherwise it draws nothing.
///
/// Under the narrow (phone) layout the member list is the screen's
/// right-hand drawer, so there the button opens that drawer; in the wide
/// layout it folds the member pane in and out of the row.
class _MembersToggleButton extends ConsumerWidget {
  const _MembersToggleButton({required this.style});

  final SlotStyle style;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final collapsed =
        LayoutScope.maybeOf(context)?.collapsedPanes ?? const <String>{};
    if (!collapsed.contains(MainPanes.members)) return const SizedBox.shrink();
    final scaffold = Scaffold.maybeOf(context);
    final inDrawer = scaffold != null && scaffold.hasEndDrawer;
    final shown =
        !inDrawer &&
        ref.watch(
          revealedPanesProvider.select((s) => s.contains(MainPanes.members)),
        );
    void toggle() => inDrawer
        ? scaffold.openEndDrawer()
        : ref.read(revealedPanesProvider.notifier).toggle(MainPanes.members);
    final icon = shown ? Icons.people : Icons.people_outline;
    return switch (style) {
      SlotStyle.rail => RailButton(
        icon: icon,
        tooltip: 'Members',
        onTap: toggle,
      ),
      SlotStyle.compact => IconButton(
        icon: Icon(icon),
        tooltip: 'Members',
        onPressed: toggle,
      ),
    };
  }
}

/// Opens search over the active server's messages, starting in the channel on
/// screen. Draws nothing where this device cannot decrypt that server's
/// messages, since it would have nothing to search.
class _SearchButton extends ConsumerWidget {
  const _SearchButton({required this.style});

  final SlotStyle style;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final serverId = ref.watch(searchableServerProvider);
    if (serverId == null) return const SizedBox.shrink();
    void open() {
      final channel = resolveChannel(
        ref.read(channelsProvider(serverId)).valueOrNull ?? const [],
        ref.read(selectedChannelIdProvider),
      );
      showMessageSearch(
        context,
        serverId: serverId,
        channelId: channel?.type == ChannelType.text ? channel!.id : null,
      );
    }

    return switch (style) {
      SlotStyle.rail => RailButton(
        icon: Icons.search,
        tooltip: 'Search messages',
        onTap: open,
      ),
      SlotStyle.compact => IconButton(
        icon: const Icon(Icons.search),
        tooltip: 'Search messages',
        onPressed: open,
      ),
    };
  }
}

/// Opens the pinned messages of the text channel on screen. Draws nothing on a
/// server without pins, in a voice channel, or in a direct one.
class _PinsButton extends ConsumerWidget {
  const _PinsButton({required this.style});

  final SlotStyle style;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final serverId = ref.watch(searchableServerProvider);
    if (serverId == null || !ref.watch(pinsSupportedProvider(serverId))) {
      return const SizedBox.shrink();
    }
    final channel = resolveChannel(
      ref.watch(channelsProvider(serverId)).valueOrNull ?? const [],
      ref.watch(selectedChannelIdProvider),
    );
    // Nobody moderates a direct channel, so nothing is pinned there.
    if (channel == null ||
        channel.type != ChannelType.text ||
        channel.isDirect) {
      return const SizedBox.shrink();
    }
    void open() => showPinsPanel(context, serverId: serverId, channel: channel);
    return switch (style) {
      SlotStyle.rail => RailButton(
        icon: Icons.push_pin_outlined,
        tooltip: 'Pinned messages',
        onTap: open,
      ),
      SlotStyle.compact => IconButton(
        icon: const Icon(Icons.push_pin_outlined),
        tooltip: 'Pinned messages',
        onPressed: open,
      ),
    };
  }
}
