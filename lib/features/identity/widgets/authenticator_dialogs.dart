import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../../core/crypto/totp.dart';
import '../emergency_kit.dart';

/// Makes a new authenticator secret, shows it for an authenticator app to
/// take, and returns it once the person has typed a code that proves the app
/// has it — so a secret nobody's app holds is never enrolled.
class AuthenticatorDialog extends StatefulWidget {
  const AuthenticatorDialog({super.key});

  @override
  State<AuthenticatorDialog> createState() => _AuthenticatorDialogState();
}

class _AuthenticatorDialogState extends State<AuthenticatorDialog> {
  final _secret = Totp.newSecret();
  final _code = TextEditingController();
  bool _wrong = false;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  void _submit() {
    final typed = _code.text.replaceAll(RegExp(r'\s'), '');
    final now = DateTime.now();
    // A code typed just as it changed is still the person's.
    final ok = [
      now,
      now.subtract(const Duration(seconds: Totp.stepSeconds)),
    ].any((at) => Totp.code(_secret, at: at) == typed);
    if (ok) {
      Navigator.pop(context, _secret);
    } else {
      setState(() => _wrong = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final key = Totp.base32(_secret);
    return AlertDialog(
      title: const Text('Set up an authenticator'),
      content: SizedBox(
        width: 360,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Scan this with an authenticator app, or type the key into '
                'it. Then enter the 6-digit code the app shows.',
              ),
              const SizedBox(height: 8),
              Text(
                'If the app is on your phone, losing the phone loses it too. '
                'Keep the backup codes you are shown next somewhere else.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 16),
              Center(
                child: Container(
                  color: Colors.white,
                  padding: const EdgeInsets.all(8),
                  child: QrImageView(
                    data: Totp.provisioningUri(_secret).toString(),
                    size: 180,
                    backgroundColor: Colors.white,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              SelectableText(
                key,
                textAlign: TextAlign.center,
                style: const TextStyle(fontFamily: 'monospace'),
              ),
              TextButton.icon(
                onPressed: () => Clipboard.setData(ClipboardData(text: key)),
                icon: const Icon(Icons.copy, size: 18),
                label: const Text('Copy key'),
              ),
              TextField(
                controller: _code,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: 'Code',
                  errorText: _wrong ? 'That code does not match.' : null,
                ),
                onSubmitted: (_) => _submit(),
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
        FilledButton(onPressed: _submit, child: const Text('Turn on')),
      ],
    );
  }
}

/// Shows the one-time backup codes once.
class BackupCodesDialog extends StatelessWidget {
  const BackupCodesDialog({
    super.key,
    required this.codes,
    required this.servers,
  });

  final List<String> codes;
  final List<String> servers;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Save your backup codes'),
    content: SizedBox(
      width: 360,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Each works once in place of an authenticator code, if you lose '
            'the authenticator and every device. They are not shown again. '
            'Keep them apart from your recovery words.',
          ),
          const SizedBox(height: 12),
          SelectableText(
            codes.join('\n'),
            textAlign: TextAlign.center,
            style: const TextStyle(fontFamily: 'monospace', height: 1.5),
          ),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            children: [
              TextButton.icon(
                onPressed: () =>
                    Clipboard.setData(ClipboardData(text: codes.join('\n'))),
                icon: const Icon(Icons.copy, size: 18),
                label: const Text('Copy'),
              ),
              EmergencyKitButton(
                build: () =>
                    buildEmergencyKit(backupCodes: codes, servers: servers),
              ),
            ],
          ),
        ],
      ),
    ),
    actions: [
      FilledButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('I saved them'),
      ),
    ],
  );
}
