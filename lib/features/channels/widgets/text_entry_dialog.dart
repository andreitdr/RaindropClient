import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/widgets/adaptive.dart';

/// Asks for a line of text — a category's name, a channel's topic — and runs
/// [onSubmit] with it, trimmed. Like the channel name dialog it stays open
/// while the request is in flight and when the server refuses it, showing why
/// under the field.
Future<void> showTextDialog(
  BuildContext context, {
  required String title,
  required String label,
  required String confirmLabel,
  required Future<void> Function(String text) onSubmit,
  String initial = '',
  int? maxLength,
  bool allowEmpty = false,
  String? note,
}) => showDialog<void>(
  context: context,
  builder: (_) => _TextEntryDialog(
    title: title,
    label: label,
    confirmLabel: confirmLabel,
    onSubmit: onSubmit,
    initial: initial,
    maxLength: maxLength,
    allowEmpty: allowEmpty,
    note: note,
  ),
);

class _TextEntryDialog extends StatefulWidget {
  const _TextEntryDialog({
    required this.title,
    required this.label,
    required this.confirmLabel,
    required this.onSubmit,
    required this.initial,
    required this.maxLength,
    required this.allowEmpty,
    required this.note,
  });

  final String title;
  final String label;
  final String confirmLabel;
  final Future<void> Function(String text) onSubmit;
  final String initial;
  final int? maxLength;
  final bool allowEmpty;
  final String? note;

  @override
  State<_TextEntryDialog> createState() => _TextEntryDialogState();
}

class _TextEntryDialogState extends State<_TextEntryDialog> {
  late final _controller = TextEditingController(text: widget.initial);
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  bool get _valid => widget.allowEmpty || _controller.text.trim().isNotEmpty;

  Future<void> _submit() async {
    if (!_valid || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onSubmit(_controller.text.trim());
      if (mounted) Navigator.of(context).pop();
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _controller,
              autofocus: true,
              maxLength: widget.maxLength,
              enabled: !_busy,
              decoration: InputDecoration(
                labelText: widget.label,
                errorText: _error,
              ),
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _submit(),
            ),
            if (widget.note case final note?)
              Text(note, style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _valid && !_busy ? _submit : null,
          child: _busy
              ? const SizedBox.square(
                  dimension: 16,
                  child: AdaptiveActivityIndicator(),
                )
              : Text(widget.confirmLabel),
        ),
      ],
    );
  }
}
