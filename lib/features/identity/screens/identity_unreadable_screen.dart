import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../controllers/identity_controller.dart';

/// Shown when the keystore would not hand the identity over: the person
/// refused it, say, when macOS asked for their password after an update. This
/// is not a device without an identity, and must not offer to make one: that
/// would replace the one that is there.
class IdentityUnreadableScreen extends ConsumerWidget {
  const IdentityUnreadableScreen({super.key, required this.error});

  final Object error;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Raindrop could not read your identity',
                    style: theme.textTheme.headlineSmall,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Nothing has been changed. If your device asks whether '
                    'Raindrop may use its saved passwords or keychain, allow '
                    'it.',
                    style: theme.textTheme.bodyLarge?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 24),
                  FilledButton(
                    onPressed: () => ref.invalidate(identityProvider),
                    child: const Text('Try again'),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    '$error',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.error,
                    ),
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
