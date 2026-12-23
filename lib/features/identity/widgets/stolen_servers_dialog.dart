import 'package:flutter/material.dart';

import '../models/vault.dart';

/// Asks which of the servers a recovered copy lists are the person's own.
/// The copy came from a place the stolen device could have written to, so a
/// server they do not know may be somebody else's. Gives the `host:port` of
/// each one left ticked, or null when they cancel.
Future<Set<String>?> askWhichServersAreYours(
  BuildContext context,
  List<VaultServer> servers,
) => showDialog<Set<String>>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _StolenServersDialog(servers: servers),
);

class _StolenServersDialog extends StatefulWidget {
  const _StolenServersDialog({required this.servers});

  final List<VaultServer> servers;

  @override
  State<_StolenServersDialog> createState() => _StolenServersDialogState();
}

class _StolenServersDialogState extends State<_StolenServersDialog> {
  late final Set<String> _kept = {for (final s in widget.servers) s.key};

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Are these your servers?'),
      content: SizedBox(
        width: 400,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'These servers come from a copy that the stolen device could '
                'have changed. Untick any you do not recognise: your new '
                'authenticator and backup codes are not sent to them.',
              ),
              const SizedBox(height: 8),
              for (final server in widget.servers)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: _kept.contains(server.key),
                  onChanged: (v) => setState(() {
                    if (v ?? false) {
                      _kept.add(server.key);
                    } else {
                      _kept.remove(server.key);
                    }
                  }),
                  title: Text(server.displayName),
                  subtitle: Text(
                    server.removed
                        ? '${server.key}\nRemoved from all your devices'
                        : server.key,
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop({..._kept}),
          child: const Text('Continue'),
        ),
      ],
    );
  }
}
