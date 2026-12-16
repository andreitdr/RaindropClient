import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/person_colors.dart';
import '../controllers/profiles.dart';

/// A member's picture when this device can open their profile, otherwise the
/// first letter of [name] on a tone of their own ([personTone]) — which is what
/// everybody sees of somebody whose message they have not read yet.
class MemberAvatar extends ConsumerWidget {
  const MemberAvatar({
    super.key,
    required this.serverId,
    required this.userId,
    required this.name,
    this.radius = 16,
    this.backgroundColor,
    this.foregroundColor,
    this.fontSize,
  });

  final String serverId;
  final String userId;
  final String name;
  final double radius;

  /// Behind the initial; the person's own tone by default.
  final Color? backgroundColor;
  final Color? foregroundColor;
  final double? fontSize;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final picture = ref
        .watch(memberProfileProvider((serverId: serverId, userId: userId)))
        ?.picture;
    if (picture != null) {
      return CircleAvatar(
        radius: radius,
        backgroundColor: scheme.surfaceContainerHighest,
        // The same bytes object for as long as the profile is unchanged, so
        // the decoded image is cached rather than decoded on every build.
        backgroundImage: MemoryImage(picture),
      );
    }
    return CircleAvatar(
      radius: radius,
      backgroundColor: backgroundColor ?? personTone(userId),
      child: Text(
        name.isEmpty ? '?' : name.characters.first.toUpperCase(),
        style: TextStyle(
          color: foregroundColor ?? Colors.white,
          fontWeight: FontWeight.w700,
          fontSize: fontSize ?? radius * 0.85,
          height: 1,
        ),
      ),
    );
  }
}
