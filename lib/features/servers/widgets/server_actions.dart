import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/models/server_profile.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/network/notifications_api.dart';
import '../../notifications/controllers/notification_state.dart';
import '../../notifications/widgets/notification_menu.dart';
import 'leave_server_dialog.dart';
import 'remove_server.dart';

/// What can be done to one server from a menu: mark it read, mute or unmute
/// it, open its settings, leave it, or just remove it from this device.
enum ServerAction { markAsRead, mute, unmute, settings, leave, remove }

/// The route of [serverId]'s Server settings page.
String serverSettingsRoute(String serverId) => '/servers/$serverId/settings';

/// The entries of a server's menu, the same wherever it is shown — the rail's
/// right-click menu and each row of Settings' server list. [includeSettings]
/// is false where the row itself already opens the server's settings.
///
/// [notifications] adds marking the server read and muting it, when the
/// server keeps them; the rail's menu passes it, Settings' list does not.
List<PopupMenuEntry<ServerAction>> serverActionItems(
  BuildContext context, {
  bool includeSettings = true,
  ServerNotifications? notifications,
}) {
  final scheme = Theme.of(context).colorScheme;
  final serverMute = notifications?.activeServerMute;
  return [
    if (notifications != null && notifications.supported) ...[
      PopupMenuItem(
        value: ServerAction.markAsRead,
        enabled: notifications.hasUnread,
        child: const ListTile(
          leading: Icon(Icons.mark_chat_read_outlined),
          title: Text('Mark as read'),
          contentPadding: EdgeInsets.zero,
          dense: true,
        ),
      ),
      if (serverMute == null)
        const PopupMenuItem(
          value: ServerAction.mute,
          child: ListTile(
            leading: Icon(Icons.notifications_off_outlined),
            title: Text('Mute server…'),
            contentPadding: EdgeInsets.zero,
            dense: true,
          ),
        )
      else
        PopupMenuItem(
          value: ServerAction.unmute,
          child: ListTile(
            leading: const Icon(Icons.notifications_active_outlined),
            title: Text(unmuteLabel('server', serverMute)),
            contentPadding: EdgeInsets.zero,
            dense: true,
          ),
        ),
      const PopupMenuDivider(),
    ],
    if (includeSettings)
      const PopupMenuItem(
        value: ServerAction.settings,
        child: ListTile(
          leading: Icon(Icons.settings_outlined),
          title: Text('Server settings'),
          contentPadding: EdgeInsets.zero,
          dense: true,
        ),
      ),
    PopupMenuItem(
      value: ServerAction.leave,
      child: ListTile(
        leading: Icon(Icons.logout, color: scheme.error),
        title: Text('Leave server', style: TextStyle(color: scheme.error)),
        contentPadding: EdgeInsets.zero,
        dense: true,
      ),
    ),
    const PopupMenuItem(
      value: ServerAction.remove,
      child: ListTile(
        leading: Icon(Icons.remove_circle_outline),
        title: Text('Remove from this device'),
        contentPadding: EdgeInsets.zero,
        dense: true,
      ),
    ),
  ];
}

/// Does [action] to [server]. [menuPosition] is where the menu was, so the
/// mute durations open in the same place.
Future<void> runServerAction(
  BuildContext context,
  WidgetRef ref,
  ServerProfile server,
  ServerAction action, {
  Offset? menuPosition,
}) async {
  final notifications = ref.read(notificationStateProvider(server.id).notifier);
  switch (action) {
    case ServerAction.markAsRead:
      await notifications.markServerRead();
    case ServerAction.mute:
      final choice = await showMuteMenu(context, menuPosition ?? Offset.zero);
      if (choice == null || !context.mounted) return;
      await _reportFailure(
        context,
        notifications.mute(const NotificationScope.server(), choice.duration),
      );
    case ServerAction.unmute:
      await _reportFailure(
        context,
        notifications.unmute(const NotificationScope.server()),
      );
    case ServerAction.settings:
      await context.push(serverSettingsRoute(server.id));
    case ServerAction.leave:
      await showLeaveServerDialog(context, server);
    case ServerAction.remove:
      await confirmRemoveServer(context, ref, server);
  }
}

/// Says why a change the server refused did not happen.
Future<void> _reportFailure(BuildContext context, Future<void> change) async {
  try {
    await change;
  } on ApiException catch (e) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(e.message)));
  }
}
