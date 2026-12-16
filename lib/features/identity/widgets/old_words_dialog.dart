import 'package:flutter/material.dart';

import '../../../core/crypto/crypto_engine.dart';
import '../../../core/crypto/identity_crypto.dart';
import '../models/recovery_check.dart';

/// Asks for the recovery words that are to stop working. They can be any
/// earlier set, so only their checksum is checked here; each server tells
/// whether they are the ones it knows. Null when the person backs out, and
/// null words when they say they no longer have them, which [canSkip] offers.
Future<({String? words})?> showOldWordsDialog(
  BuildContext context, {
  bool canSkip = false,
}) => showDialog<({String? words})>(
  context: context,
  builder: (_) => _OldWordsDialog(canSkip: canSkip),
);

class _OldWordsDialog extends StatefulWidget {
  const _OldWordsDialog({required this.canSkip});

  final bool canSkip;

  @override
  State<_OldWordsDialog> createState() => _OldWordsDialogState();
}

class _OldWordsDialogState extends State<_OldWordsDialog> {
  final _words = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final words = normalizeRecoveryWords(_words.text);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await IdentityCrypto.seedFromWords(words);
      if (mounted) Navigator.pop(context, (words: words));
    } on CryptoException {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'Those are not 24 valid recovery words. Check for a typo.';
      });
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      widget.canSkip ? 'Your current recovery words' : 'Older recovery words',
    ),
    content: SizedBox(
      width: 420,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            widget.canSkip
                ? 'Type them so that they stop working. Without them you can '
                      'still make new words, but whoever has the old ones can '
                      'use them to replace your identity.'
                : 'Type the 24 words that are to stop working.',
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _words,
            enabled: !_busy,
            autofocus: true,
            minLines: 3,
            maxLines: 5,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              labelText: 'Recovery words',
              border: const OutlineInputBorder(),
              errorText: _error,
              errorMaxLines: 3,
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: _busy ? null : () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      if (widget.canSkip)
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context, (words: null)),
          child: const Text('I don\'t have them'),
        ),
      FilledButton(
        onPressed: _busy ? null : _submit,
        child: const Text('Continue'),
      ),
    ],
  );
}
