import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../controllers/profiles.dart';

/// A member's picture when this device can open their profile, otherwise the
/// first letter of [name] — which is what everybody sees of somebody whose
/// message they have not read yet.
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

  /// Behind the initial; the theme's primary colour by default.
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
      backgroundColor: backgroundColor ?? scheme.primary,
      child: Text(
        name.isEmpty ? '?' : name.characters.first.toUpperCase(),
        style: TextStyle(
          color: foregroundColor ?? scheme.onPrimary,
          fontWeight: FontWeight.w700,
          fontSize: fontSize,
        ),
      ),
    );
  }
}
