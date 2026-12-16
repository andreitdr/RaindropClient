import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import '../theme/tokens.dart';

/// The sheet the conversation is on, lying on the ground the other panes
/// share. It keeps its [inset] inside whatever space it is given, so the
/// layout can put it anywhere in the row.
class PaneSheet extends StatelessWidget {
  const PaneSheet({super.key, required this.child, this.inset = Gap.s});

  final Widget child;
  final double inset;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.all(inset),
    child: Material(
      color: context.surfaces.chat,
      borderRadius: BorderRadius.circular(Corner.sheet),
      clipBehavior: Clip.antiAlias,
      child: child,
    ),
  );
}
