import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/crypto/totp.dart';
import '../../../core/widgets/adaptive.dart';
import '../controllers/device_sync.dart';
import '../controllers/identity_controller.dart';
import '../controllers/lost_device.dart';
import '../controllers/vault_sync.dart';
import '../models/vault.dart';
import '../screens/replace_identity_screen.dart';
import 'authenticator_dialogs.dart';
import 'device_sync_widgets.dart';
import 'lock_gate.dart';

/// *I lost a device*: which one, removed everywhere at once, then a new
/// authenticator so it cannot add itself back.
Future<void> startLostDevice(BuildContext context, WidgetRef ref) async {
  final own = await ref.read(installIdProvider.future);
  if (!context.mounted) return;
  final others = [
    for (final device in ref.read(vaultProvider).activeDevices)
      if (device.installId != own) device,
  ];
  final choice = await showDialog<_LostChoice>(
    context: context,
    builder: (_) => _WhichDeviceDialog(devices: others),
  );
  if (choice == null || !context.mounted) return;
  if (!await confirmUnlock(context, ref, reason: 'Remove a lost device')) {
    return;
  }
  if (!context.mounted) return;

  final results = await _busy(
    context,
    'Signing it out…',
    () => ref.read(lostDeviceProvider.notifier).remove(choice.installId),
  );
  if (!context.mounted) return;
  final lockOut = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => LostDeviceResultDialog(results: results, lockedOut: false),
  );
  if (lockOut == true && context.mounted) await finishLostDevice(context, ref);
}

/// The second half: the new authenticator, or — once there is one — the
/// servers that could not be reached before.
Future<void> finishLostDevice(BuildContext context, WidgetRef ref) async {
  if (ref.read(lostDeviceProvider) == null) return;
  final controller = ref.read(lostDeviceProvider.notifier);

  final List<LostDeviceResult> results;
  final replaced = await controller.holdsReplacement();
  if (!context.mounted) return;
  if (replaced) {
    results = await _busy(context, 'Trying again…', controller.retry);
  } else {
    final secret = await showDialog<Uint8List>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const AuthenticatorDialog(),
    );
    if (secret == null || !context.mounted) return;
    final codes = Totp.newBackupCodes();
    results = await _busy(
      context,
      'Locking it out…',
      () => controller.lockOut(secret, codes),
    );
    if (!context.mounted) return;
    final servers = [
      for (final s in await ref.read(vaultProvider.notifier).activeAndListed())
        s.key,
    ]..sort();
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => BackupCodesDialog(codes: codes, servers: servers),
    );
  }
  if (!context.mounted || results.isEmpty) return;
  final replace = await showDialog<bool>(
    context: context,
    builder: (_) => LostDeviceResultDialog(results: results, lockedOut: true),
  );
  if (replace == true && context.mounted) openReplaceIdentity(context);
}

/// Opens [ReplaceIdentityScreen] for this device's own identity.
void openReplaceIdentity(BuildContext context) => Navigator.of(
  context,
).push(MaterialPageRoute<void>(builder: (_) => const ReplaceIdentityScreen()));

Future<T> _busy<T>(
  BuildContext context,
  String text,
  Future<T> Function() work,
) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  final route = DialogRoute<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => PopScope(
      canPop: false,
      child: AlertDialog(
        content: Row(
          children: [
            const AdaptiveActivityIndicator(),
            const SizedBox(width: 16),
            Expanded(child: Text(text)),
          ],
        ),
      ),
    ),
  );
  navigator.push(route);
  try {
    return await work();
  } finally {
    if (route.isActive) navigator.removeRoute(route);
  }
}

class _LostChoice {
  const _LostChoice(this.installId);

  /// Null for every device but this one.
  final String? installId;
}

class _WhichDeviceDialog extends ConsumerWidget {
  const _WhichDeviceDialog({required this.devices});

  final List<VaultDevice> devices;

  /// What goes with [device], said before it is chosen.
  Widget? _others(WidgetRef ref, VaultDevice device) {
    final others = describeIntroduced(
      ref.watch(deviceSyncProvider.select((sync) => sync.approved)),
      ref.watch(vaultProvider),
      device.installId,
    );
    return others == null ? null : Text(others);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) => AlertDialog(
    title: const Text('Which device did you lose?'),
    content: SizedBox(
      width: 420,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'It is signed out of every server this device can reach. You '
              'then set up a new authenticator, which your other devices '
              'stop holding.',
            ),
            const SizedBox(height: 12),
            for (final device in devices)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(device.name),
                subtitle: _others(ref, device),
                onTap: () =>
                    Navigator.pop(context, _LostChoice(device.installId)),
              ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Every device but this one'),
              subtitle: const Text(
                'The safest choice if you are not sure. Pair the ones you '
                'still have again afterwards.',
              ),
              onTap: () => Navigator.pop(context, const _LostChoice(null)),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
    ],
  );
}

/// What happened on each server. Before the device is [lockedOut] it pops
/// true for going on to the new authenticator; afterwards, for replacing the
/// identity too.
class LostDeviceResultDialog extends StatelessWidget {
  const LostDeviceResultDialog({
    super.key,
    required this.results,
    required this.lockedOut,
  });

  final List<LostDeviceResult> results;
  final bool lockedOut;

  static String describe(LostDeviceResult result) {
    if (result.failure != null) {
      return 'Not done yet: ${result.failure} It is tried again when this '
          'device next reaches it.';
    }
    final removed = switch (result.removed) {
      0 => 'It was not signed in there.',
      1 => 'Signed out.',
      final n => '$n devices signed out.',
    };
    return switch (result.unidentified) {
      0 => removed,
      final n =>
        '$removed $n other device(s) could not be told apart, and the lost '
            'one may be among them.',
    };
  }

  @override
  Widget build(BuildContext context) {
    final unsure = results.any((r) => r.unidentified > 0);
    return AlertDialog(
      title: Text(lockedOut ? 'Lost device cut off' : 'One more step'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!lockedOut)
                const Text(
                  'The lost device knows your current authenticator and could '
                  'add itself back. Set up a new one now to stop that.',
                ),
              for (final result in results)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    result.failure == null && result.unidentified == 0
                        ? Icons.check_circle_outline
                        : Icons.error_outline,
                  ),
                  title: Text(result.server.displayName),
                  subtitle: Text(describe(result)),
                ),
              if (unsure)
                const Text(
                  'To be sure, choose I lost a device again and remove every '
                  'device but this one.',
                ),
              if (lockedOut) ...[
                const SizedBox(height: 8),
                const Text(
                  'Was it unlocked when it was taken? Then whoever has it '
                  'also holds your identity. Replace that as well.',
                ),
              ],
            ],
          ),
        ),
      ),
      actions: lockedOut
          ? [
              TextButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Replace my identity'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Done'),
              ),
            ]
          : [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Later'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Set up a new authenticator'),
              ),
            ],
    );
  }
}
