import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/platform/platform_info.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/widgets/adaptive.dart';
import '../../../core/widgets/adaptive_sheet.dart';
import '../../members/widgets/member_avatar.dart';
import '../../notifications/controllers/message_notifier.dart';
import '../../servers/controllers/user_lookup.dart';
import '../controllers/chat_controller.dart';
import '../controllers/pins.dart';
import '../models/message.dart';
import '../models/message_updates.dart';
import 'attachments/attachment_previews.dart';
import 'emoji_picker.dart';
import 'message_body.dart';
import 'message_reactions.dart';

/// One message in the timeline, and everything that can be done with it: from
/// a toolbar under the pointer on a desktop, from a long press on touch.
class MessageRow extends ConsumerStatefulWidget {
  const MessageRow({
    super.key,
    required this.scope,
    required this.message,
    required this.currentUserId,
    required this.canDelete,
    this.canReact = false,
    this.canPin = false,
    this.onReply,
    this.onEdit,
    this.repliedTo,
    this.highlighted = false,
    this.continuation = false,
  });

  final ChatScope scope;
  final ChatMessage message;

  /// Who is signed in.
  final String? currentUserId;

  /// Whether this account may delete this message — see [canDeleteMessage].
  final bool canDelete;

  /// Whether this account may react to it.
  final bool canReact;

  /// Whether this account may pin and unpin it.
  final bool canPin;

  /// Starts a reply to it, or an edit of it; null where this account may not.
  final VoidCallback? onReply;
  final VoidCallback? onEdit;

  /// The message this one replies to, if the timeline holds it.
  final ChatMessage? repliedTo;

  /// Lit up: the message the channel was opened at.
  final bool highlighted;

  /// Goes on from the message above it (`continuesPrevious`), so its author's
  /// picture and name are not said again. Its time shows under the pointer, and
  /// in the sheet on touch.
  final bool continuation;

  @override
  ConsumerState<MessageRow> createState() => _MessageRowState();
}

enum _MessageAction { react, reply, edit, copy, pin, unpin, delete, report }

class _MessageRowState extends ConsumerState<MessageRow> {
  bool _hovered = false;

  /// While the emoji are open the toolbar stays, wherever the pointer goes.
  bool _picking = false;
  final _emojiMenu = MenuController();

  ChatMessage get _message => widget.message;

  ChatController get _chat => ref.read(chatProvider(widget.scope).notifier);

  /// Somebody else's encrypted message that carries its author's attestation.
  bool get _canReport =>
      _message.reportable && _message.authorId != widget.currentUserId;

  /// For build only: it watches.
  bool get _pinned => ref.watch(
    pinnedIdsProvider(widget.scope).select((ids) => ids.contains(_message.id)),
  );

  Future<void> _setPinned(bool pinned) async {
    final pins = ref.read(pinsProvider(widget.scope).notifier);
    try {
      pinned ? await pins.pin(_message.id) : await pins.unpin(_message.id);
    } on ApiException catch (e) {
      if (mounted) _showError(e.message);
    }
  }

  bool get _hasActions =>
      widget.canPin ||
      widget.canDelete ||
      widget.canReact ||
      widget.onReply != null ||
      widget.onEdit != null ||
      _canReport;

  /// Touch has no hover, so a message's actions live behind a long press.
  /// Only a message that is really on the server has any: there is nothing
  /// to copy or delete on a tombstone, or on one still being sent.
  bool get _hasSheet =>
      !isDesktopPlatform &&
      !_message.deleted &&
      _message.status == MessageStatus.sent;

  void _showError(String message) =>
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));

  /// A sheet on a phone; on a tablet a popover where the finger pressed.
  Future<void> _openSheet(Offset at) async {
    final pinned = ref
        .read(pinnedIdsProvider(widget.scope))
        .contains(_message.id);
    final anchor = at & Size.zero;
    final picked = await showAdaptiveSheet<Object>(
      context,
      anchor: anchor,
      maxWidth: 360,
      contentPadding: const EdgeInsets.only(top: 8, bottom: 8),
      builder: (sheetContext) {
        final scheme = Theme.of(sheetContext).colorScheme;
        void pick(Object choice) => Navigator.pop(sheetContext, choice);
        ListTile tile(
          IconData icon,
          String title,
          _MessageAction action, {
          Color? color,
        }) => ListTile(
          leading: Icon(icon, color: color),
          title: Text(title, style: TextStyle(color: color)),
          onTap: () => pick(action),
        );
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.only(bottom: Gap.s),
                child: Text(
                  DateFormat.yMMMd().add_Hm().format(_message.sentAt.toLocal()),
                  style: Theme.of(sheetContext).textTheme.labelSmall
                      ?.copyWith(color: scheme.onSurfaceVariant),
                ),
              ),
              if (widget.canReact)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      for (final emoji in quickReactions)
                        EmojiButton(emoji: emoji, onPicked: pick),
                      IconButton(
                        icon: const Icon(Icons.add_reaction_outlined),
                        tooltip: 'More reactions',
                        onPressed: () => pick(_MessageAction.react),
                      ),
                    ],
                  ),
                ),
              if (widget.onReply != null)
                tile(Icons.reply, 'Reply', _MessageAction.reply),
              if (widget.onEdit != null)
                tile(Icons.edit_outlined, 'Edit message', _MessageAction.edit),
              if (_message.text != null)
                tile(Icons.copy_outlined, 'Copy text', _MessageAction.copy),
              if (widget.canPin)
                pinned
                    ? tile(
                        Icons.push_pin,
                        'Unpin message',
                        _MessageAction.unpin,
                      )
                    : tile(
                        Icons.push_pin_outlined,
                        'Pin message',
                        _MessageAction.pin,
                      ),
              if (_canReport)
                tile(
                  Icons.flag_outlined,
                  'Report message',
                  _MessageAction.report,
                ),
              if (widget.canDelete)
                tile(
                  Icons.delete_outline,
                  'Delete message',
                  _MessageAction.delete,
                  color: scheme.error,
                ),
            ],
          ),
        );
      },
    );
    if (!mounted) return;

    switch (picked) {
      case final String emoji:
        await _react(emoji);
      case _MessageAction.react:
        final emoji = await pickEmoji(context, anchor: anchor);
        if (emoji != null && mounted) await _react(emoji);
      case _MessageAction.reply:
        widget.onReply?.call();
      case _MessageAction.edit:
        widget.onEdit?.call();
      case _MessageAction.copy:
        await Clipboard.setData(ClipboardData(text: _message.text ?? ''));
      case _MessageAction.pin:
        await _setPinned(true);
      case _MessageAction.unpin:
        await _setPinned(false);
      case _MessageAction.delete:
        await _delete();
      case _MessageAction.report:
        await _report(_message.edits.lastOrNull);
    }
  }

  Future<void> _react(String emoji) async {
    try {
      await _chat.toggleReaction(_message, emoji);
    } on ApiException catch (e) {
      if (mounted) _showError(e.message);
    }
  }

  /// Reports what the message says now, or what [edit] made it say.
  Future<void> _report(ChatUpdate? edit) async {
    final withFiles =
        _message.attachments.isNotEmpty &&
        await ref
            .read(reportsRevealFilesProvider(widget.scope.serverId).future)
            .catchError((_) => false);
    if (!mounted) return;
    final reasonController = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Report message?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              withFiles
                  ? 'This message is end-to-end encrypted, so the server cannot '
                        'read it. Reporting it shows its text and files to this '
                        'server\'s administrators, with proof that its author '
                        'sent it. The files are kept for them even if the '
                        'message is deleted, until a week after the report is '
                        'closed.'
                  : 'This message is end-to-end encrypted, so the server cannot '
                        'read it. Reporting it shows its text to this server\'s '
                        'administrators, with proof that its author sent it.',
            ),
            const SizedBox(height: 12),
            TextField(
              controller: reasonController,
              maxLength: 500,
              decoration: const InputDecoration(labelText: 'Reason (optional)'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Report'),
          ),
        ],
      ),
    );
    final reason = reasonController.text.trim();
    reasonController.dispose();
    if (confirmed != true || !mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    try {
      await _chat.report(
        _message,
        edit: edit,
        reason: reason.isEmpty ? null : reason,
        revealFiles: withFiles,
      );
      messenger.showSnackBar(
        const SnackBar(content: Text('Reported to the administrators.')),
      );
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _delete() async {
    final confirmed = await showAdaptiveConfirm(
      context,
      title: 'Delete message?',
      // The server archives deleted text only for messages it could read:
      // an end-to-end encrypted one leaves nothing behind but a report's copy.
      message: _message.security == MessageSecurity.plaintext
          ? 'This deletes the message for everyone. The server owner keeps a '
                'copy, because it was sent before end-to-end encryption.'
          : 'This deletes the message for everyone. It was end-to-end '
                'encrypted, so nobody keeps a copy on the server, unless '
                'somebody reported it to the administrators.',
      confirmLabel: 'Delete',
      destructive: true,
    );
    if (!confirmed || !mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    try {
      await _chat.delete(_message.id);
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  /// What the message said before each edit, oldest first.
  Future<void> _showEdits() async {
    final reported = await showDialog<({ChatUpdate? edit})>(
      context: context,
      builder: (dialogContext) {
        Widget version(DateTime at, String? text, ChatUpdate? edit) => ListTile(
          contentPadding: EdgeInsets.zero,
          title: SelectableText(text ?? 'Cannot be read on this device'),
          subtitle: Text(DateFormat.yMMMd().add_Hm().format(at.toLocal())),
          trailing:
              _message.authorId != widget.currentUserId &&
                  (edit == null ? _message.attestation : edit.attestation) !=
                      null
              ? IconButton(
                  icon: const Icon(Icons.flag_outlined, size: 18),
                  tooltip: 'Report this version',
                  onPressed: () => Navigator.pop(dialogContext, (edit: edit)),
                )
              : null,
        );
        return AlertDialog(
          title: const Text('Edit history'),
          content: SizedBox(
            width: 420,
            child: ListView(
              shrinkWrap: true,
              children: [
                version(_message.sentAt, _message.content, null),
                for (final edit in _message.edits)
                  version(edit.sentAt, edit.body, edit),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Close'),
            ),
          ],
        );
      },
    );
    if (reported != null && mounted) await _report(reported.edit);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final message = _message;
    final authorName = displayNameFor(ref, (
      serverId: widget.scope.serverId,
      userId: message.authorId,
    ));
    final failed = message.status == MessageStatus.failed;
    final reactions = message.reactions;
    final theme = Theme.of(context);
    final small = theme.textTheme.labelSmall
        ?.copyWith(color: scheme.onSurfaceVariant)
        .steadyDigits;
    final continuation = widget.continuation;
    final time = DateFormat.Hm().format(message.sentAt.toLocal());

    // Beside the time, or under the words of a message that has none.
    final marks = [
      if (_pinned && !message.deleted)
        Tooltip(
          message: 'Pinned',
          child: Icon(Icons.push_pin, size: 13, color: scheme.onSurfaceVariant),
        ),
      if (message.edited)
        InkWell(
          borderRadius: BorderRadius.circular(Corner.small),
          onTap: _showEdits,
          child: Text('(edited)', style: small),
        ),
    ];

    Widget row = Opacity(
      opacity: message.status == MessageStatus.sending ? 0.55 : 1,
      child: Padding(
        padding: continuation
            ? const EdgeInsets.symmetric(vertical: 3)
            : const EdgeInsets.only(top: Gap.s, bottom: 3),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (continuation)
              SizedBox(
                width: 36,
                child: Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: _hovered || _picking
                      ? Text(
                          time,
                          textAlign: TextAlign.end,
                          maxLines: 1,
                          softWrap: false,
                          overflow: TextOverflow.visible,
                          style: small,
                        )
                      : null,
                ),
              )
            else
              MemberAvatar(
                serverId: widget.scope.serverId,
                userId: message.authorId,
                name: authorName,
                radius: 18,
                backgroundColor: failed ? scheme.error : null,
                foregroundColor: failed ? scheme.onError : null,
              ),
            const SizedBox(width: Gap.m),
            Expanded(
              child: Align(
                alignment: AlignmentDirectional.topStart,
                child: ConstrainedBox(
                  // Lines stay short enough to read on a very wide window.
                  constraints: const BoxConstraints(maxWidth: 760),
                  child: Semantics(
                    // Not on screen, but still said: whose it is, and when.
                    label: continuation ? '$authorName, $time' : null,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (message.replyTo case final replyTo?
                            when !message.deleted)
                          _RepliedTo(
                            scope: widget.scope,
                            messageId: replyTo,
                            message: widget.repliedTo,
                          ),
                        if (!continuation) ...[
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Flexible(
                                child: Text(
                                  authorName,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.titleSmall,
                                ),
                              ),
                              const SizedBox(width: Gap.s),
                              Text(time, style: small),
                              for (final mark in marks) ...[
                                const SizedBox(width: 6),
                                mark,
                              ],
                            ],
                          ),
                          const SizedBox(height: 1),
                        ],
                        MessageBody(scope: widget.scope, message: message),
                        if (continuation && marks.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Wrap(
                              spacing: 6,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: marks,
                            ),
                          ),
                        if (message.attachments.isNotEmpty && !message.deleted)
                          MessageAttachments(
                            serverId: widget.scope.serverId,
                            attachments: message.attachments,
                          ),
                        if (reactions.isNotEmpty)
                          MessageReactions(
                            serverId: widget.scope.serverId,
                            reactions: reactions,
                            currentUserId: widget.currentUserId,
                            onToggle: widget.canReact
                                ? (emoji) => unawaited(_react(emoji))
                                : null,
                          ),
                        if (failed)
                          _FailedActions(
                            scope: widget.scope,
                            localId: message.id,
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );

    // The glow that says "this one": on at once, and fading out slowly when
    // it is taken away.
    row = AnimatedContainer(
      duration: widget.highlighted
          ? const Duration(milliseconds: 150)
          : const Duration(milliseconds: 900),
      curve: Curves.easeOut,
      padding: const EdgeInsets.symmetric(horizontal: Gap.s),
      decoration: BoxDecoration(
        // Opened at: the accent. Mentions the person: the lamp, and for good.
        // Under the pointer: hardly there, to tie the toolbar to its message.
        color: widget.highlighted
            ? scheme.primary.withValues(alpha: 0.2)
            : message.mentionsUser(widget.currentUserId)
            ? context.surfaces.attention.withValues(alpha: 0.13)
            : _hovered || _picking
            ? scheme.onSurface.withValues(alpha: 0.04)
            : scheme.primary.withValues(alpha: 0),
        borderRadius: BorderRadius.circular(Corner.control),
      ),
      child: row,
    );

    if (_hasSheet) {
      row = GestureDetector(
        onLongPressStart: (press) => _openSheet(press.globalPosition),
        child: row,
      );
    }
    if (isDesktopPlatform && (_hasActions || widget.continuation)) {
      row = MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: Stack(
          children: [
            row,
            if (_hasActions && (_hovered || _picking))
              Positioned(top: 0, right: 0, child: _toolbar(scheme)),
          ],
        ),
      );
    }
    return row;
  }

  /// Over the row rather than in it, so the text neither makes room for it nor
  /// reflows when the pointer arrives.
  Widget _toolbar(ColorScheme scheme) {
    // No taller than the shortest message: anything hanging below its row
    // would be drawn under the next one, and not be there to click.
    Widget button(IconData icon, String tooltip, VoidCallback onPressed) =>
        IconButton(
          icon: Icon(icon, size: 16),
          tooltip: tooltip,
          padding: EdgeInsets.zero,
          style: const ButtonStyle(
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            visualDensity: VisualDensity.standard,
            minimumSize: WidgetStatePropertyAll(Size(30, 24)),
            fixedSize: WidgetStatePropertyAll(Size(30, 24)),
            shape: WidgetStatePropertyAll(
              RoundedRectangleBorder(
                borderRadius: BorderRadius.all(Radius.circular(Corner.small)),
              ),
            ),
          ),
          color: scheme.onSurfaceVariant,
          onPressed: onPressed,
        );
    return Material(
      color: scheme.surfaceContainerHigh,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Corner.small + 1),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.canReact)
            MenuAnchor(
              controller: _emojiMenu,
              onOpen: () => setState(() => _picking = true),
              onClose: () {
                if (mounted) setState(() => _picking = false);
              },
              menuChildren: [
                SizedBox(
                  width: 300,
                  height: 260,
                  child: EmojiGrid(
                    onPicked: (emoji) {
                      _emojiMenu.close();
                      unawaited(_react(emoji));
                    },
                  ),
                ),
              ],
              builder: (context, menu, _) => button(
                Icons.add_reaction_outlined,
                'React',
                () => menu.isOpen ? menu.close() : menu.open(),
              ),
            ),
          if (widget.onReply case final onReply?)
            button(Icons.reply, 'Reply', onReply),
          if (widget.onEdit case final onEdit?)
            button(Icons.edit_outlined, 'Edit message', onEdit),
          if (widget.canPin)
            _pinned
                ? button(
                    Icons.push_pin,
                    'Unpin message',
                    () => unawaited(_setPinned(false)),
                  )
                : button(
                    Icons.push_pin_outlined,
                    'Pin message',
                    () => unawaited(_setPinned(true)),
                  ),
          if (_canReport)
            button(
              Icons.flag_outlined,
              'Report message',
              () => unawaited(_report(_message.edits.lastOrNull)),
            ),
          if (widget.canDelete)
            button(Icons.delete_outline, 'Delete message', _delete),
        ],
      ),
    );
  }
}

/// What a message says, in a line.
String messageSummary(ChatMessage message) {
  if (message.deleted) return 'Message deleted';
  final text = message.text?.replaceAll(RegExp(r'\s+'), ' ').trim() ?? '';
  if (text.isNotEmpty) return text;
  if (message.attachments.isEmpty) return 'Message that cannot be read here';
  return message.attachments.map((a) => a.name).join(', ');
}

/// The message a reply is to, in a line above it. Tapping goes there.
class _RepliedTo extends ConsumerWidget {
  const _RepliedTo({
    required this.scope,
    required this.messageId,
    required this.message,
  });

  final ChatScope scope;
  final String messageId;

  /// Null when the timeline does not hold it.
  final ChatMessage? message;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final style = Theme.of(context).textTheme.bodySmall
        ?.copyWith(color: scheme.onSurfaceVariant);
    final message = this.message;
    final name = message == null
        ? null
        : displayNameFor(ref, (
            serverId: scope.serverId,
            userId: message.authorId,
          ));
    return InkWell(
      borderRadius: BorderRadius.circular(Corner.small),
      onTap: () => ref.read(pendingJumpProvider.notifier).state = PendingJump(
        serverId: scope.serverId,
        channelId: scope.channelId,
        messageId: messageId,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          children: [
            Icon(Icons.reply, size: 14, color: scheme.onSurfaceVariant),
            const SizedBox(width: 4),
            Expanded(
              child: Text.rich(
                TextSpan(
                  children: [
                    if (name != null)
                      TextSpan(
                        text: '$name  ',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    TextSpan(
                      text: message == null
                          ? 'Show the message this replies to'
                          : messageSummary(message),
                    ),
                  ],
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: style,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FailedActions extends ConsumerWidget {
  const _FailedActions({required this.scope, required this.localId});

  final ChatScope scope;
  final String localId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          'Not sent',
          style: Theme.of(context).textTheme.labelSmall
              ?.copyWith(color: scheme.error),
        ),
        TextButton(
          onPressed: () async {
            try {
              await ref.read(chatProvider(scope).notifier).retry(localId);
            } on ApiException {
              // The message stays marked as failed; nothing more to say.
            }
          },
          child: const Text('Retry'),
        ),
        TextButton(
          onPressed: () =>
              ref.read(chatProvider(scope).notifier).discard(localId),
          child: const Text('Discard'),
        ),
      ],
    );
  }
}
