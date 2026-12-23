import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/widgets/adaptive.dart';
import '../../settings/widgets/chat_settings_section.dart' show keepLabel;
import '../../voice/controllers/voice_call_controller.dart';
import '../controllers/device_sync.dart';
import '../controllers/vault_questions.dart';

/// Shows [child], and over it, one after the other, what the person's other
/// devices did that would erase messages here ([vaultQuestionsProvider]).
///
/// None of it is urgent, since nothing is erased before the answer. So it waits
/// until this page is in front, with no dialog, menu or other page over it, and
/// until no call is on, which it would cover.
class VaultQuestions extends ConsumerStatefulWidget {
  const VaultQuestions({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<VaultQuestions> createState() => _VaultQuestionsState();
}

class _VaultQuestionsState extends ConsumerState<VaultQuestions> {
  /// From when a question is shown until what was answered is done.
  bool _asking = false;

  /// What there is to ask, once it is known: while it is worked out again, the
  /// last answer to that may be about a vault that has changed since.
  static List<VaultQuestion>? _known(AsyncValue<List<VaultQuestion>> waiting) =>
      switch (waiting) {
        AsyncData(isLoading: false, :final value) => value,
        _ => null,
      };

  @override
  Widget build(BuildContext context) {
    // Each of these may be what the next question waits for.
    final waiting = _known(ref.watch(vaultQuestionsProvider)) ?? const [];
    final inCall = ref.watch(voiceCallProvider.select((call) => call.inCall));
    final arriving = ref.watch(
      deviceSyncProvider.select((sync) => sync.arriving != null),
    );
    final inFront = ModalRoute.isCurrentOf(context) ?? true;
    if (waiting.isNotEmpty && !inCall && !arriving && inFront && !_asking) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _ask());
    }
    return widget.child;
  }

  Future<void> _ask() async {
    // Something else may have opened in the same frame.
    if (!mounted || _asking || ModalRoute.isCurrentOf(context) == false) {
      return;
    }
    final question = _known(ref.read(vaultQuestionsProvider))?.firstOrNull;
    if (question == null) return;

    _asking = true;
    // Outlives this widget, as the answer may.
    final container = ProviderScope.containerOf(context);
    final withdrawn = Completer<void>();
    final watching = container.listen(vaultQuestionsProvider, (_, now) {
      final still = _known(now)?.any(question.isSameAs) ?? true;
      if (!still && !withdrawn.isCompleted) withdrawn.complete();
    });
    try {
      final yes = await _show(question, withdrawn.future);
      // Without an answer it is asked again, unless it was withdrawn.
      if (yes != null) {
        await answerVaultQuestion(container.read, question, yes: yes);
      }
    } finally {
      watching.close();
      _asking = false;
      // On to the next one.
      if (mounted) setState(() {});
    }
  }

  Future<bool?> _show(VaultQuestion question, Future<void> withdrawn) =>
      switch (question) {
        RemoveHereToo(:final server) => showAdaptiveQuestion(
          context,
          title: 'Remove ${server.displayName} here too?',
          message:
              '${server.displayName} was removed on another of your devices. '
              'Removing it here erases its messages from this device. If that '
              'was not you, choose Keep and replace your identity in Settings.',
          confirmLabel: 'Remove',
          declineLabel: 'Keep',
          destructive: true,
          withdrawn: withdrawn,
        ),
        KeepLessHereToo(:final days) => showAdaptiveQuestion(
          context,
          title: 'Keep messages for ${keepLabel(days)} here too?',
          message:
              'You chose this on another of your devices. Messages older than '
              'that are erased from this device.',
          confirmLabel: 'Erase older messages',
          declineLabel: 'Keep them here',
          destructive: true,
          withdrawn: withdrawn,
        ),
      };
}
