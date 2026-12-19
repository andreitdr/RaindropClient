import 'package:flutter/material.dart';

import '../theme/app_colors.dart';

/// The server rail's large round button ("Add a server", Settings) — and how
/// any button placed in the rail's slot is drawn.
class RailButton extends StatelessWidget {
  const RailButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.iconColor,
    this.outlined = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final Color? iconColor;
  final bool outlined;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: Tooltip(
        message: tooltip,
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: outlined ? Colors.transparent : context.surfaces.raised,
              border: outlined
                  ? Border.all(color: scheme.outline, width: 1.5)
                  : null,
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: Icon(
              icon,
              color:
                  iconColor ??
                  (outlined ? scheme.onSurface : scheme.onSurfaceVariant),
            ),
          ),
        ),
      ),
    );
  }
}
