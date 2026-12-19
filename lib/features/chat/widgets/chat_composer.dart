import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/tokens.dart';
import '../../channels/models/channel.dart';
import '../../members/models/member.dart';
import '../models/mentions.dart';
import '../models/message.dart';
import 'attachments/file_card.dart';

/// Where a message is written: the text, the files that go with it, and the
/// message it replies to or edits. Writing an `@` offers the members whose name
/// starts with what follows.
class ChatComposer extends StatefulWidget {
  const ChatComposer({
    super.key,
    required this.controller,
    required this.channel,
    required this.label,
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
    this.onChanged,
    this.suggest,
  });

  final TextEditingController controller;
  final Channel channel;

  /// The channel as the person knows it: `#general`, `@alice`.
  final String label;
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

  /// The person wrote something, rather than it being put there for them.
  final ValueChanged<String>? onChanged;

  /// The members to offer for a mention that starts with this; null to offer
  /// none.
  final List<Member> Function(String prefix)? suggest;

  @override
  State<ChatComposer> createState() => _ChatComposerState();
}

class _ChatComposerState extends State<ChatComposer> {
  MentionQuery? _query;
  List<Member> _offered = const [];
  int _selected = 0;

  /// Where the `@` is that the person waved the offers away for.
  int? _dismissed;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_look);
  }

  @override
  void didUpdateWidget(ChatComposer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_look);
      widget.controller.addListener(_look);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_look);
    super.dispose();
  }

  /// Offers members for the mention at the caret, if there is one.
  void _look() {
    final query = MentionQuery.of(widget.controller.value);
    if (query?.start != _dismissed) _dismissed = null;
    final offered =
        query == null || query.start == _dismissed || widget.suggest == null
        ? const <Member>[]
        : widget.suggest!(query.prefix);
    if (offered.isEmpty && _offered.isEmpty) {
      _query = query;
      return;
    }
    // Moving through the offers does not change the text, so anything that
    // does starts them over.
    setState(() {
      if (query?.start != _query?.start || query?.prefix != _query?.prefix) {
        _selected = 0;
      }
      _query = query;
      _offered = offered;
      if (_selected >= offered.length) _selected = 0;
    });
  }

  void _pick(Member member) {
    final query = _query;
    if (query == null) return;
    widget.controller.value = query.complete(member.username);
    widget.focusNode.requestFocus();
    widget.onChanged?.call(widget.controller.text);
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    if (_offered.isNotEmpty) {
      switch (event.logicalKey) {
        case LogicalKeyboardKey.arrowDown:
          setState(() => _selected = (_selected + 1) % _offered.length);
          return KeyEventResult.handled;
        case LogicalKeyboardKey.arrowUp:
          setState(() => _selected = (_selected - 1) % _offered.length);
          return KeyEventResult.handled;
        case LogicalKeyboardKey.enter ||
            LogicalKeyboardKey.numpadEnter ||
            LogicalKeyboardKey.tab:
          _pick(_offered[_selected]);
          return KeyEventResult.handled;
        case LogicalKeyboardKey.escape:
          setState(() {
            _dismissed = _query?.start;
            _offered = const [];
          });
          return KeyEventResult.handled;
      }
    }
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final ChatComposer(:about, :onCancelAbout, :onEditLast, :controller) =
        widget;
    if (event.logicalKey == LogicalKeyboardKey.escape && about != null) {
      onCancelAbout?.call();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowUp &&
        about == null &&
        onEditLast != null &&
        controller.text.isEmpty) {
      onEditLast();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final ChatComposer(
      :controller,
      :channel,
      :sending,
      :onSend,
      :files,
      :onAttach,
      :onRemoveFile,
      :focusNode,
      :about,
      :onCancelAbout,
      :editing,
    ) = widget;

    final scheme = Theme.of(context).colorScheme;

    // The server answers 403 for a channel we may not post in, so ask the
    // permissions it already sent rather than finding out by being refused.
    final canSend = channel.type == ChannelType.text && channel.canSendMessages;

    return SafeArea(
      top: false,
      left: false,
      right: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Gap.m, 0, Gap.m, Gap.m),
        child: ListenableBuilder(
          listenable: focusNode,
          builder: (context, child) => Card(
            margin: EdgeInsets.zero,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(Corner.card),
              side: BorderSide(
                color: focusNode.hasFocus
                    ? scheme.primary
                    : scheme.outlineVariant,
                width: focusNode.hasFocus ? 1.5 : 1,
              ),
            ),
            child: child,
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_offered.isNotEmpty) _offers(context),
                if (about != null)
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
                            filled: false,
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            disabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            contentPadding: EdgeInsets.symmetric(
                              horizontal: onAttach != null && !editing
                                  ? Gap.xs
                                  : Gap.s,
                              vertical: 10,
                            ),
                            hintText: canSend
                                ? 'Message ${widget.label}'
                                : channel.type == ChannelType.text
                                ? "You can't post in ${widget.label}"
                                : 'Only text channels carry messages',
                          ),
                          onChanged: widget.onChanged,
                          onSubmitted: (_) => onSend(),
                          textInputAction: TextInputAction.send,
                        ),
                      ),
                    ),
                    // Filled once there is something to send.
                    ListenableBuilder(
                      listenable: controller,
                      builder: (context, _) {
                        final ready =
                            canSend &&
                            !sending &&
                            (files.isNotEmpty ||
                                controller.text.trim().isNotEmpty);
                        return IconButton(
                          icon: Icon(
                            editing ? Icons.check_rounded : Icons.send_rounded,
                            size: 20,
                          ),
                          tooltip: editing ? 'Save' : 'Send',
                          style: IconButton.styleFrom(
                            backgroundColor: ready ? scheme.primary : null,
                            foregroundColor: ready
                                ? scheme.onPrimary
                                : scheme.onSurfaceVariant,
                          ),
                          onPressed: canSend && !sending ? onSend : null,
                        );
                      },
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

  Widget _offers(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        children: [
          for (final (index, member) in _offered.indexed)
            InkWell(
              key: ValueKey(member.id),
              borderRadius: BorderRadius.circular(Corner.control),
              onTap: () => _pick(member),
              child: Container(
                decoration: BoxDecoration(
                  color: index == _selected
                      ? scheme.primary.withValues(alpha: 0.12)
                      : null,
                  borderRadius: BorderRadius.circular(Corner.control),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                child: Row(
                  children: [
                    Icon(
                      Icons.alternate_email,
                      size: 16,
                      color: scheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        member.username,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (member.presence == PresenceStatus.online)
                      Icon(
                        Icons.circle,
                        size: 8,
                        color: context.surfaces.onlineIndicator,
                        semanticLabel: 'Online',
                      ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
