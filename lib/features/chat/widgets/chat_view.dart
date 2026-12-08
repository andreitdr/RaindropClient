import 'dart:async';
import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:mime/mime.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/platform/app_lifecycle.dart';
import '../../../core/platform/platform_info.dart';
import '../../../core/storage/attachment_cache.dart';
import '../../../core/widgets/adaptive.dart';
import '../../channels/models/channel.dart';
import '../../notifications/controllers/message_notifier.dart';
import '../../notifications/controllers/notification_state.dart';
import '../../security/controllers/channel_groups.dart';
import '../../security/controllers/identity_changes.dart';
import '../../security/widgets/identity_change_banner.dart';
import '../../security/widgets/identity_change_dialog.dart';
import '../../servers/controllers/session_controller.dart';
import '../../servers/controllers/user_lookup.dart';
import '../controllers/attachment_transfers.dart';
import '../controllers/chat_controller.dart';
import '../models/message.dart';
import 'attachments/attachment_previews.dart';
import 'attachments/file_card.dart';

class ChatView extends ConsumerStatefulWidget {
  const ChatView({
    super.key,
    required this.serverId,
    required this.channel,
    this.leading,
    this.trailingActions = const [],
  });

  final String serverId;
  final Channel channel;
  final Widget? leading;
  final List<Widget> trailingActions;

  @override
  ConsumerState<ChatView> createState() => _ChatViewState();
}

class _ChatViewState extends ConsumerState<ChatView> {
  final _composerController = TextEditingController();
  final _scrollController = ScrollController();
  bool _sending = false;

  /// The message lit up after opening the channel at it, for two seconds.
  String? _highlightId;
  Timer? _highlightTimer;

  /// On the row of the message being jumped to, so it can be scrolled into
  /// view once it is built.
  final _targetKey = GlobalKey();

  /// While opening at a message: nothing else moves the list meanwhile.
  bool _jumping = false;

  /// The newest message marked read from here, and the wait before marking
  /// the next one, so a burst of arrivals is one call.
  String? _markedId;
  Timer? _markTimer;

  late final StateController<ChannelRef?> _reading;

  /// Files picked or dropped for the next message, already checked against the
  /// server's rules.
  final _files = <ChatAttachment>[];
  bool _dragging = false;

  ChatScope get _scope =>
      (serverId: widget.serverId, channelId: widget.channel.id);

  ChannelRef get _channelRef =>
      (serverId: widget.serverId, channelId: widget.channel.id);

  @override
  void initState() {
    super.initState();
    _reading = ref.read(readingChannelProvider.notifier);
    _scrollController.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkJump();
      _updateReading();
    });
  }

  @override
  void didUpdateWidget(ChatView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.channel.id != widget.channel.id ||
        oldWidget.serverId != widget.serverId) {
      _markedId = null;
      _markTimer?.cancel();
      _highlightTimer?.cancel();
      _highlightId = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _checkJump();
        _updateReading();
      });
    }
  }

  @override
  void dispose() {
    _markTimer?.cancel();
    _highlightTimer?.cancel();
    // After the tree has settled: a provider cannot change while it unmounts.
    final reading = _reading;
    final me = _channelRef;
    Future.microtask(() {
      if (reading.state == me) reading.state = null;
    });
    _scrollController.removeListener(_onScroll);
    _composerController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    _updateReading();
    // Reading back towards the present from older history: the next page
    // comes in as the bottom is reached.
    final timeline = ref.read(chatProvider(_scope)).valueOrNull;
    if (timeline != null &&
        timeline.isDetached &&
        !timeline.loadingNewer &&
        !_jumping &&
        _isAtBottom) {
      unawaited(_loadNewer());
    }
  }

  Future<void> _loadNewer() async {
    try {
      await ref.read(chatProvider(_scope).notifier).loadNewer();
    } on ApiException catch (e) {
      if (mounted) _showError(e.message);
    }
  }

  // ── Reading ──────────────────────────────────────────────────────────────

  /// Whether the person is reading this channel now: on screen, the app in
  /// front, and the list at its newest message. Then nothing that arrives
  /// here needs a notification, and the channel is marked read.
  void _updateReading() {
    if (!mounted) return;
    final timeline = ref.read(chatProvider(_scope)).valueOrNull;
    final reading =
        widget.channel.type == ChannelType.text &&
        timeline != null &&
        !timeline.isDetached &&
        !_jumping &&
        _isAtBottom &&
        isForeground(ref.read(appLifecycleProvider));

    if (!reading) {
      _markTimer?.cancel();
      if (_reading.state == _channelRef) _reading.state = null;
      return;
    }
    if (_reading.state != _channelRef) _reading.state = _channelRef;

    final newest = timeline.messages.lastOrNull;
    if (newest == null || newest.id == _markedId) return;
    _markTimer?.cancel();
    _markTimer = Timer(const Duration(milliseconds: 700), () {
      if (!mounted) return;
      final state = ref.read(notificationStateProvider(widget.serverId));
      // Already read (the person's own message, or another device got there
      // first): nothing to tell the server.
      if (!(state.channels[widget.channel.id]?.hasUnread ?? false)) return;
      _markedId = newest.id;
      unawaited(
        ref
            .read(notificationStateProvider(widget.serverId).notifier)
            .markChannelRead(widget.channel.id, newest.id),
      );
    });
  }

  // ── Opening at a message ─────────────────────────────────────────────────

  /// A notification for this channel was opened: go to its message.
  void _checkJump() {
    if (!mounted) return;
    final jump = ref.read(pendingJumpProvider);
    if (jump == null ||
        jump.serverId != widget.serverId ||
        jump.channelId != widget.channel.id) {
      return;
    }
    ref.read(pendingJumpProvider.notifier).state = null;
    unawaited(_jumpTo(jump.messageId));
  }

  Future<void> _jumpTo(String? messageId) async {
    final chat = ref.read(chatProvider(_scope).notifier);
    _jumping = true;
    try {
      await ref.read(chatProvider(_scope).future);
      if (!mounted) return;
      if (messageId == null) {
        chat.jumpToPresent();
        _scrollToBottom(animate: false);
        return;
      }
      final found = await chat.jumpTo(messageId);
      if (!mounted) return;
      if (!found) {
        _scrollToBottom();
        return;
      }
      setState(() => _highlightId = messageId);
      await _scrollToMessage(messageId);
      _highlightTimer?.cancel();
      _highlightTimer = Timer(const Duration(seconds: 2), () {
        if (mounted) setState(() => _highlightId = null);
      });
    } finally {
      _jumping = false;
      if (mounted) _updateReading();
    }
  }

  /// Scrolls until [messageId]'s row is built and in view. Rows are only
  /// built near the viewport and differ in height, so it first jumps to
  /// roughly where the row should be, then lets the row itself settle it.
  Future<void> _scrollToMessage(String messageId) async {
    for (var attempt = 0; attempt < 8; attempt++) {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || !_scrollController.hasClients) return;

      final target = _targetKey.currentContext;
      if (target != null && target.mounted) {
        await Scrollable.ensureVisible(
          target,
          alignment: 0.4,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        );
        return;
      }

      final timeline = ref.read(chatProvider(_scope)).valueOrNull;
      if (timeline == null) return;
      final messages = timeline.all;
      final index = messages.indexWhere((m) => m.id == messageId);
      if (index < 0) return;
      final rows = messages.length + (timeline.hasOlder ? 1 : 0);
      final row = index + (timeline.hasOlder ? 1 : 0);
      final position = _scrollController.position;
      _scrollController.jumpTo(
        (position.maxScrollExtent * row / (rows > 1 ? rows - 1 : 1)).clamp(
          0,
          position.maxScrollExtent,
        ),
      );
    }
  }

  /// Only follow the conversation when the reader is already at the bottom —
  /// yanking them down while they are reading back through history is the
  /// one thing a chat client must not do.
  bool get _isAtBottom {
    if (!_scrollController.hasClients) return true;
    final position = _scrollController.position;
    return position.maxScrollExtent - position.pixels < 120;
  }

  void _scrollToBottom({bool animate = true}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) return;
      final target = _scrollController.position.maxScrollExtent;
      if (animate) {
        _scrollController.animateTo(
          target,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      } else {
        _scrollController.jumpTo(target);
      }
    });
  }

  Future<void> _send() async {
    final text = _composerController.text.trim();
    final files = List.of(_files);
    if ((text.isEmpty && files.isEmpty) || _sending) return;

    // Writing from older history goes back to the present first, where the
    // message will be.
    if (ref.read(chatProvider(_scope)).valueOrNull?.isDetached ?? false) {
      ref.read(chatProvider(_scope).notifier).jumpToPresent();
      await ref.read(chatProvider(_scope).future);
      if (!mounted) return;
    }

    _composerController.clear();
    setState(() {
      _files.clear();
      // A message with files can take a while to upload; the composer stays
      // free for the next one meanwhile, since each shows its own progress.
      _sending = files.isEmpty;
    });
    _scrollToBottom();
    try {
      await ref.read(chatProvider(_scope).notifier).send(text, files: files);
    } on ApiException catch (e) {
      if (mounted) _showError(e.message);
    } on AttachmentRefused catch (e) {
      if (mounted) _showError(e.message);
    } finally {
      if (mounted && files.isEmpty) setState(() => _sending = false);
    }
  }

  void _showError(String message) =>
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));

  /// Opens the system's file picker and queues what was picked.
  Future<void> _pickFiles() async {
    final picked = await FilePicker.pickFiles();
    final files = <({String name, String path})>[];
    for (final file in picked) {
      var path = file.path;
      if (path == null) {
        // A phone hands back a content URI rather than a path: copy the file
        // somewhere this app can read it from while it is encrypted.
        final copy = await (await AttachmentCache.instance()).plaintextFile(
          file.name,
        );
        final sink = copy.openWrite();
        await sink.addStream(file.readAsByteStream());
        await sink.close();
        path = copy.path;
      }
      files.add((name: file.name, path: path));
    }
    await _addFiles(files);
  }

  /// Queues files for the next message, refusing — with the reason — any the
  /// server would refuse, so nothing is encrypted or uploaded in vain.
  Future<void> _addFiles(Iterable<({String name, String path})> picked) async {
    final policy = ref
        .read(attachmentPolicyProvider(widget.serverId))
        .valueOrNull;
    if (policy == null || !_canAttach) return;

    final added = <ChatAttachment>[];
    for (final file in picked) {
      if (_files.length + added.length >= policy.maximumFilesPerMessage) {
        _showError(
          'A message can carry at most ${policy.maximumFilesPerMessage} files.',
        );
        break;
      }
      final onDisk = File(file.path);
      if (!await onDisk.exists()) continue; // A folder, or gone already.
      final size = await onDisk.length();
      final refusal = policy.refusalFor(file.name, size);
      if (refusal != null) {
        if (mounted) _showError(refusal);
        continue;
      }
      added.add(
        ChatAttachment(
          name: file.name,
          size: size,
          mimeType: lookupMimeType(file.name) ?? 'application/octet-stream',
          localPath: file.path,
        ),
      );
    }
    if (mounted && added.isNotEmpty) setState(() => _files.addAll(added));
  }

  /// Whether files can go into this channel: the server takes them, we may
  /// attach and post here, and this device encrypts — a file's key travels
  /// inside the encrypted message, so there is no sending one without it.
  bool get _canAttach =>
      widget.channel.type == ChannelType.text &&
      widget.channel.canSendMessages &&
      widget.channel.canAttachFiles &&
      ref.read(attachmentPolicyProvider(widget.serverId)).valueOrNull != null &&
      ref.read(channelGroupsProvider(widget.serverId)).valueOrNull != null;

  @override
  Widget build(BuildContext context) {
    final timelineAsync = ref.watch(chatProvider(_scope));
    final currentUserId = ref
        .watch(serverSessionProvider(widget.serverId))
        .valueOrNull
        ?.currentUser
        .userId;

    // Anything arriving — our own send, or somebody else's message picked up
    // by the poller — follows the bottom of the list if that is where we are.
    ref.listen(chatProvider(_scope), (previous, next) {
      final before = previous?.valueOrNull?.all.length ?? 0;
      final after = next.valueOrNull?.all.length ?? 0;
      final detached = next.valueOrNull?.isDetached ?? false;
      if (after > before && _isAtBottom && !_jumping && !detached) {
        _scrollToBottom();
      }
      WidgetsBinding.instance.addPostFrameCallback((_) => _updateReading());
    });
    ref.listen(appLifecycleProvider, (_, _) => _updateReading());
    ref.listen(channelUnreadProvider(_channelRef), (_, _) => _updateReading());
    ref.listen(pendingJumpProvider, (_, next) {
      if (next != null) _checkJump();
    });

    // Watched so the attach button appears once both are known.
    ref.watch(attachmentPolicyProvider(widget.serverId));
    ref.watch(channelGroupsProvider(widget.serverId));
    final canAttach = _canAttach;

    final column = Column(
      children: [
        _ChatTopBar(
          channel: widget.channel,
          leading: widget.leading,
          actions: widget.trailingActions,
        ),
        const Divider(height: 1),
        // A member's key changed and the person has not decided on it yet.
        IdentityChangeBanner(
          serverId: widget.serverId,
          channelId: widget.channel.id,
        ),
        Expanded(
          child: timelineAsync.when(
            loading: () => const Center(child: AdaptiveActivityIndicator()),
            error: (err, _) => _TimelineError(
              error: err,
              onRetry: () => ref.invalidate(chatProvider(_scope)),
            ),
            data: (timeline) => Stack(
              children: [
                _Timeline(
                  scope: _scope,
                  timeline: timeline,
                  channelName: widget.channel.name,
                  currentUserId: currentUserId,
                  canManageMessages: widget.channel.canManageMessages,
                  scrollController: _scrollController,
                  highlightId: _highlightId,
                  targetKey: _targetKey,
                ),
                if (timeline.isDetached)
                  Positioned(
                    bottom: 12,
                    left: 0,
                    right: 0,
                    child: Center(
                      child: FilledButton.tonalIcon(
                        onPressed: () {
                          ref
                              .read(chatProvider(_scope).notifier)
                              .jumpToPresent();
                          _scrollToBottom(animate: false);
                        },
                        icon: const Icon(Icons.arrow_downward, size: 18),
                        label: const Text('Jump to present'),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        _Composer(
          controller: _composerController,
          channel: widget.channel,
          sending: _sending,
          onSend: _send,
          files: _files,
          onAttach: canAttach ? _pickFiles : null,
          onRemoveFile: (file) => setState(() => _files.remove(file)),
        ),
      ],
    );

    if (!isDesktopPlatform) return column;
    // Dropping files onto the chat queues them, as the attach button does.
    return DropTarget(
      enable: canAttach,
      onDragEntered: (_) => setState(() => _dragging = true),
      onDragExited: (_) => setState(() => _dragging = false),
      onDragDone: (details) {
        setState(() => _dragging = false);
        unawaited(
          _addFiles([
            for (final item in details.files)
              (name: item.name, path: item.path),
          ]),
        );
      },
      child: Stack(
        children: [
          column,
          if (_dragging)
            Positioned.fill(
              child: IgnorePointer(
                child: ColoredBox(
                  color: Theme.of(context).colorScheme.primary
                      .withValues(alpha: 0.12),
                  child: Center(
                    child: Text(
                      'Drop to add to your message',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _Timeline extends ConsumerWidget {
  const _Timeline({
    required this.scope,
    required this.timeline,
    required this.channelName,
    required this.currentUserId,
    required this.canManageMessages,
    required this.scrollController,
    this.highlightId,
    this.targetKey,
  });

  final ChatScope scope;
  final ChatTimeline timeline;
  final String channelName;

  /// The message lit up after opening the channel at it, whose row carries
  /// [targetKey] so it can be scrolled to.
  final String? highlightId;
  final GlobalKey? targetKey;

  /// Who is signed in, for telling which messages are theirs.
  final String? currentUserId;

  /// Whether we may delete *other* members' messages in this channel.
  final bool canManageMessages;
  final ScrollController scrollController;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final messages = timeline.all;
    if (messages.isEmpty && !timeline.hasOlder) {
      return _EmptyChannelState(channelName: channelName);
    }

    // The header row is the "load earlier" affordance, so it scrolls with
    // the history it belongs to rather than floating over it.
    final headerCount = timeline.hasOlder ? 1 : 0;
    // Reading older history, the footer is the way back to the present.
    final footerCount = timeline.isDetached ? 1 : 0;

    return ListView.builder(
      controller: scrollController,
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
      itemCount: messages.length + headerCount + footerCount,
      itemBuilder: (context, index) {
        if (headerCount == 1 && index == 0) {
          return _LoadOlderButton(
            loading: timeline.loadingOlder,
            onPressed: () => ref.read(chatProvider(scope).notifier).loadOlder(),
          );
        }
        if (footerCount == 1 && index == messages.length + headerCount) {
          return _LoadOlderButton(
            loading: timeline.loadingNewer,
            label: 'Load newer messages',
            onPressed: () => ref.read(chatProvider(scope).notifier).loadNewer(),
          );
        }
        final message = messages[index - headerCount];
        final highlighted = message.id == highlightId;
        final row = _MessageRow(
          key: ValueKey(message.id),
          scope: scope,
          message: message,
          highlighted: highlighted,
          canDelete: canDeleteMessage(
            message,
            currentUserId: currentUserId,
            canManageMessages: canManageMessages,
          ),
        );
        return highlighted && targetKey != null
            ? KeyedSubtree(key: targetKey, child: row)
            : row;
      },
    );
  }
}

class _ChatTopBar extends StatelessWidget {
  const _ChatTopBar({
    required this.channel,
    this.leading,
    required this.actions,
  });

  final Channel channel;
  final Widget? leading;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      bottom: false,
      left: false,
      right: false,
      child: SizedBox(
        height: 52,
        child: Row(
          children: [
            ?leading,
            const SizedBox(width: 8),
            Icon(
              channel.type == ChannelType.voice
                  ? Icons.volume_up_outlined
                  : Icons.tag,
              size: 20,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
            const SizedBox(width: 6),
            Text(channel.name, style: Theme.of(context).textTheme.titleMedium),
            const Spacer(),
            ...actions,
            const SizedBox(width: 8),
          ],
        ),
      ),
    );
  }
}

class _LoadOlderButton extends StatelessWidget {
  const _LoadOlderButton({
    required this.loading,
    required this.onPressed,
    this.label = 'Load earlier messages',
  });

  final bool loading;
  final VoidCallback onPressed;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: loading
            ? const Padding(
                padding: EdgeInsets.all(8),
                child: AdaptiveActivityIndicator(),
              )
            : TextButton(onPressed: onPressed, child: Text(label)),
      ),
    );
  }
}

class _TimelineError extends StatelessWidget {
  const _TimelineError({required this.error, required this.onRetry});

  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.cloud_off_outlined, size: 40, color: scheme.error),
            const SizedBox(height: 12),
            Text(
              error is ApiException
                  ? (error as ApiException).message
                  : 'Could not load this channel.',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium
                  ?.copyWith(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 12),
            FilledButton.tonal(onPressed: onRetry, child: const Text('Retry')),
          ],
        ),
      ),
    );
  }
}

class _EmptyChannelState extends StatelessWidget {
  const _EmptyChannelState({required this.channelName});

  final String channelName;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.tag,
              size: 44,
              color: scheme.onSurfaceVariant.withValues(alpha: 0.6),
            ),
            const SizedBox(height: 12),
            Text(
              'Welcome to #$channelName',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Text(
              'This is the beginning of the channel. Say something.',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium
                  ?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}

class _MessageRow extends ConsumerStatefulWidget {
  const _MessageRow({
    super.key,
    required this.scope,
    required this.message,
    required this.canDelete,
    this.highlighted = false,
  });

  final ChatScope scope;
  final ChatMessage message;

  /// Lit up: the message a notification opened the channel at.
  final bool highlighted;

  /// Whether this account may delete this message — see [canDeleteMessage].
  final bool canDelete;

  @override
  ConsumerState<_MessageRow> createState() => _MessageRowState();
}

class _MessageRowState extends ConsumerState<_MessageRow> {
  bool _hovered = false;

  ChatMessage get _message => widget.message;

  /// Touch has no hover, so a message's actions live behind a long press.
  /// Only a message that is really on the server has any: there is nothing
  /// to copy or delete on a tombstone, or on one still being sent.
  bool get _hasSheet =>
      !isDesktopPlatform &&
      !_message.deleted &&
      _message.status == MessageStatus.sent;

  Future<void> _openSheet() async {
    final action = await showModalBottomSheet<_MessageAction>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) {
        final scheme = Theme.of(sheetContext).colorScheme;
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.copy_outlined),
                title: const Text('Copy text'),
                onTap: () => Navigator.pop(sheetContext, _MessageAction.copy),
              ),
              if (_canReport)
                ListTile(
                  leading: const Icon(Icons.flag_outlined),
                  title: const Text('Report message'),
                  onTap: () =>
                      Navigator.pop(sheetContext, _MessageAction.report),
                ),
              if (widget.canDelete)
                ListTile(
                  leading: Icon(Icons.delete_outline, color: scheme.error),
                  title: Text(
                    'Delete message',
                    style: TextStyle(color: scheme.error),
                  ),
                  onTap: () =>
                      Navigator.pop(sheetContext, _MessageAction.delete),
                ),
            ],
          ),
        );
      },
    );

    switch (action) {
      case _MessageAction.copy:
        await Clipboard.setData(ClipboardData(text: _message.content ?? ''));
      case _MessageAction.delete:
        if (mounted) await _delete();
      case _MessageAction.report:
        if (mounted) await _report();
      case null:
    }
  }

  /// Somebody else's encrypted message that carries its author's attestation.
  bool get _canReport {
    final me = ref
        .read(serverSessionProvider(widget.scope.serverId))
        .valueOrNull
        ?.currentUser
        .userId;
    return _message.reportable && _message.authorId != me;
  }

  Future<void> _report() async {
    final reasonController = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Report message?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'This message is end-to-end encrypted, so the server cannot read '
              'it. Reporting it shows its text to this server\'s moderators, '
              'with proof that its author sent it.',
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
      await ref
          .read(chatProvider(widget.scope).notifier)
          .report(_message, reason: reason.isEmpty ? null : reason);
      messenger.showSnackBar(
        const SnackBar(content: Text('Reported to the moderators.')),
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
      // an end-to-end encrypted one leaves nothing behind.
      message: _message.security == MessageSecurity.plaintext
          ? 'This deletes the message for everyone. The server owner keeps a '
                'copy, because it was sent before end-to-end encryption.'
          : 'This deletes the message for everyone. It was end-to-end '
                'encrypted, so nobody keeps a copy on the server.',
      confirmLabel: 'Delete',
      destructive: true,
    );
    if (!confirmed || !mounted) return;

    final chat = ref.read(chatProvider(widget.scope).notifier);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await chat.delete(_message.id);
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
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
    final showHoverDelete = widget.canDelete && isDesktopPlatform;
    final showHoverReport = _canReport && isDesktopPlatform;

    Widget row = Opacity(
      opacity: message.status == MessageStatus.sending ? 0.55 : 1,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CircleAvatar(
              radius: 18,
              backgroundColor: failed ? scheme.error : scheme.primary,
              child: Text(
                authorName.characters.first.toUpperCase(),
                style: TextStyle(
                  color: failed ? scheme.onError : scheme.onPrimary,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          authorName,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        DateFormat.Hm().format(message.sentAt.toLocal()),
                        style: Theme.of(context).textTheme.labelSmall
                            ?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  _MessageBody(scope: widget.scope, message: message),
                  if (message.attachments.isNotEmpty && !message.deleted)
                    MessageAttachments(
                      serverId: widget.scope.serverId,
                      attachments: message.attachments,
                    ),
                  if (failed)
                    _FailedActions(scope: widget.scope, localId: message.id),
                ],
              ),
            ),
            if (showHoverReport)
              Visibility(
                visible: _hovered,
                maintainSize: true,
                maintainAnimation: true,
                maintainState: true,
                child: IconButton(
                  icon: const Icon(Icons.flag_outlined, size: 18),
                  tooltip: 'Report message',
                  visualDensity: VisualDensity.compact,
                  color: scheme.onSurfaceVariant,
                  onPressed: _report,
                ),
              ),
            if (showHoverDelete)
              // Kept in the layout while hidden so the text does not reflow
              // when the pointer arrives.
              Visibility(
                visible: _hovered,
                maintainSize: true,
                maintainAnimation: true,
                maintainState: true,
                child: IconButton(
                  icon: const Icon(Icons.delete_outline, size: 18),
                  tooltip: 'Delete message',
                  visualDensity: VisualDensity.compact,
                  color: scheme.onSurfaceVariant,
                  onPressed: _delete,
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
      padding: const EdgeInsets.symmetric(horizontal: 6),
      decoration: BoxDecoration(
        color: widget.highlighted
            ? scheme.primary.withValues(alpha: 0.18)
            : scheme.primary.withValues(alpha: 0),
        borderRadius: BorderRadius.circular(8),
      ),
      child: row,
    );

    if (_hasSheet) {
      row = GestureDetector(onLongPress: _openSheet, child: row);
    }
    if (showHoverDelete || showHoverReport) {
      row = MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: row,
      );
    }
    return row;
  }
}

enum _MessageAction { copy, delete, report }

/// A deleted message keeps its place with no text — the server sends the
/// tombstone deliberately, so dropping it here would misrepresent history.
class _MessageBody extends StatelessWidget {
  const _MessageBody({required this.scope, required this.message});

  final ChatScope scope;
  final ChatMessage message;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final muted = Theme.of(context).textTheme.bodyMedium
        ?.copyWith(color: scheme.onSurfaceVariant, fontStyle: FontStyle.italic);

    // End-to-end encrypted, but not for this device: history is forward-only,
    // so a device that joined the channel's group later cannot read what came
    // before, and nothing (not even the server) can give it the keys.
    if (!message.deleted && message.security == MessageSecurity.undecryptable) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.lock_outline, size: 14, color: scheme.onSurfaceVariant),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              'Encrypted before this device joined — it cannot be read here',
              style: muted,
            ),
          ),
        ],
      );
    }

    // Decrypted, but its sender's identity key changed: it is kept aside until
    // the person decides about the new key, and shows the moment they accept.
    if (!message.deleted &&
        message.security == MessageSecurity.awaitingIdentity) {
      return _AwaitingIdentityBody(scope: scope, message: message);
    }

    // The server says one member wrote it, the encryption proves another did.
    if (!message.deleted && message.security == MessageSecurity.wrongAuthor) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.gpp_bad_outlined, size: 14, color: scheme.error),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              'Hidden: the server gave the wrong author for this message',
              style: muted,
            ),
          ),
        ],
      );
    }

    // Decrypted, but a kind of message this build does not show.
    if (!message.deleted && message.unsupported) {
      return Text(
        'This message needs a newer version of Raindrop.',
        style: muted,
      );
    }

    if (message.deleted || message.content == null) {
      return Text(
        'Message deleted',
        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
          color: scheme.onSurfaceVariant,
          fontStyle: FontStyle.italic,
        ),
      );
    }
    // A message of files alone has no text to show above them.
    if (message.content!.isEmpty && message.attachments.isNotEmpty) {
      return const SizedBox.shrink();
    }

    // Selecting text is a long press on touch and a right-click on desktop —
    // the very gestures the row uses for its own actions. On touch the row's
    // sheet (which has "Copy text") takes them over, so the text is plain
    // there; on desktop selection keeps them and delete is a hover button.
    final text = isDesktopPlatform
        ? SelectableText(message.content!)
        : Text(message.content!);

    // Posted before the server required end-to-end encryption: the server
    // could (and can still) read it, which the reader should know.
    if (message.security == MessageSecurity.plaintext) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Flexible(child: text),
          const SizedBox(width: 6),
          Tooltip(
            message: 'Sent before end-to-end encryption. The server owner can read it.',
            child: Icon(
              Icons.lock_open,
              size: 14,
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
      );
    }
    return text;
  }
}

/// A held message: not an error, a question for the person.
class _AwaitingIdentityBody extends ConsumerWidget {
  const _AwaitingIdentityBody({required this.scope, required this.message});

  final ChatScope scope;
  final ChatMessage message;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final name = displayNameFor(ref, (
      serverId: scope.serverId,
      userId: message.authorId,
    ));
    // The change this message waits on: the author's, the one that touches
    // this channel if they have more than one.
    final changes =
        ref.watch(pendingIdentityChangesProvider(scope.serverId)).valueOrNull ??
        const [];
    final mine = [
      for (final change in changes)
        if (change.userId == message.authorId) change,
    ];
    final change =
        mine
            .where((c) => c.heldChannelIds.contains(scope.channelId))
            .firstOrNull ??
        mine.firstOrNull;

    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Icon(Icons.lock_outline, size: 14, color: scheme.onSurfaceVariant),
        const SizedBox(width: 4),
        Text(
          'Waiting for you to confirm $name\'s new key',
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
            color: scheme.onSurfaceVariant,
            fontStyle: FontStyle.italic,
          ),
        ),
        if (change != null)
          TextButton(
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 8),
            ),
            onPressed: () => reviewIdentityChange(
              context,
              serverId: scope.serverId,
              change: change,
              userName: name,
            ),
            child: const Text('Review'),
          ),
      ],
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
    return Row(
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

class _Composer extends StatelessWidget {
  const _Composer({
    required this.controller,
    required this.channel,
    required this.sending,
    required this.onSend,
    required this.files,
    required this.onAttach,
    required this.onRemoveFile,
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
                    if (onAttach != null)
                      IconButton(
                        icon: const Icon(Icons.attach_file_rounded),
                        tooltip: 'Add files',
                        onPressed: onAttach,
                      ),
                    Expanded(
                      child: TextField(
                        controller: controller,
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
                    IconButton(
                      icon: const Icon(Icons.send_rounded),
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
