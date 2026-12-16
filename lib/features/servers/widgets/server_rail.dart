import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/server_profile.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/layout/layout_scope.dart';
import '../../../core/layout/layout_slot.dart';
import '../../../core/widgets/drop.dart';
import '../../../core/widgets/panel.dart';
import '../../home/layout/main_layout_ids.dart';
import '../../notifications/controllers/notification_state.dart';
import '../../notifications/widgets/notification_menu.dart';
import '../controllers/servers_controller.dart';
import 'server_actions.dart';

/// The rail of servers: a circle for each, the one being looked at drawn up
/// into the app's drop, and below them the rail's layout slot — by default the
/// "add server" button. Another server is always a single tap away.
///
/// Right-click (long-press on touch) on a server opens its menu: mark it read,
/// mute it, its settings, leave it, or just remove it from this device. A
/// server with something unread has a lamp beside it, unless it is muted.
class ServerRail extends ConsumerWidget {
  const ServerRail({super.key, required this.activeServerId});

  final String? activeServerId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final servers = ref.watch(serversControllerProvider);

    return SizedBox(
      width: 76,
      child: Panel(
        color: context.surfaces.rail,
        child: SafeArea(
          right: false,
          left: false,
          child: Column(
            children: [
              const SizedBox(height: 12),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  children: [
                    for (final server in servers)
                      _ServerAvatar(
                        server: server,
                        selected: server.id == activeServerId,
                        onTap: () => ref
                            .read(activeServerIdProvider.notifier)
                            .select(server.id),
                      ),
                  ],
                ),
              ),
              // "Add a server" by default; the layout decides.
              const LayoutSlot(
                MainSlots.railFooter,
                style: SlotStyle.rail,
                axis: Axis.vertical,
                spacing: 12,
              ),
              const SizedBox(height: 12),
            ],
          ),
        ),
      ),
    );
  }
}

class _ServerAvatar extends ConsumerWidget {
  const _ServerAvatar({
    required this.server,
    required this.selected,
    required this.onTap,
  });

  final ServerProfile server;
  final bool selected;
  final VoidCallback onTap;

  Future<void> _openMenu(
    BuildContext context,
    WidgetRef ref,
    Offset globalPosition,
  ) async {
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final action = await showMenu<ServerAction>(
      context: context,
      position: RelativeRect.fromRect(
        globalPosition & Size.zero,
        Offset.zero & overlay.size,
      ),
      items: serverActionItems(
        context,
        notifications: ref.read(notificationStateProvider(server.id)),
      ),
    );
    if (action == null || !context.mounted) return;
    await runServerAction(
      context,
      ref,
      server,
      action,
      menuPosition: globalPosition,
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final unread = ref.watch(serverUnreadProvider(server.id));
    final muted = ref.watch(
      notificationStateProvider(server.id)
          .select((state) => state.activeServerMute != null),
    );
    final initials = server.displayName.trim().isEmpty
        ? '?'
        : server.displayName.trim().characters.first.toUpperCase();

    final avatar = Padding(
      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 14),
      child: Tooltip(
        message: muted ? '${server.displayName} (muted)' : server.displayName,
        child: GestureDetector(
          onSecondaryTapDown: (d) => _openMenu(context, ref, d.globalPosition),
          onLongPressStart: (d) => _openMenu(context, ref, d.globalPosition),
          child: Semantics(
            selected: selected,
            child: TweenAnimationBuilder<double>(
              tween: Tween(end: selected ? 1 : 0),
              duration: Motion.of(context, Motion.settle),
              curve: Curves.easeOutCubic,
              builder: (context, t, label) {
                final shape = DropBorder(t: t);
                return Material(
                  color: Color.lerp(context.surfaces.raised, scheme.primary, t),
                  shape: shape,
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    customBorder: shape,
                    onTap: onTap,
                    child: SizedBox.square(
                      dimension: 48,
                      // A drop is heavier at the bottom, so its letter sits
                      // lower than a circle's.
                      child: Align(
                        alignment: Alignment(0, 0.34 * t),
                        child: label,
                      ),
                    ),
                  ),
                );
              },
              child: Text(
                initials,
                style: Theme.of(context).textTheme.titleLarge?.place.copyWith(
                  color: selected ? scheme.onPrimary : scheme.onSurface,
                  height: 1,
                ),
              ),
            ),
          ),
        ),
      ),
    );

    return Stack(
      alignment: Alignment.center,
      children: [
        avatar,
        if (unread && !selected)
          const Positioned(left: 3, child: UnreadDot(size: 8)),
        if (muted)
          Positioned(
            right: 8,
            bottom: 4,
            child: Container(
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(
                color: context.surfaces.rail,
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.notifications_off,
                size: 14,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
      ],
    );
  }
}
