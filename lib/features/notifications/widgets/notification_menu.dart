import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../core/network/notifications_api.dart';
import '../../../core/theme/app_colors.dart';

/// How long a mute can be set for, as the menu offers it. Null is until the
/// person turns it back on.
const muteDurations = <(String, Duration?)>[
  ('For 15 minutes', Duration(minutes: 15)),
  ('For 1 hour', Duration(hours: 1)),
  ('For 8 hours', Duration(hours: 8)),
  ('For 24 hours', Duration(hours: 24)),
  ('Until I turn it back on', null),
];

/// The person's pick from the mute menu: a duration, or [forever].
class MuteChoice {
  const MuteChoice(this.duration);

  /// Until turned back on.
  static const forever = MuteChoice(null);

  final Duration? duration;
}

/// Asks how long to mute for, in a menu at [globalPosition] (where the menu
/// that led here was). Null when the person dismissed it.
Future<MuteChoice?> showMuteMenu(BuildContext context, Offset globalPosition) {
  final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
  return showMenu<MuteChoice>(
    context: context,
    position: RelativeRect.fromRect(
      globalPosition & Size.zero,
      Offset.zero & overlay.size,
    ),
    items: [
      for (final (label, duration) in muteDurations)
        PopupMenuItem(value: MuteChoice(duration), child: Text(label)),
    ],
  );
}

/// "Unmute", saying until when the mute would otherwise last.
String unmuteLabel(String what, Mute mute) {
  final until = mute.until;
  if (until == null) return 'Unmute $what';
  final local = until.toLocal();
  final now = DateTime.now();
  final sameDay =
      local.year == now.year &&
      local.month == now.month &&
      local.day == now.day;
  final when = sameDay
      ? DateFormat.Hm().format(local)
      : DateFormat.MMMd().add_Hm().format(local);
  return 'Unmute $what (muted until $when)';
}

/// The lamp that says something is unread.
class UnreadDot extends StatelessWidget {
  const UnreadDot({super.key, this.size = 8});

  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: context.surfaces.attention,
      shape: BoxShape.circle,
    ),
  );
}
