import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/widgets/adaptive.dart';
import '../../chat/controllers/message_janitor.dart';
import '../../chat/controllers/typing.dart';

/// Device settings' **Chat** section.
class ChatSettingsSection extends ConsumerWidget {
  const ChatSettingsSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sendTyping = ref.watch(sendTypingProvider);
    final set = ref.read(sendTypingProvider.notifier).set;
    final keepDays = ref.watch(keepMessagesProvider);
    return Card(
      margin: EdgeInsets.zero,
      child: Column(
        children: [
          ListTile(
            title: const Text('Show when I am typing'),
            subtitle: const Text(
              'Others in the channel see that you are writing, never what. '
              'Their server passes it on.',
            ),
            trailing: AdaptiveSwitch(value: sendTyping, onChanged: set),
            onTap: () => set(!sendTyping),
          ),
          const Divider(height: 1),
          ListTile(
            title: const Text('Keep messages'),
            subtitle: const Text(
              'Older messages are erased for good: your devices cannot read '
              'them again, and search no longer finds them. Your other devices '
              'ask you before they erase any.',
            ),
            trailing: DropdownButton<int?>(
              value: keepDays,
              underline: const SizedBox.shrink(),
              onChanged: (days) => _choose(context, ref, keepDays, days),
              items: [
                const DropdownMenuItem(value: null, child: Text('Forever')),
                for (final days in KeepMessagesController.choices)
                  DropdownMenuItem(value: days, child: Text(keepLabel(days))),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Keeping less erases what is older at once, so it is asked first; keeping
  /// more is not.
  static Future<void> _choose(
    BuildContext context,
    WidgetRef ref,
    int? current,
    int? days,
  ) async {
    if (days == current) return;
    final shorter = days != null && (current == null || days < current);
    if (shorter) {
      final confirmed = await showAdaptiveConfirm(
        context,
        title: 'Keep messages for ${keepLabel(days)}?',
        message:
            'Every message older than ${keepLabel(days)} is erased now, and '
            'each one after that as it gets that old: on this device, and on '
            'each of your other devices once you say so there. This cannot be '
            'undone: none of them will be able to read them again.',
        confirmLabel: 'Erase older messages',
        destructive: true,
      );
      if (!confirmed) return;
    }
    await ref.read(keepMessagesProvider.notifier).set(days);
  }
}

/// "30 days", "90 days", "1 year".
String keepLabel(int days) => days == 365 ? '1 year' : '$days days';
