import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/crypto/crypto_engine.dart';
import '../../../core/crypto/identity_crypto.dart';
import '../../../core/crypto/totp.dart';
import '../../../core/models/server_profile.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/storage/identity_store.dart';
import '../../../core/theme/theme_controller.dart';
import '../../../core/widgets/adaptive.dart';
import '../../security/widgets/recovery_words_dialog.dart';
import '../../servers/controllers/servers_controller.dart';
import '../../servers/controllers/session_controller.dart';
import '../controllers/identity_controller.dart';
import '../controllers/identity_replacement.dart';
import '../controllers/vault_sync.dart';
import '../device_sign_in.dart';
import '../models/identity_replacement.dart';
import '../models/recovery_check.dart';
import '../models/vault.dart';
import '../widgets/authenticator_dialogs.dart';
import '../widgets/lock_gate.dart';

/// What the recovery words brought back on a device that had no identity:
/// the old one, as far as it could be had, to be replaced at once.
class RecoveredAccount {
  const RecoveredAccount({required this.words, this.root, required this.vault});

  final String words;

  /// Null when the server no longer has it: a stolen device can overwrite
  /// the copy there. The words are enough.
  final Uint8List? root;
  final Vault vault;
}

/// Replacing the person's identity after a device was stolen while unlocked.
/// The old words and, for an account with an authenticator, a code; then new
/// words and a new authenticator, both confirmed before anything changes;
/// then each server in turn.
///
/// With [recovered] the person has no device left and came here from their
/// words; otherwise this device's own identity is replaced.
class ReplaceIdentityScreen extends ConsumerStatefulWidget {
  const ReplaceIdentityScreen({super.key, this.recovered});

  final RecoveredAccount? recovered;

  @override
  ConsumerState<ReplaceIdentityScreen> createState() =>
      _ReplaceIdentityScreenState();
}

class _ReplaceIdentityScreenState extends ConsumerState<ReplaceIdentityScreen> {
  final _words = TextEditingController();
  final _code = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _words.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _start(ClientIdentity? current) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    String? error;
    try {
      error = await _replace(current);
    } on NoServerToReplaceOn {
      error = _noServer;
    } on CryptoException catch (e) {
      error = e.kind == CryptoErrorKind.malformed
          ? 'Those are not 24 valid recovery words. Check for a typo.'
          : e.message;
    } on Object catch (e) {
      error = 'Could not replace your identity: $e';
    }
    if (mounted) {
      setState(() {
        _busy = false;
        _error = error;
      });
    }
  }

  static const _noServer =
      'There is no server on this device, so there is nowhere to replace your '
      'identity. Add your servers back first.';

  /// Returns what to tell the person when it stopped before anything changed.
  Future<String?> _replace(ClientIdentity? current) async {
    final recovered = widget.recovered;
    final Vault vault = recovered?.vault ?? ref.read(vaultProvider);
    // `begin` refuses it too, but the person would have new words by then.
    if (!ref.read(vaultProvider.notifier).hasServersWith(vault)) {
      return _noServer;
    }
    final words = recovered?.words ?? normalizeRecoveryWords(_words.text);
    if (words.split(' ').length != 24) return 'Enter all 24 words.';
    final oldSeed = await IdentityCrypto.seedFromWords(words);
    if (recovered == null &&
        current != null &&
        !await recoveryWordsMatch(current, words) &&
        !await _guardAnyServer(oldSeed)) {
      return 'None of your servers knows those words. Use the ones you saved '
          'last, or the set before them.';
    }
    if (!mounted) return null;
    if (recovered == null &&
        !await confirmUnlock(context, ref, reason: 'Replace your identity')) {
      return null;
    }
    if (!mounted) return null;

    const nothingChanged =
        'Nothing has changed. Your old recovery words still work, and the '
        'new ones do not.';
    // What this device lists counts too: another device may have removed a
    // server that is kept here, and the account is still there.
    final servers = {
      ...vault.activeServers.map((s) => s.key),
      for (final s in await ref.read(vaultProvider.notifier).activeAndListed())
        s.key,
    }.toList()..sort();
    final root = await IdentityCrypto.newRoot();
    final recovery = await IdentityCrypto.newRecoveryKey();
    if (!mounted) return null;
    await showRecoveryWordsDialog(context, recovery.words, servers: servers);
    if (!mounted) return null;

    final secret = await showDialog<Uint8List>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const AuthenticatorDialog(),
    );
    if (!mounted) return null;
    if (secret == null) return nothingChanged;
    final backupCodes = Totp.newBackupCodes();
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => BackupCodesDialog(codes: backupCodes, servers: servers),
    );
    if (!mounted) return null;

    final confirmed = await showAdaptiveConfirm(
      context,
      title: 'Replace your identity now?',
      message:
          'Every other device is signed out and has to be paired again, and '
          'your contacts are told that your security key changed. Your old '
          'recovery words and authenticator stop working. This cannot be '
          'undone.',
      confirmLabel: 'Replace',
      destructive: true,
    );
    if (!confirmed) return nothingChanged;

    await ref
        .read(identityReplacementProvider.notifier)
        .begin(
          words: words,
          next: ClientIdentity(
            root: root,
            recoverySeed: recovery.seed,
            recoveryUpdatedAtMs: DateTime.now().millisecondsSinceEpoch,
            recoveryRecipient: recovery.recipient,
            authenticatorSecret: secret,
          ),
          backupCodes: backupCodes,
          oldRoot: recovered == null ? current?.root : recovered.root,
          oldAuthenticator: recovered == null
              ? current?.authenticatorSecret
              : null,
          code: _code.text.trim(),
          vault: vault,
        );
    return null;
  }

  /// Whether some server's recovery authority belongs to [seed]: the words
  /// are an earlier set, made before the current ones.
  Future<bool> _guardAnyServer(Uint8List seed) async {
    for (final server in ref.read(serversControllerProvider)) {
      try {
        final session = await ref
            .read(serverSessionProvider(server.id).future)
            .timeout(const Duration(seconds: 8));
        final key = ref
            .read(vaultProvider)
            .servers['${server.host}:${server.port}']
            ?.identityKey;
        if (session == null || key == null) continue;
        await session.e2eeApi.recoveryAuthority(
          await IdentityCrypto.authorityLookupId(seed, key),
        );
        return true;
      } on ApiException {
        // Not there, or not reachable: the others may know them.
      } on Exception {
        // It did not answer in time.
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final identity = ref.watch(identityProvider).valueOrNull;
    final replacement = ref.watch(identityReplacementProvider).valueOrNull;
    final showProgress = replacement != null && !_busy;
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(title: const Text('Replace my identity')),
        body: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: showProgress
                  ? ReplacementProgress(
                      replacement: replacement,
                      onDone: () async {
                        final navigator = Navigator.of(context);
                        await ref
                            .read(identityReplacementProvider.notifier)
                            .dismiss();
                        if (!navigator.mounted) return;
                        navigator.popUntil((route) => route.isFirst);
                      },
                    )
                  : _form(context, identity),
            ),
          ),
        ),
      ),
    );
  }

  /// The servers the account would keep the old identity on: hidden here, or
  /// removed from all the person's devices, and not listed here. By name and
  /// address when the vault knows a name, sorted, each once.
  List<String> _leftOut() {
    final listed = {
      for (final s in ref.watch(serversControllerProvider))
        '${s.host}:${s.port}',
    };
    final vault = ref.watch(vaultProvider);
    final keys = {
      ...ref.watch(appPrefsProvider).hiddenServers,
      for (final s in vault.servers.values)
        if (s.removed) s.key,
    }..removeAll(listed);
    final named = [
      for (final key in keys)
        switch (vault.servers[key]) {
          final entry?
              when entry.displayName.isNotEmpty &&
                  entry.displayName != entry.host =>
            '${entry.displayName} ($key)',
          _ => key,
        },
    ]..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return named;
  }

  Widget _form(BuildContext context, ClientIdentity? identity) {
    final theme = Theme.of(context);
    final needsCode =
        widget.recovered != null || identity?.authenticatorSecret == null;
    final left = widget.recovered == null ? _leftOut() : const <String>[];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Use this if a device was stolen while it was unlocked. Whoever '
          'has it holds your identity for good, and signing it out does not '
          'take that back. This gives you a new one on every server. You '
          'keep your accounts, names and roles.',
          style: theme.textTheme.bodyMedium,
        ),
        const SizedBox(height: 12),
        Text(
          'What the stolen device has already read stays on it.',
          style: theme.textTheme.bodySmall,
        ),
        if (left.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(
            'Not on this device: ${left.join(', ')}. Your account there '
            'would keep the old identity, and whoever has the stolen device '
            'could still use it. If you still use one, add the server back '
            'before you go on.',
            style: theme.textTheme.bodyMedium,
          ),
        ],
        const SizedBox(height: 20),
        if (widget.recovered == null)
          TextField(
            controller: _words,
            enabled: !_busy,
            minLines: 3,
            maxLines: 5,
            autocorrect: false,
            enableSuggestions: false,
            decoration: const InputDecoration(
              labelText: 'Current recovery words',
              border: OutlineInputBorder(),
            ),
          ),
        if (needsCode) ...[
          const SizedBox(height: 12),
          TextField(
            controller: _code,
            enabled: !_busy,
            autocorrect: false,
            decoration: const InputDecoration(
              labelText: 'Backup code or authenticator code',
              helperText:
                  'Leave empty if you never set up an authenticator. A '
                  'backup code is better: the other kind lapses while you '
                  'save your new words.',
              helperMaxLines: 3,
              border: OutlineInputBorder(),
            ),
          ),
        ],
        if (_error != null) ...[
          const SizedBox(height: 16),
          Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
        ],
        const SizedBox(height: 24),
        FilledButton(
          onPressed: _busy ? null : () => _start(identity),
          child: _busy
              ? const SizedBox(
                  height: 20,
                  width: 20,
                  child: AdaptiveActivityIndicator(size: 18),
                )
              : const Text('Continue'),
        ),
      ],
    );
  }
}

/// How far the replacement is, server by server.
class ReplacementProgress extends ConsumerWidget {
  const ReplacementProgress({
    super.key,
    required this.replacement,
    required this.onDone,
  });

  final IdentityReplacement replacement;
  final VoidCallback onDone;

  static String describe(ReplacementStatus status, ApiException? failure) =>
      switch (status) {
        ReplacementStatus.done => 'Replaced. Your old identity is shut out.',
        ReplacementStatus.unsupported =>
          'Not protected: this server is too old to replace an identity. '
              'Use I lost a device to sign the stolen device out there, and '
              'ask whoever runs it to update it.',
        ReplacementStatus.refused =>
          'Not protected: these recovery words do not guard your account '
              'here. Try an earlier set, or ask whoever runs the server for '
              'a claim code.',
        ReplacementStatus.pending when failure == null =>
          'Waiting to reach it. It is done as soon as this device does.',
        ReplacementStatus.pending when needsAuthenticatorCode(failure!.code) =>
          'Needs a code from your old authenticator, or an old backup code. '
              'Open the server to enter it.',
        ReplacementStatus.pending => 'Not yet: ${failure!.message}',
      };

  Future<void> _tryWords(
    BuildContext context,
    WidgetRef ref,
    ServerProfile server,
  ) async {
    final words = await showDialog<String>(
      context: context,
      builder: (_) => _OtherWordsDialog(server: server.displayName),
    );
    if (words == null) return;
    await ref
        .read(identityReplacementProvider.notifier)
        .tryWords(server.id, words);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final controller = ref.read(identityReplacementProvider.notifier);
    final finished = replacement.isFinished;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          finished
              ? 'You have a new identity. Pair your other devices again, and '
                    'tell the people you talk to that your security key '
                    'changed because of this.'
              : 'You have a new identity, and your servers are taking it on. '
                    'You can leave this page: it carries on by itself.',
          style: theme.textTheme.bodyMedium,
        ),
        const SizedBox(height: 16),
        for (final server in ref.watch(serversControllerProvider))
          if (replacement.servers[server.id] case final status?)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(switch (status) {
                ReplacementStatus.done => Icons.check_circle_outline,
                ReplacementStatus.pending => Icons.hourglass_empty,
                _ => Icons.error_outline,
              }),
              title: Text(server.displayName),
              subtitle: Text(
                describe(
                  status,
                  // Watching the session is also what has it open.
                  switch (ref.watch(serverSessionProvider(server.id)).error) {
                        final ApiException e => e,
                        _ => null,
                      } ??
                      ref.watch(signInFailureProvider(server.id)),
                ),
              ),
              trailing: status == ReplacementStatus.refused
                  ? TextButton(
                      onPressed: () => _tryWords(context, ref, server),
                      child: const Text('Other words'),
                    )
                  : null,
            ),
        const SizedBox(height: 24),
        if (finished)
          FilledButton(onPressed: onDone, child: const Text('Done'))
        else ...[
          FilledButton(
            onPressed: controller.retry,
            child: const Text('Try again now'),
          ),
          const SizedBox(height: 8),
          TextButton(
            onPressed: () =>
                Navigator.of(context).popUntil((route) => route.isFirst),
            child: const Text('Close'),
          ),
        ],
      ],
    );
  }
}

class _OtherWordsDialog extends StatefulWidget {
  const _OtherWordsDialog({required this.server});

  final String server;

  @override
  State<_OtherWordsDialog> createState() => _OtherWordsDialogState();
}

class _OtherWordsDialogState extends State<_OtherWordsDialog> {
  final _words = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final words = normalizeRecoveryWords(_words.text);
    try {
      await IdentityCrypto.seedFromWords(words);
      if (mounted) Navigator.pop(context, words);
    } on CryptoException {
      if (mounted) {
        setState(() => _error = 'Those are not 24 valid recovery words.');
      }
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Words for ${widget.server}'),
    content: SizedBox(
      width: 420,
      child: TextField(
        controller: _words,
        autofocus: true,
        minLines: 3,
        maxLines: 5,
        autocorrect: false,
        enableSuggestions: false,
        decoration: InputDecoration(
          labelText: 'An earlier set of recovery words',
          border: const OutlineInputBorder(),
          errorText: _error,
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _submit, child: const Text('Try')),
    ],
  );
}
