import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/tokens.dart';
import '../../servers/controllers/user_lookup.dart';
import '../models/message_updates.dart';

/// The reactions under a message: an emoji and how many gave it, filled in
/// where this account is one of them. Tapping adds or takes back its own.
class MessageReactions extends StatelessWidget {
  const MessageReactions({
    super.key,
    required this.serverId,
    required this.reactions,
    required this.currentUserId,
    required this.onToggle,
  });

  final String serverId;
  final List<MessageReaction> reactions;
  final String? currentUserId;

  /// Null where this account may not react.
  final ValueChanged<String>? onToggle;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 5, bottom: 2),
    child: Wrap(
      spacing: 4,
      runSpacing: 4,
      children: [
        for (final reaction in reactions)
          _ReactionChip(
            key: ValueKey(reaction.emoji),
            serverId: serverId,
            reaction: reaction,
            mine: reaction.by(currentUserId).isNotEmpty,
            onTap: onToggle == null ? null : () => onToggle!(reaction.emoji),
          ),
      ],
    ),
  );
}

class _ReactionChip extends ConsumerWidget {
  const _ReactionChip({
    super.key,
    required this.serverId,
    required this.reaction,
    required this.mine,
    required this.onTap,
  });

  final String serverId;
  final MessageReaction reaction;
  final bool mine;
  final VoidCallback? onTap;

  /// More than this many and the rest are counted.
  static const _named = 10;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final users = reaction.userIds;
    final names = [
      for (final userId in users.take(_named))
        displayNameFor(ref, (serverId: serverId, userId: userId)),
      if (users.length > _named) '${users.length - _named} more',
    ].join(', ');

    return Tooltip(
      message: names,
      child: Semantics(
        button: onTap != null,
        selected: mine,
        label: '${reaction.emoji}, ${users.length}: $names',
        excludeSemantics: true,
        child: Material(
          color: mine ? scheme.primaryContainer : scheme.surfaceContainer,
          shape: StadiumBorder(
            side: BorderSide(
              color: mine ? scheme.primary : scheme.outlineVariant,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(reaction.emoji, style: const TextStyle(fontSize: 15)),
                  const SizedBox(width: 4),
                  Text(
                    '${users.length}',
                    style: Theme.of(context)
                        .textTheme
                        .labelMedium
                        ?.steadyDigits,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
