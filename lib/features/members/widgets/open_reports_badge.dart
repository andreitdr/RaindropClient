import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/tokens.dart';
import '../controllers/reports_controller.dart';

/// How many reports wait on a server, with its own spacing around it; nothing
/// at all when none do or this account may not review them
/// ([openReportCountProvider]).
///
/// Quiet on purpose: the attention colour is for unread messages and mentions.
class OpenReportsBadge extends ConsumerWidget {
  const OpenReportsBadge({
    super.key,
    required this.serverId,
    this.showFlag = true,
  });

  final String serverId;

  /// Off where a flag already says what the number counts.
  final bool showFlag;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final open = ref.watch(openReportCountProvider(serverId));
    if (open == null || open.isZero) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final color = theme.colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Gap.s),
      child: Tooltip(
        message: open.description,
        excludeFromSemantics: true,
        child: Semantics(
          label: open.description,
          excludeSemantics: true,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (showFlag) ...[
                Icon(Icons.flag_outlined, size: 16, color: color),
                const SizedBox(width: Gap.xs),
              ],
              Text(
                open.label,
                style: theme.textTheme.labelMedium?.steadyDigits.copyWith(
                  color: color,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
