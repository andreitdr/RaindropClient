import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../platform/platform_info.dart';

/// Small widgets that pick a Cupertino or Material control depending on
/// platform. Page transitions and swipe-to-go-back already come for free
/// from Flutter's [Navigator] on iOS/macOS; these cover the spots Flutter
/// doesn't adapt automatically — switches, alerts, and spinners — so the
/// app reads as native chrome rather than a Material app running everywhere.
class AdaptiveSwitch extends StatelessWidget {
  const AdaptiveSwitch({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final bool value;

  /// Null shows the switch disabled.
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    if (isApplePlatform) {
      return CupertinoSwitch(
        value: value,
        // Not the system's green, which here says somebody is online.
        activeTrackColor: Theme.of(context).colorScheme.primary,
        onChanged: onChanged,
      );
    }
    return Switch(value: value, onChanged: onChanged);
  }
}

class AdaptiveActivityIndicator extends StatelessWidget {
  const AdaptiveActivityIndicator({super.key, this.size = 20});

  final double size;

  @override
  Widget build(BuildContext context) {
    if (isApplePlatform) return const CupertinoActivityIndicator();
    return SizedBox(
      width: size,
      height: size,
      child: const CircularProgressIndicator(strokeWidth: 2.4),
    );
  }
}

/// A confirm/cancel dialog styled per platform. Returns true only when the
/// user picks the confirming action.
Future<bool> showAdaptiveConfirm(
  BuildContext context, {
  required String title,
  required String message,
  String confirmLabel = 'Confirm',
  bool destructive = false,
}) async =>
    await _showAdaptive(
      context,
      title: title,
      message: message,
      confirmLabel: confirmLabel,
      cancelLabel: 'Cancel',
      destructive: destructive,
      mustAnswer: false,
    ) ??
    false;

/// [showAdaptiveConfirm] for a question the app raises by itself, where no is
/// an answer too ([declineLabel]): only its two buttons close it, not a click
/// beside it, Escape or Android's back button. Null when it went away without
/// an answer, as it does once [withdrawn] completes, or when something more
/// urgent opens over it.
Future<bool?> showAdaptiveQuestion(
  BuildContext context, {
  required String title,
  required String message,
  required String confirmLabel,
  required String declineLabel,
  bool destructive = false,
  Future<void>? withdrawn,
}) => _showAdaptive(
  context,
  title: title,
  message: message,
  confirmLabel: confirmLabel,
  cancelLabel: declineLabel,
  destructive: destructive,
  mustAnswer: true,
  withdrawn: withdrawn,
);

Future<bool?> _showAdaptive(
  BuildContext context, {
  required String title,
  required String message,
  required String confirmLabel,
  required String cancelLabel,
  required bool destructive,
  required bool mustAnswer,
  Future<void>? withdrawn,
}) {
  BuildContext? shown;
  void withdraw() {
    final dialog = shown;
    if (dialog == null || !dialog.mounted) return;
    final route = ModalRoute.of(dialog);
    // Not popped: something else may be on top of it.
    if (route != null && route.isActive) Navigator.removeRoute(dialog, route);
  }

  void onBuild(BuildContext dialog) {
    shown = dialog;
    if (mustAnswer && ModalRoute.isCurrentOf(dialog) == false) {
      WidgetsBinding.instance.addPostFrameCallback((_) => withdraw());
    }
  }

  withdrawn?.then((_) => withdraw());

  if (isApplePlatform) {
    return showCupertinoDialog<bool>(
      context: context,
      builder: (ctx) {
        onBuild(ctx);
        return PopScope(
          canPop: !mustAnswer,
          child: CupertinoAlertDialog(
            title: Text(title),
            content: Text(message),
            actions: [
              CupertinoDialogAction(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(cancelLabel),
              ),
              CupertinoDialogAction(
                isDestructiveAction: destructive,
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(confirmLabel),
              ),
            ],
          ),
        );
      },
    );
  }

  return showDialog<bool>(
    context: context,
    barrierDismissible: !mustAnswer,
    builder: (ctx) {
      onBuild(ctx);
      return PopScope(
        canPop: !mustAnswer,
        child: AlertDialog(
          title: Text(title),
          content: Text(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(cancelLabel),
            ),
            FilledButton(
              style: destructive
                  ? FilledButton.styleFrom(
                      backgroundColor: Theme.of(ctx).colorScheme.error,
                    )
                  : null,
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(confirmLabel),
            ),
          ],
        ),
      );
    },
  );
}
