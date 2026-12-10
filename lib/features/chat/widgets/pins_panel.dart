import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/network/text_messages_api.dart';
import '../../../core/widgets/adaptive.dart';
import '../../channels/models/channel.dart';
import '../../channels/widgets/channel_label.dart';
import '../../notifications/controllers/message_notifier.dart';
import '../../servers/controllers/user_lookup.dart';
import '../controllers/chat_controller.dart';
import '../controllers/pins.dart';
import '../models/message.dart';
import 'message_row.dart';

/// Opens [channel]'s pinned messages: a dialog on a wide window, the whole
/// screen on a narrow one. Choosing one opens the channel at it.
Future<void> showPinsPanel(
  BuildContext context, {
  required String serverId,
  required Channel channel,
}) {
  final narrow = MediaQuery.sizeOf(context).width < 680;
  final panel = PinsPanel(serverId: serverId, channel: channel);
  return showDialog<void>(
    context: context,
    useSafeArea: !narrow,
    builder: (context) => narrow
        ? Dialog.fullscreen(child: panel)
        : Dialog(
            alignment: Alignment.topCenter,
            insetPadding: const EdgeInsets.fromLTRB(24, 64, 24, 24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560, maxHeight: 640),
              child: panel,
            ),
          ),
  );
}

class PinsPanel extends ConsumerStatefulWidget {
  const PinsPanel({super.key, required this.serverId, required this.channel});

  final String serverId;
  final Channel channel;

  @override
  ConsumerState<PinsPanel> createState() => _PinsPanelState();
}

class _PinsPanelState extends ConsumerState<PinsPanel> {
  ChatScope get _scope =>
      (serverId: widget.serverId, channelId: widget.channel.id);

  /// What each pinned message says, decrypted as the timeline would.
  final _read = <String, ChatMessage>{};
  final _reading = <String>{};

  void _describe(List<PinnedMessage> pins) {
    final missing = [
      for (final p in pins)
        if (!_read.containsKey(p.pin.messageId) &&
            !_reading.contains(p.pin.messageId))
          p.message,
    ];
    if (missing.isEmpty) return;
    _reading.addAll(missing.map((m) => m.messageId));
    ref.read(chatProvider(_scope).notifier).describe(missing).then((messages) {
      if (!mounted) return;
      setState(() {
        for (final m in messages) {
          _read[m.id] = m;
        }
      });
    }, onError: (_) {});
  }

  void _open(String messageId) {
    ref.read(pendingJumpProvider.notifier).state = PendingJump(
      serverId: widget.serverId,
      channelId: widget.channel.id,
      messageId: messageId,
    );
    Navigator.of(context).pop();
  }

  Future<void> _unpin(String messageId) async {
    try {
      await ref.read(pinsProvider(_scope).notifier).unpin(messageId);
    } on ApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // Keeps the timeline, which decrypts for this panel, alive while it is open.
    ref.watch(chatProvider(_scope));
    final pins = ref.watch(pinsProvider(_scope));
    final list = pins.valueOrNull;
    if (list != null) _describe(list);

    return Material(
      type: MaterialType.transparency,
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 8, 0),
              child: Row(
                children: [
                  const Icon(Icons.push_pin_outlined, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Pinned in ${channelLabel(ref, widget.serverId, widget.channel)}',
                      style: theme.textTheme.titleMedium,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    tooltip: 'Close',
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            const Divider(height: 16),
            Expanded(
              child: switch (pins) {
                AsyncError() => const _Note('Could not load the pins.'),
                _ when list == null => const Center(
                  child: AdaptiveActivityIndicator(),
                ),
                _ when list.isEmpty => const _Note(
                  'Nothing is pinned here yet. Moderators can pin a message '
                  'from its menu, for everyone to find again.',
                ),
                _ => ListView.builder(
                  itemCount: list.length,
                  itemBuilder: (context, index) {
                    final pin = list[index].pin;
                    return _PinnedRow(
                      serverId: widget.serverId,
                      pin: pin,
                      message: _read[pin.messageId],
                      onOpen: () => _open(pin.messageId),
                      onUnpin: widget.channel.canManageMessages
                          ? () => _unpin(pin.messageId)
                          : null,
                    );
                  },
                ),
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _PinnedRow extends ConsumerWidget {
  const _PinnedRow({
    required this.serverId,
    required this.pin,
    required this.message,
    required this.onOpen,
    this.onUnpin,
  });

  final String serverId;
  final MessagePin pin;

  /// Null while it is being read.
  final ChatMessage? message;
  final VoidCallback onOpen;
  final VoidCallback? onUnpin;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final message = this.message;
    final author = message == null
        ? null
        : displayNameFor(ref, (serverId: serverId, userId: message.authorId));
    return ListTile(
      onTap: onOpen,
      title: Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: author ?? '…',
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            if (message != null)
              TextSpan(
                text:
                    '  ${DateFormat.yMMMd().add_Hm().format(message.sentAt.toLocal())}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
          ],
        ),
      ),
      subtitle: Text(
        message == null ? 'Reading…' : messageSummary(message),
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: onUnpin == null
          ? null
          : IconButton(
              icon: const Icon(Icons.close, size: 18),
              tooltip: 'Unpin',
              onPressed: onUnpin,
            ),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.bodyMedium
            ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
    ),
  );
}
