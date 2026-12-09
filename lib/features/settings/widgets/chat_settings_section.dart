import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/widgets/adaptive.dart';
import '../../chat/controllers/typing.dart';

/// Device settings' **Chat** section.
class ChatSettingsSection extends ConsumerWidget {
  const ChatSettingsSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sendTyping = ref.watch(sendTypingProvider);
    final set = ref.read(sendTypingProvider.notifier).set;
    return Card(
      margin: EdgeInsets.zero,
      child: ListTile(
        title: const Text('Show when I am typing'),
        subtitle: const Text(
          'Others in the channel see that you are writing, never what. Their '
          'server passes it on.',
        ),
        trailing: AdaptiveSwitch(value: sendTyping, onChanged: set),
        onTap: () => set(!sendTyping),
      ),
    );
  }
}
