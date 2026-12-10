import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../servers/controllers/user_lookup.dart';
import '../controllers/chat_controller.dart';
import '../controllers/typing.dart';

/// Who is writing, between the messages and the composer. Always the same
/// height, so nothing moves when somebody starts or stops.
class TypingLine extends ConsumerWidget {
  const TypingLine({super.key, required this.scope});

  final ChatScope scope;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = typingText([
      for (final userId in ref.watch(typingProvider(scope)))
        displayNameFor(ref, (serverId: scope.serverId, userId: userId)),
    ]);
    return SizedBox(
      height: 20,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: text == null
              ? null
              : Text(
                  text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
        ),
      ),
    );
  }
}
