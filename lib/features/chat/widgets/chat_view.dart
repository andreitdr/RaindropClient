import 'dart:async';
import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:mime/mime.dart';

import '../../../core/media/file_signature.dart';
import '../../../core/network/attachments_api.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/platform/app_lifecycle.dart';
import '../../../core/platform/platform_info.dart';
import '../../../core/storage/attachment_cache.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/widgets/adaptive.dart';
import '../../channels/models/channel.dart';
import '../../members/controllers/members_controller.dart';
import '../../members/models/member.dart';
import '../../notifications/controllers/message_notifier.dart';
import '../../notifications/controllers/notification_state.dart';
import '../../search/widgets/message_search_panel.dart';
import '../../security/controllers/channel_groups.dart';
import '../../security/widgets/identity_change_banner.dart';
import '../../servers/controllers/session_controller.dart';
import '../../servers/controllers/user_lookup.dart';
import '../controllers/attachment_transfers.dart';
import '../controllers/chat_controller.dart';
import '../controllers/pins.dart';
import '../controllers/typing.dart';
import '../models/mentions.dart';
import '../models/message.dart';
import '../models/message_grouping.dart';
import '../../channels/widgets/channel_label.dart';
import 'chat_composer.dart';
import 'disappearing.dart';
import 'message_row.dart';
import 'typing_line.dart';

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

  final _composerFocus = FocusNode();

  /// The message the composer answers, or the one it is changing.
  ChatMessage? _replyingTo;
  ChatMessage? _editing;

  /// What was being written when [_editing] started, put back when it ends.
  String _draft = '';

  ChatScope get _scope =>
      (serverId: widget.serverId, channelId: widget.channel.id);

  ChannelRef get _channelRef =>
      (serverId: widget.serverId, channelId: widget.channel.id);

  @override
  void initState() {
    super.initState();
    _reading = ref.read(readingChannelProvider.notifier);
    _scrollController.addListener(_onScroll);
    HardwareKeyboard.instance.addHandler(_onKey);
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
      // Neither makes sense in another channel, and text meant as an edit must
      // not be sent there as a message.
      _stopAbout();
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
      if (reading.mounted && reading.state == me) reading.state = null;
    });
    HardwareKeyboard.instance.removeHandler(_onKey);
    _scrollController.removeListener(_onScroll);
    _composerController.dispose();
    _composerFocus.dispose();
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

  /// Cmd+F on Apple platforms, Ctrl+F elsewhere, opens search here, while
  /// nothing is in front of this channel.
  bool _onKey(KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.keyF ||
        !mounted ||
        !(ModalRoute.of(context)?.isCurrent ?? false) ||
        !ref.read(canSearchProvider(widget.serverId))) {
      return false;
    }
    final keyboard = HardwareKeyboard.instance;
    final command = isApplePlatform
        ? keyboard.isMetaPressed && !keyboard.isControlPressed
        : keyboard.isControlPressed && !keyboard.isMetaPressed;
    if (!command || keyboard.isAltPressed || keyboard.isShiftPressed) {
      return false;
    }
    unawaited(
      showMessageSearch(
        context,
        serverId: widget.serverId,
        channelId: widget.channel.id,
      ),
    );
    return true;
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

  // ── Writing ──────────────────────────────────────────────────────────────

  void _startReply(ChatMessage message) {
    setState(() {
      _stopAbout();
      _replyingTo = message;
    });
    _composerFocus.requestFocus();
  }

  void _startEdit(ChatMessage message) {
    setState(() {
      _stopAbout();
      _draft = _composerController.text;
      _editing = message;
      _setComposer(message.text ?? '');
    });
    _composerFocus.requestFocus();
  }

  /// Lets go of what the composer was replying to or editing. Not a [setState]:
  /// its callers are already rebuilding, or inside one.
  void _stopAbout() {
    if (_editing != null) _setComposer(_draft);
    _draft = '';
    _replyingTo = null;
    _editing = null;
  }

  void _setComposer(String text) =>
      _composerController.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );

  /// The server's members as far as they are known, to mention.
  List<Member> get _members =>
      ref.read(membersProvider(widget.serverId)).valueOrNull ?? const [];

  /// The person is writing. Editing something said already is not it.
  void _typed(String text) {
    if (_editing != null || text.trim().isEmpty) return;
    ref.read(typingNotifierProvider(widget.serverId)).typed(widget.channel.id);
  }

  /// The up arrow: the last message this account wrote, if it can be edited.
  void _editLast(String? currentUserId) {
    final last = ref
        .read(chatProvider(_scope))
        .valueOrNull
        ?.messages
        .where((m) => canEditMessage(m, currentUserId: currentUserId))
        .lastOrNull;
    if (last != null) _startEdit(last);
  }

  Future<void> _saveEdit(ChatMessage message) async {
    final text = _composerController.text.trim();
    if (text.isEmpty && message.attachments.isEmpty) {
      _showError('A message cannot be empty. Delete it instead.');
      return;
    }
    final scope = _scope;
    setState(_stopAbout);
    try {
      await ref
          .read(chatProvider(scope).notifier)
          .edit(message, text, mentions: findMentions(text, _members));
    } on ApiException catch (e) {
      if (!mounted) return;
      _showError(e.message);
      // What was typed is not lost, unless something else is being typed.
      if (scope == _scope &&
          _composerController.text.isEmpty &&
          _editing == null) {
        _startEdit(message);
        _setComposer(text);
      }
    }
  }

  Future<void> _send() async {
    if (_editing case final message?) return _saveEdit(message);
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

    final replyTo = _replyingTo?.id;
    final mentions = findMentions(text, _members);
    ref.read(typingNotifierProvider(widget.serverId)).sent();
    _composerController.clear();
    setState(() {
      _stopAbout();
      _files.clear();
      // A message with files can take a while to upload; the composer stays
      // free for the next one meanwhile, since each shows its own progress.
      _sending = files.isEmpty;
    });
    _scrollToBottom();
    try {
      await ref
          .read(chatProvider(_scope).notifier)
          .send(text, files: files, replyTo: replyTo, mentions: mentions);
    } on ApiException catch (e) {
      if (mounted) _showError(e.message);
    } on AttachmentRefused catch (e) {
      if (mounted) _showError(e.message);
    } finally {
      if (mounted && files.isEmpty) setState(() => _sending = false);
    }
  }

  Widget? _about() {
    final message = _editing ?? _replyingTo;
    if (message == null) return null;
    return _About(
      serverId: widget.serverId,
      message: message,
      editing: _editing != null,
    );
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
      // The server cannot see inside an encrypted file, so this device is
      // where a file that is not what its name says is stopped.
      final content = await checkFileContent(
        file.path,
        extension: extensionOf(file.name),
      );
      if (!content.matches) {
        if (mounted) _showError('${file.name}: ${content.problem}');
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
      // A longer edit, or the first reaction, makes the last row taller.
      final grown =
          after == before &&
          previous?.valueOrNull?.messages.lastOrNull?.updates?.length !=
              next.valueOrNull?.messages.lastOrNull?.updates?.length;
      if ((after > before || grown) && _isAtBottom && !_jumping && !detached) {
        _scrollToBottom();
      }
      WidgetsBinding.instance.addPostFrameCallback((_) => _updateReading());
    });
    ref.listen(appLifecycleProvider, (_, _) => _updateReading());
    ref.listen(channelUnreadProvider(_channelRef), (_, _) => _updateReading());
    ref.listen(pendingJumpProvider, (_, next) {
      if (next != null) _checkJump();
    });

    // Kept, for whom to mention, without redrawing for everybody who comes and
    // goes.
    ref.listen(membersProvider(widget.serverId), (_, _) {});

    // Watched so the attach button appears once both are known.
    ref.watch(attachmentPolicyProvider(widget.serverId));
    ref.watch(channelGroupsProvider(widget.serverId));
    final canAttach = _canAttach;
    final canSend =
        widget.channel.type == ChannelType.text &&
        widget.channel.canSendMessages;
    final canReply = canSend && ref.watch(repliesProvider(widget.serverId));
    final canUpdate =
        canSend && ref.watch(messageUpdatesProvider(widget.serverId));

    final column = Column(
      children: [
        ChatTopBar(
          channel: widget.channel,
          title: channelTitle(ref, widget.serverId, widget.channel),
          leading: widget.leading,
          status: DisappearingBadge(
            serverId: widget.serverId,
            channel: widget.channel,
          ),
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
                  channelName: channelLabel(
                    ref,
                    widget.serverId,
                    widget.channel,
                  ),
                  direct: widget.channel.isDirect,
                  currentUserId: currentUserId,
                  canManageMessages: widget.channel.canManageMessages,
                  canUpdate: canUpdate,
                  onReply: canReply ? _startReply : null,
                  onEdit: _startEdit,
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
        TypingLine(scope: _scope),
        ChatComposer(
          label: channelLabel(ref, widget.serverId, widget.channel),
          controller: _composerController,
          focusNode: _composerFocus,
          about: _about(),
          onCancelAbout: () => setState(_stopAbout),
          onEditLast: canUpdate ? () => _editLast(currentUserId) : null,
          editing: _editing != null,
          onChanged: _typed,
          suggest: canReply
              ? (prefix) => suggestMentions(
                  prefix,
                  _members,
                  currentUserId: currentUserId,
                )
              : null,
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

/// The line above the composer that says what is being written.
class _About extends ConsumerWidget {
  const _About({
    required this.serverId,
    required this.message,
    required this.editing,
  });

  final String serverId;
  final ChatMessage message;
  final bool editing;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final name = displayNameFor(ref, (
      serverId: serverId,
      userId: message.authorId,
    ));
    return Row(
      children: [
        Icon(
          editing ? Icons.edit_outlined : Icons.reply,
          size: 16,
          color: scheme.primary,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            editing
                ? 'Editing your message'
                : 'Replying to $name: ${messageSummary(message)}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ),
      ],
    );
  }
}

class _Timeline extends ConsumerWidget {
  const _Timeline({
    required this.scope,
    required this.timeline,
    required this.channelName,
    required this.direct,
    required this.currentUserId,
    required this.canManageMessages,
    required this.canUpdate,
    required this.onReply,
    required this.onEdit,
    required this.scrollController,
    this.highlightId,
    this.targetKey,
  });

  final ChatScope scope;
  final ChatTimeline timeline;
  final String channelName;
  final bool direct;

  /// The message lit up after opening the channel at it, whose row carries
  /// [targetKey] so it can be scrolled to.
  final String? highlightId;
  final GlobalKey? targetKey;

  /// Who is signed in, for telling which messages are theirs.
  final String? currentUserId;

  /// Whether we may delete *other* members' messages in this channel.
  final bool canManageMessages;

  /// Whether we may react to messages here, and edit our own.
  final bool canUpdate;

  /// Starts a reply (null where we may not), or an edit.
  final ValueChanged<ChatMessage>? onReply;
  final ValueChanged<ChatMessage> onEdit;
  final ScrollController scrollController;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final messages = timeline.all;
    if (messages.isEmpty && !timeline.hasOlder) {
      return _EmptyChannelState(channelName: channelName, direct: direct);
    }

    final byId = {for (final m in messages) m.id: m};

    // The header row is the "load earlier" affordance, so it scrolls with
    // the history it belongs to rather than floating over it.
    final headerCount = timeline.hasOlder ? 1 : 0;
    // Reading older history, the footer is the way back to the present.
    final footerCount = timeline.isDetached ? 1 : 0;

    return ListView.builder(
      controller: scrollController,
      padding: const EdgeInsets.fromLTRB(Gap.s, Gap.m, Gap.s, Gap.s),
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
        final at = index - headerCount;
        final message = messages[at];
        final previous = at == 0 ? null : messages[at - 1];
        final highlighted = message.id == highlightId;
        final row = MessageRow(
          key: ValueKey(message.id),
          scope: scope,
          message: message,
          currentUserId: currentUserId,
          repliedTo: byId[message.replyTo],
          canReact: canUpdate && canUpdateMessage(message),
          canPin:
              canManageMessages &&
              ref.watch(pinsSupportedProvider(scope.serverId)) &&
              !message.deleted &&
              message.status == MessageStatus.sent,
          onReply: onReply != null && canUpdateMessage(message)
              ? () => onReply!(message)
              : null,
          onEdit:
              canUpdate && canEditMessage(message, currentUserId: currentUserId)
              ? () => onEdit(message)
              : null,
          highlighted: highlighted,
          continuation: continuesPrevious(previous, message),
          canDelete: canDeleteMessage(
            message,
            currentUserId: currentUserId,
            canManageMessages: canManageMessages,
          ),
        );
        final target = highlighted && targetKey != null
            ? KeyedSubtree(key: targetKey, child: row)
            : row;
        if (!startsDay(previous, message)) return target;
        // In the message's own item, so there are still as many items as
        // messages: opening the channel at one counts on it.
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _DayMarker(day: message.sentAt.toLocal()),
            target,
          ],
        );
      },
    );
  }
}

/// The date, where a new day begins in the conversation.
class _DayMarker extends StatelessWidget {
  const _DayMarker({required this.day});

  final DateTime day;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final format = day.year == DateTime.now().year
        ? DateFormat.MMMMEEEEd()
        : DateFormat.yMMMMEEEEd();
    return Padding(
      // Lined up with the words rather than the pictures.
      padding: const EdgeInsets.fromLTRB(56, 18, Gap.s, Gap.xs),
      child: LayoutBuilder(
        builder: (context, constraints) => Row(
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: constraints.maxWidth - Gap.m,
              ),
              child: Semantics(
                header: true,
                child: Text(
                  format.format(day),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
            const SizedBox(width: Gap.m),
            const Expanded(child: Divider()),
          ],
        ),
      ),
    );
  }
}

/// The bar above a chat: the menu button on a phone, the channel's icon, name
/// and topic, and the layout's buttons.
class ChatTopBar extends StatelessWidget {
  const ChatTopBar({
    super.key,
    required this.channel,
    required this.title,
    this.leading,
    this.status,
    required this.actions,
  });

  final Channel channel;

  /// Its name, or for a direct channel the other member's.
  final String title;
  final Widget? leading;

  /// Something to show about the channel just before [actions]: how long its
  /// messages last.
  final Widget? status;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final titleText = Text(
      title,
      style: Theme.of(context).textTheme.titleMedium?.place,
      maxLines: 1,
      softWrap: false,
      overflow: TextOverflow.ellipsis,
    );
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
              channelIcon(channel),
              size: 20,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
            const SizedBox(width: 6),
            // The name gives way before the buttons do: on a phone a long
            // one ends in an ellipsis rather than pushing them off. Beside a
            // topic it takes what it needs, up to two fifths of the room.
            Expanded(
              child: switch (channel.topic) {
                final topic? => LayoutBuilder(
                  builder: (context, constraints) => Row(
                    children: [
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: constraints.maxWidth * 0.4,
                        ),
                        child: titleText,
                      ),
                      Expanded(
                        child: _Topic(name: channel.name, topic: topic),
                      ),
                    ],
                  ),
                ),
                null => titleText,
              },
            ),
            ?status,
            ...actions,
            const SizedBox(width: 8),
          ],
        ),
      ),
    );
  }
}

/// A channel's topic beside its name, on one line; the whole of it on a tap.
class _Topic extends StatelessWidget {
  const _Topic({required this.name, required this.topic});

  final String name;
  final String topic;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    return InkWell(
      borderRadius: BorderRadius.circular(Corner.small),
      onTap: () => showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('#$name'),
          content: SelectableText(topic),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Close'),
            ),
          ],
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Row(
          children: [
            Container(
              width: 1,
              height: 18,
              color: muted.withValues(alpha: 0.4),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                topic,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(color: muted),
              ),
            ),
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
  const _EmptyChannelState({required this.channelName, required this.direct});

  /// With its mark: `#general`, `@alice`.
  final String channelName;
  final bool direct;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // Where the first message will be: at the bottom, over the composer.
    return Align(
      alignment: AlignmentDirectional.bottomStart,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(Gap.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              direct ? channelName : 'Welcome to $channelName',
              style: theme.textTheme.headlineMedium?.place,
            ),
            const SizedBox(height: Gap.s),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Text(
                direct
                    ? 'Only the two of you can read what is said here: not the '
                          'server, and not its owner.'
                    : 'This is the beginning of the channel. Say something.',
                style: theme.textTheme.bodyLarge?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
