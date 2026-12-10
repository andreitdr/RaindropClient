import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/network/channels_api.dart';
import '../../channels/controllers/channels_controller.dart';
import '../../channels/models/channel.dart';
import '../../servers/controllers/session_controller.dart';

/// Whether this server's text channels can make their messages disappear
/// (`messages.disappearing.v1`).
final disappearingSupportedProvider = Provider.family<bool, String>(
  (ref, serverId) =>
      ref
          .watch(serverInfoProvider(serverId))
          .valueOrNull
          ?.capabilities
          .contains(disappearingMessagesCapability) ??
      false,
);

/// The lengths a channel's timer can be set to.
const disappearingChoices = [
  Duration(days: 1),
  Duration(days: 7),
  Duration(days: 28),
];

/// "1 day", "1 week", "4 weeks"; days for anything else.
String disappearingLabel(Duration after) {
  final days = after.inDays;
  if (days > 0 && days % 7 == 0) {
    final weeks = days ~/ 7;
    return weeks == 1 ? '1 week' : '$weeks weeks';
  }
  if (days >= 1) return days == 1 ? '1 day' : '$days days';
  final hours = after.inHours;
  return hours == 1 ? '1 hour' : '$hours hours';
}

/// Asks how long messages sent in [channel] from now on should last, and sets
/// it. Says plainly what disappearing does not stop.
Future<void> showDisappearingDialog(
  BuildContext context,
  WidgetRef ref, {
  required String serverId,
  required Channel channel,
}) async {
  final chosen = await showDialog<_Choice>(
    context: context,
    builder: (_) => _DisappearingDialog(current: channel.disappearAfter),
  );
  if (chosen == null || chosen.after == channel.disappearAfter) return;
  try {
    await ref
        .read(channelsProvider(serverId).notifier)
        .setDisappearing(channel.id, chosen.after);
  } on ApiException catch (e) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(e.message)));
  }
}

/// What the dialog answers: a length, or null for messages that stay.
typedef _Choice = ({Duration? after});

class _DisappearingDialog extends StatefulWidget {
  const _DisappearingDialog({required this.current});

  final Duration? current;

  @override
  State<_DisappearingDialog> createState() => _DisappearingDialogState();
}

class _DisappearingDialogState extends State<_DisappearingDialog> {
  late Duration? _after = widget.current;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('Disappearing messages'),
      content: SizedBox(
        width: 360,
        child: RadioGroup<Duration?>(
          groupValue: _after,
          onChanged: (value) => setState(() => _after = value),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Messages sent from now on disappear for everyone after this '
                'long, from the server and from every device. Those already '
                'sent keep the time they had.',
              ),
              const SizedBox(height: 8),
              const RadioListTile<Duration?>(
                value: null,
                title: Text('Off'),
                contentPadding: EdgeInsets.zero,
              ),
              for (final after in disappearingChoices)
                RadioListTile<Duration?>(
                  value: after,
                  title: Text(disappearingLabel(after)),
                  contentPadding: EdgeInsets.zero,
                ),
              const SizedBox(height: 8),
              Text(
                'Anyone who can see a message can still copy it or take a '
                'screenshot before it goes.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop((after: _after)),
          child: const Text('Save'),
        ),
      ],
    );
  }
}

/// A timer and how long, beside a channel's name while its messages
/// disappear; a tap changes it for whoever may.
class DisappearingBadge extends ConsumerWidget {
  const DisappearingBadge({
    super.key,
    required this.serverId,
    required this.channel,
  });

  final String serverId;
  final Channel channel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final after = channel.disappearAfter;
    if (after == null) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final label = disappearingLabel(after);
    final mayChange =
        channel.canSetDisappearing &&
        ref.watch(disappearingSupportedProvider(serverId));
    return Tooltip(
      message: 'Messages here disappear after $label',
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: mayChange
            ? () => showDisappearingDialog(
                context,
                ref,
                serverId: serverId,
                channel: channel,
              )
            : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.timer_outlined, size: 16, color: scheme.primary),
              const SizedBox(width: 4),
              Text(
                label,
                style: Theme.of(context).textTheme.labelMedium
                    ?.copyWith(color: scheme.primary),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
