import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/server_profile.dart';
import '../../../core/theme/tokens.dart';
import '../../identity/controllers/identity_controller.dart';
import '../../identity/controllers/vault_sync.dart';
import '../controllers/server_removal.dart';

/// What the person is told when no server was open to write the removal to.
const kNotTold =
    'Your other devices hear of this when they are next on the same network.';

/// Removes [server], after asking: from this device, or from all of the
/// person's devices when they have others. The one place this is done from, so
/// the rail's menu, Settings, and the panes shown for a server that is down or
/// will not sign in all say and do the same thing.
///
/// It is local and needs nothing from the server, so it works when the
/// server is unreachable or gone. The account is not deleted: it stays on the
/// server, where nobody can sign in to it but this person — from one of
/// their paired devices, or with their recovery words — and adding the server
/// again arrives back at it.
Future<void> confirmRemoveServer(
  BuildContext context,
  WidgetRef ref,
  ServerProfile server,
) async {
  final own = await ref.read(installIdProvider.future);
  if (!context.mounted) return;
  final others = ref
      .read(vaultProvider)
      .activeDevices
      .any((device) => device.installId != own);
  // The widget goes with the server, but the message has to outlast it.
  final messenger = ScaffoldMessenger.maybeOf(context);
  final removal = await showDialog<ServerRemoval>(
    context: context,
    builder: (_) => RemoveServerDialog(
      serverName: server.displayName,
      hasOtherDevices: others,
    ),
  );
  if (removal == null) return;
  await removeServer(
    ref.read,
    server,
    removal,
    onNotTold: () =>
        messenger?.showSnackBar(const SnackBar(content: Text(kNotTold))),
  );
}

/// Asks whether to remove a server, and from which devices.
class RemoveServerDialog extends StatelessWidget {
  const RemoveServerDialog({
    super.key,
    required this.serverName,
    required this.hasOtherDevices,
  });

  final String serverName;
  final bool hasOtherDevices;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final destructive = FilledButton.styleFrom(
      backgroundColor: scheme.error,
      foregroundColor: scheme.onError,
    );
    return AlertDialog(
      scrollable: true,
      title: Text('Remove $serverName?'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Text(
          [
            'This takes the server off this device, along with the messages '
                'stored here for it. Your account stays on the server: only '
                'your paired devices or your recovery words can sign back in '
                'to it, and you can add the server again at any time.',
            if (hasOtherDevices)
              'Removing it from all your devices erases its messages on each '
                  'of them too, once you say so there. Nothing brings those '
                  'back.',
          ].join('\n\n'),
        ),
      ),
      actionsOverflowButtonSpacing: Gap.s,
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        if (hasOtherDevices)
          TextButton(
            style: TextButton.styleFrom(foregroundColor: scheme.error),
            onPressed: () => Navigator.pop(context, ServerRemoval.everywhere),
            child: const Text('All my devices'),
          ),
        FilledButton(
          style: destructive,
          onPressed: () => Navigator.pop(context, ServerRemoval.here),
          child: Text(hasOtherDevices ? 'Only this device' : 'Remove'),
        ),
      ],
    );
  }
}
