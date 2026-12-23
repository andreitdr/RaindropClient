import 'package:flutter/material.dart';

/// Asks for one line of text. Null when the person cancels. With [scan], it
/// can be read from a code by the camera instead.
Future<String?> askForText(
  BuildContext context, {
  required String title,
  required String label,
  required String action,
  String initial = '',
  Future<String?> Function()? scan,
}) => showDialog<String>(
  context: context,
  builder: (_) => _TextPrompt(
    title: title,
    label: label,
    action: action,
    initial: initial,
    scan: scan,
  ),
);

class _TextPrompt extends StatefulWidget {
  const _TextPrompt({
    required this.title,
    required this.label,
    required this.action,
    required this.initial,
    required this.scan,
  });

  final String title;
  final String label;
  final String action;
  final String initial;
  final Future<String?> Function()? scan;

  @override
  State<_TextPrompt> createState() => _TextPromptState();
}

class _TextPromptState extends State<_TextPrompt> {
  /// The dialog's own: it goes on being drawn for a moment after it has been
  /// answered, while it fades and the keyboard goes down.
  late final _controller = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _scan() async {
    final scanned = await widget.scan!();
    if (scanned != null && mounted) Navigator.pop(context, scanned);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text(widget.title),
    content: TextField(
      controller: _controller,
      autofocus: true,
      autocorrect: false,
      decoration: InputDecoration(
        labelText: widget.label,
        suffixIcon: widget.scan == null
            ? null
            : IconButton(
                tooltip: 'Scan',
                icon: const Icon(Icons.qr_code_scanner),
                onPressed: _scan,
              ),
      ),
      onSubmitted: (value) => Navigator.pop(context, value),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, _controller.text),
        child: Text(widget.action),
      ),
    ],
  );
}
