import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../channels/models/channel.dart';
import '../models/message.dart';
import 'attachments/file_card.dart';

/// Where a message is written: the text, the files that go with it, and the
/// message it replies to or edits.
class ChatComposer extends StatelessWidget {
  const ChatComposer({
    super.key,
    required this.controller,
    required this.channel,
    required this.sending,
    required this.onSend,
    required this.files,
    required this.onAttach,
    required this.onRemoveFile,
    required this.focusNode,
    this.about,
    this.onCancelAbout,
    this.onEditLast,
    this.editing = false,
  });

  final TextEditingController controller;
  final Channel channel;
  final bool sending;
  final VoidCallback onSend;

  /// Files queued for the next message.
  final List<ChatAttachment> files;

  /// Opens the file picker; null when files cannot be added here, which hides
  /// the button.
  final VoidCallback? onAttach;
  final void Function(ChatAttachment file) onRemoveFile;

  final FocusNode focusNode;

  /// What the text is about, shown above it: the message being replied to or
  /// edited. [onCancelAbout] lets go of it.
  final Widget? about;
  final VoidCallback? onCancelAbout;

  /// Edits the last message this account wrote: the up arrow, in an empty
  /// composer.
  final VoidCallback? onEditLast;

  /// The text is a message being edited rather than a new one.
  final bool editing;

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.escape && about != null) {
      onCancelAbout?.call();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowUp &&
        about == null &&
        onEditLast != null &&
        controller.text.isEmpty) {
      onEditLast!();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    // The server answers 403 for a channel we may not post in, so ask the
    // permissions it already sent rather than finding out by being refused.
    final canSend = channel.type == ChannelType.text && channel.canSendMessages;

    return SafeArea(
      top: false,
      left: false,
      right: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (about case final about?)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Row(
                      children: [
                        Expanded(child: about),
                        IconButton(
                          icon: const Icon(Icons.close, size: 18),
                          tooltip: 'Cancel',
                          visualDensity: VisualDensity.compact,
                          onPressed: onCancelAbout,
                        ),
                      ],
                    ),
                  ),
                if (files.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final file in files)
                            PendingFileChip(
                              attachment: file,
                              onRemove: () => onRemoveFile(file),
                            ),
                        ],
                      ),
                    ),
                  ),
                Row(
                  children: [
                    if (onAttach != null && !editing)
                      IconButton(
                        icon: const Icon(Icons.attach_file_rounded),
                        tooltip: 'Add files',
                        onPressed: onAttach,
                      ),
                    Expanded(
                      child: Focus(
                        canRequestFocus: false,
                        skipTraversal: true,
                        onKeyEvent: _onKey,
                        child: TextField(
                          controller: controller,
                          focusNode: focusNode,
                          enabled: canSend,
                          minLines: 1,
                          maxLines: 5,
                          decoration: InputDecoration(
                            border: InputBorder.none,
                            hintText: canSend
                                ? 'Message #${channel.name}'
                                : channel.type == ChannelType.text
                                ? "You can't post in #${channel.name}"
                                : 'Only text channels carry messages',
                          ),
                          onSubmitted: (_) => onSend(),
                          textInputAction: TextInputAction.send,
                        ),
                      ),
                    ),
                    IconButton(
                      icon: Icon(
                        editing ? Icons.check_rounded : Icons.send_rounded,
                      ),
                      tooltip: editing ? 'Save' : 'Send',
                      color: Theme.of(context).colorScheme.primary,
                      onPressed: canSend && !sending ? onSend : null,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
