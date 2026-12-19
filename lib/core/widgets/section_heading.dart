import 'package:flutter/material.dart';

/// The small heading above a group of rows: in the channel list, the member
/// list and the settings.
class SectionHeading extends StatelessWidget {
  const SectionHeading(
    this.text, {
    super.key,
    this.count,
    this.padding = EdgeInsets.zero,
  });

  final String text;

  /// How many there are in the group, said after its name.
  final int? count;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    return Padding(
      padding: padding,
      child: Semantics(
        header: true,
        child: Text.rich(
          TextSpan(
            text: text,
            children: [
              if (count != null)
                TextSpan(
                  text: '  $count',
                  style: const TextStyle(fontWeight: FontWeight.w400),
                ),
            ],
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.labelMedium?.copyWith(
            fontWeight: FontWeight.w700,
            color: muted,
          ),
        ),
      ),
    );
  }
}
