import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/network/channels_api.dart';
import '../../../core/widgets/adaptive.dart';
import '../../servers/controllers/session_controller.dart';
import '../controllers/channels_controller.dart';
import '../controllers/selected_channel_controller.dart';

/// "Message" and "Block" for another member, where the server has direct
/// messages (`channels.direct.v1`). Message opens the direct channel with
/// them, made the first time; Block stops either writing to the other there,
/// and tells them nothing.
class DirectMessageActions extends ConsumerStatefulWidget {
  const DirectMessageActions({
    super.key,
    required this.serverId,
    required this.userId,
    required this.username,
    this.onOpened,
  });

  final String serverId;
  final String userId;
  final String username;

  /// Called once the channel is open and selected, to get out of its way.
  final VoidCallback? onOpened;

  @override
  ConsumerState<DirectMessageActions> createState() =>
      _DirectMessageActionsState();
}

class _DirectMessageActionsState extends ConsumerState<DirectMessageActions> {
  bool _busy = false;

  Future<void> _run(Future<void> Function() work) async {
    setState(() => _busy = true);
    try {
      await work();
    } on ApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _message() => _run(() async {
    final channels = ref.read(channelsProvider(widget.serverId).notifier);
    final selected = ref.read(selectedChannelIdProvider.notifier);
    final onOpened = widget.onOpened;
    final navigator = Navigator.of(context);
    final channel = await channels.openDirect(widget.userId);
    selected.select(channel.id);
    navigator.pop();
    onOpened?.call();
  });

  Future<void> _setBlocked(bool block) async {
    if (block) {
      final confirmed = await showAdaptiveConfirm(
        context,
        title: 'Block ${widget.username}?',
        message:
            'Neither of you will be able to write to the other in direct '
            'messages. What was said stays. They are not told.',
        confirmLabel: 'Block',
        destructive: true,
      );
      if (!confirmed || !mounted) return;
    }
    await _run(
      () => ref
          .read(blockedMembersProvider(widget.serverId).notifier)
          .setBlocked(widget.userId, block),
    );
  }

  @override
  Widget build(BuildContext context) {
    final supported =
        ref
            .watch(serverInfoProvider(widget.serverId))
            .valueOrNull
            ?.capabilities
            .contains(directMessagesCapability) ??
        false;
    final me = ref
        .watch(serverSessionProvider(widget.serverId))
        .valueOrNull
        ?.currentUser
        .userId;
    if (!supported || me == null || me == widget.userId) {
      return const SizedBox.shrink();
    }
    final blocked =
        ref
            .watch(blockedMembersProvider(widget.serverId))
            .valueOrNull
            ?.contains(widget.userId) ??
        false;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Row(
        children: [
          FilledButton.tonalIcon(
            onPressed: _busy || blocked ? null : _message,
            icon: const Icon(Icons.alternate_email, size: 18),
            label: const Text('Message'),
          ),
          const SizedBox(width: 8),
          TextButton.icon(
            onPressed: _busy ? null : () => _setBlocked(!blocked),
            icon: Icon(blocked ? Icons.lock_open : Icons.block, size: 18),
            label: Text(blocked ? 'Unblock' : 'Block'),
          ),
        ],
      ),
    );
  }
}
