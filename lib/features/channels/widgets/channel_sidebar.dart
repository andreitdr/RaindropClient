import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/layout/layout_slot.dart';
import '../../../core/models/server_profile.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/network/channels_api.dart';
import '../../../core/network/notifications_api.dart';
import '../../../core/network/users_api.dart';
import '../../../core/platform/platform_info.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/widgets/adaptive.dart';
import '../../../core/widgets/panel.dart';
import '../../../core/widgets/section_heading.dart';
import '../../chat/widgets/disappearing.dart';
import '../../home/layout/main_layout_ids.dart';
import '../../members/controllers/own_username.dart';
import '../../members/widgets/member_avatar.dart';
import '../../members/widgets/open_reports_badge.dart';
import '../../members/widgets/profile_editor.dart';
import '../../notifications/controllers/notification_state.dart';
import '../../notifications/widgets/notification_menu.dart';
import '../../servers/controllers/server_permissions.dart';
import '../../servers/controllers/session_controller.dart';
import '../../servers/widgets/server_actions.dart';
import '../../voice/controllers/voice_roster_controller.dart';
import '../../voice/widgets/voice_controls.dart';
import '../../voice/widgets/voice_participant_tile.dart';
import '../controllers/channels_controller.dart';
import '../controllers/selected_channel_controller.dart';
import '../models/channel.dart';
import 'channel_label.dart';
import 'channel_name_dialog.dart';
import 'text_entry_dialog.dart';

/// The second pane: the active server's name up top, its channel list in
/// the middle, and a persistent footer showing who's signed in.
class ChannelSidebar extends ConsumerWidget {
  const ChannelSidebar({
    super.key,
    required this.server,
    required this.currentUser,
    this.width = 240,
  });

  final ServerProfile server;
  final UserProfile currentUser;

  /// Set by the layout; the narrow layout's drawer uses the default.
  final double width;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selectedChannelId = ref.watch(selectedChannelIdProvider);
    final channelsAsync = ref.watch(channelsProvider(server.id));
    // Creating a channel is a server-wide permission, so it is not on any
    // channel. Unknown (still loading, or an older server) reads as "no".
    final roles = ref.watch(serverPermissionsProvider(server.id)).valueOrNull;
    final mayCreate = canCreateChannels(roles);
    // Order, categories and topics: a server that offers them, and the
    // server-wide permission to rename channels.
    final layoutSupported =
        ref
            .watch(serverInfoProvider(server.id))
            .valueOrNull
            ?.capabilities
            .contains(channelLayoutCapability) ??
        false;
    final mayArrange = layoutSupported && canArrangeChannels(roles);
    final categories = ref.watch(channelCategoriesProvider(server.id));

    return SizedBox(
      width: width,
      child: Panel(
        color: context.surfaces.sidebar,
        child: Column(
          children: [
            SafeArea(
              bottom: false,
              left: false,
              right: false,
              child: _SidebarHeader(server: server),
            ),
            Expanded(
              child: channelsAsync.when(
                loading: () => const Center(child: AdaptiveActivityIndicator()),
                error: (err, _) => _ChannelsError(
                  error: err,
                  onRetry: () =>
                      ref.read(channelsProvider(server.id).notifier).refresh(),
                ),
                data: (channels) => channels.isEmpty
                    ? _NoChannels(
                        onCreate: mayCreate
                            ? (type) =>
                                  _createChannel(context, ref, server.id, type)
                            : null,
                      )
                    : ListView(
                        padding: const EdgeInsets.only(bottom: Gap.m),
                        children: [
                          for (final section in sectionsOf(
                            channels,
                            categories: categories,
                            alwaysShowText: mayCreate,
                            alwaysShowVoice: mayCreate,
                          ))
                            _CategorySection(
                              serverId: server.id,
                              currentUserId: currentUser.userId,
                              section: section,
                              categories: categories,
                              mayArrange: mayArrange,
                              layoutSupported: layoutSupported,
                              selectedChannelId: resolveChannel(
                                channels,
                                selectedChannelId,
                              )?.id,
                              onSelect: (id) => ref
                                  .read(selectedChannelIdProvider.notifier)
                                  .select(id),
                              // Text and voice can be made; a kind this
                              // build does not know cannot.
                              onCreate:
                                  mayCreate &&
                                      section.type != null &&
                                      section.type != ChannelType.unknown
                                  ? () => _createChannel(
                                      context,
                                      ref,
                                      server.id,
                                      section.type!,
                                    )
                                  : null,
                              onRename: (channel) => _renameChannel(
                                context,
                                ref,
                                server.id,
                                channel,
                              ),
                              onDelete: (channel) => _deleteChannel(
                                context,
                                ref,
                                server.id,
                                channel,
                              ),
                            ),
                          if (directChannels(channels) case final direct
                              when direct.isNotEmpty)
                            _DirectSection(
                              serverId: server.id,
                              channels: direct,
                              selectedChannelId: resolveChannel(
                                channels,
                                selectedChannelId,
                              )?.id,
                              onSelect: (id) => ref
                                  .read(selectedChannelIdProvider.notifier)
                                  .select(id),
                            ),
                          if (mayArrange)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: TextButton.icon(
                                  onPressed: () =>
                                      _createCategory(context, ref, server.id),
                                  icon: const Icon(
                                    Icons.create_new_folder_outlined,
                                    size: 18,
                                  ),
                                  label: const Text('New category'),
                                ),
                              ),
                            ),
                        ],
                      ),
              ),
            ),
            // Whichever server the call is on: it follows the user around.
            const VoiceConnectionBar(),
            _UserPanel(serverId: server.id, currentUser: currentUser),
          ],
        ),
      ),
    );
  }
}

// ── Channel actions ────────────────────────────────────────────────────────
//
// Plain functions rather than methods so the tiles stay dumb: a tile knows
// which actions it was given and offers them, nothing more. The server checks
// every one of these again, so a permission that changed under an open menu
// still ends in a message rather than in a change.

Future<void> _createChannel(
  BuildContext context,
  WidgetRef ref,
  String serverId,
  ChannelType type,
) {
  // Read up front: the notifiers outlive this widget, `ref` does not, and
  // the layout can change under an open dialog.
  final channels = ref.read(channelsProvider(serverId).notifier);
  final selected = ref.read(selectedChannelIdProvider.notifier);
  final voice = type == ChannelType.voice;

  return showChannelNameDialog(
    context,
    title: voice ? 'Create voice channel' : 'Create text channel',
    confirmLabel: 'Create',
    icon: voice ? Icons.volume_up_outlined : Icons.tag,
    onSubmit: (name) async {
      final channel = await channels.create(name, type: type);
      selected.select(channel.id);
      // In the narrow layout the sidebar lives in a drawer that would
      // otherwise stay open over the channel that was just made.
      if (!context.mounted) return;
      final scaffold = Scaffold.maybeOf(context);
      if (scaffold != null && scaffold.isDrawerOpen) scaffold.closeDrawer();
    },
  );
}

Future<void> _renameChannel(
  BuildContext context,
  WidgetRef ref,
  String serverId,
  Channel channel,
) {
  final channels = ref.read(channelsProvider(serverId).notifier);
  return showChannelNameDialog(
    context,
    title: 'Rename channel',
    confirmLabel: 'Rename',
    initialName: channel.name,
    icon: channel.type == ChannelType.voice
        ? Icons.volume_up_outlined
        : Icons.tag,
    onSubmit: (name) => channels.rename(channel.id, name),
  );
}

Future<void> _deleteChannel(
  BuildContext context,
  WidgetRef ref,
  String serverId,
  Channel channel,
) async {
  final voice = channel.type == ChannelType.voice;
  final confirmed = await showAdaptiveConfirm(
    context,
    title: voice ? 'Delete ${channel.name}?' : 'Delete #${channel.name}?',
    message: voice
        ? 'This deletes the voice channel for everyone, and ends its call for '
              'anybody in it. It can\'t be undone.'
        : 'This deletes the channel and every message in it, for everyone. It '
              'can\'t be undone. The server owner keeps a copy of any messages '
              'sent before end-to-end encryption.',
    confirmLabel: 'Delete',
    destructive: true,
  );
  if (!confirmed || !context.mounted) return;

  final channels = ref.read(channelsProvider(serverId).notifier);
  try {
    await channels.delete(channel.id);
  } on ApiException catch (e) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(e.message)));
  }
}

Future<void> _showError(
  BuildContext context,
  Future<void> Function() work,
) async {
  try {
    await work();
  } on ApiException catch (e) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(e.message)));
  }
}

Future<void> _createCategory(
  BuildContext context,
  WidgetRef ref,
  String serverId,
) {
  final channels = ref.read(channelsProvider(serverId).notifier);
  return showTextDialog(
    context,
    title: 'New category',
    label: 'Name',
    confirmLabel: 'Create',
    maxLength: 64,
    onSubmit: channels.createCategory,
  );
}

Future<void> _editTopic(
  BuildContext context,
  WidgetRef ref,
  String serverId,
  Channel channel,
) {
  final channels = ref.read(channelsProvider(serverId).notifier);
  return showTextDialog(
    context,
    title: 'Topic of #${channel.name}',
    label: 'What this channel is about',
    confirmLabel: 'Save',
    initial: channel.topic ?? '',
    maxLength: 1024,
    allowEmpty: true,
    note:
        'Everyone who can see the channel sees its topic, and so can the '
        'server, as with its name.',
    onSubmit: (topic) => channels.setTopic(channel.id, topic),
  );
}

/// Asks which category to move [channel] to, and moves it there, at the end.
Future<void> _moveToCategory(
  BuildContext context,
  WidgetRef ref,
  String serverId,
  Channel channel,
  List<CategorySummary> categories,
) async {
  final channels = ref.read(channelsProvider(serverId).notifier);
  const none = '';
  final choice = await showDialog<String>(
    context: context,
    builder: (context) => SimpleDialog(
      title: Text('Move ${channel.name} to'),
      children: [
        for (final (id, name) in [
          (none, 'No category'),
          for (final c in categories) (c.categoryId, c.name),
        ])
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, id),
            child: Row(
              children: [
                Expanded(child: Text(name)),
                if ((channel.categoryId ?? none) == id)
                  const Icon(Icons.check, size: 18),
              ],
            ),
          ),
      ],
    ),
  );
  if (choice == null || !context.mounted) return;
  await _showError(
    context,
    () => channels.move(channel.id, categoryId: choice == none ? null : choice),
  );
}

/// A server can genuinely have no channels — nobody has created one yet. A
/// member who may create channels is offered the button; anybody else is told
/// who to wait for, rather than shown an empty box that looks broken.
class _NoChannels extends StatelessWidget {
  const _NoChannels({this.onCreate});

  /// Null when the account may not create channels.
  final ValueChanged<ChannelType>? onCreate;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            onCreate != null
                ? 'No channels here yet. Create the first one to give '
                      'everybody somewhere to talk.'
                : 'No channels here yet. Someone with permission to create '
                      'channels has to make one before there is anywhere to '
                      'talk.',
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: scheme.onSurfaceVariant),
          ),
          if (onCreate case final create?) ...[
            const SizedBox(height: 12),
            FilledButton.tonalIcon(
              onPressed: () => create(ChannelType.text),
              icon: const Icon(Icons.tag, size: 18),
              label: const Text('Create a text channel'),
            ),
            const SizedBox(height: 8),
            FilledButton.tonalIcon(
              onPressed: () => create(ChannelType.voice),
              icon: const Icon(Icons.volume_up_outlined, size: 18),
              label: const Text('Create a voice channel'),
            ),
          ],
        ],
      ),
    );
  }
}

class _ChannelsError extends StatelessWidget {
  const _ChannelsError({required this.error, required this.onRetry});

  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            error is ApiException
                ? (error as ApiException).message
                : 'Could not load this server\'s channels.',
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: scheme.error),
          ),
          const SizedBox(height: 8),
          TextButton(onPressed: onRetry, child: const Text('Try again')),
        ],
      ),
    );
  }
}

class _SidebarHeader extends StatelessWidget {
  const _SidebarHeader({required this.server});

  final ServerProfile server;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(Gap.s, Gap.s, Gap.s, 0),
      child: InkWell(
        borderRadius: BorderRadius.circular(Corner.control),
        onTap: () => context.push(serverSettingsRoute(server.id)),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Gap.s, vertical: 10),
          child: Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        server.displayName,
                        maxLines: 1,
                        style: theme.textTheme.titleLarge?.place,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    OpenReportsBadge(serverId: server.id),
                  ],
                ),
              ),
              Icon(
                Icons.settings_outlined,
                size: 18,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

enum _CategoryAction { rename, up, down, delete }

/// One heading and its channels: the channels of one kind in no category, or
/// a category's. Where the account may arrange channels, a channel can be
/// dragged onto another (it goes before it) or onto a heading (it goes at the
/// end there) on a desktop, and a category has a menu of its own.
class _CategorySection extends ConsumerWidget {
  const _CategorySection({
    required this.serverId,
    required this.currentUserId,
    required this.section,
    required this.categories,
    required this.mayArrange,
    required this.layoutSupported,
    required this.selectedChannelId,
    required this.onSelect,
    required this.onRename,
    required this.onDelete,
    this.onCreate,
  });

  final String serverId;
  final String currentUserId;
  final ChannelSection section;
  final List<CategorySummary> categories;
  final bool mayArrange;
  final bool layoutSupported;
  final String? selectedChannelId;
  final ValueChanged<String> onSelect;
  final ValueChanged<Channel> onRename;
  final ValueChanged<Channel> onDelete;

  /// Null when this group has no "create" button — the account may not
  /// create channels, or the group is a kind this build cannot create.
  final VoidCallback? onCreate;

  String? get _categoryId => section.category?.categoryId;

  Future<void> _move(
    BuildContext context,
    WidgetRef ref,
    String channelId, {
    String? beforeId,
  }) => _showError(
    context,
    () => ref
        .read(channelsProvider(serverId).notifier)
        .move(channelId, categoryId: _categoryId, beforeId: beforeId),
  );

  /// One place up or down among the channels under this heading.
  Future<void> _step(
    BuildContext context,
    WidgetRef ref,
    Channel channel,
    int by,
  ) {
    final list = section.channels;
    final at = list.indexWhere((c) => c.id == channel.id);
    // Before the one above, or before the one after the next (the end when
    // there is none).
    final beforeIndex = by < 0 ? at - 1 : at + 2;
    return _move(
      context,
      ref,
      channel.id,
      beforeId: beforeIndex < list.length ? list[beforeIndex].id : null,
    );
  }

  Future<void> _categoryMenu(
    BuildContext context,
    WidgetRef ref,
    Offset at,
  ) async {
    final category = section.category!;
    final index = categories.indexWhere(
      (c) => c.categoryId == category.categoryId,
    );
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final scheme = Theme.of(context).colorScheme;
    final channels = ref.read(channelsProvider(serverId).notifier);
    PopupMenuItem<_CategoryAction> item(
      _CategoryAction value,
      IconData icon,
      String label, {
      bool enabled = true,
      Color? color,
    }) => PopupMenuItem(
      value: value,
      enabled: enabled,
      child: ListTile(
        leading: Icon(icon, color: color),
        title: Text(
          label,
          style: color == null ? null : TextStyle(color: color),
        ),
        contentPadding: EdgeInsets.zero,
        dense: true,
      ),
    );
    final action = await showMenu<_CategoryAction>(
      context: context,
      position: RelativeRect.fromRect(
        at & Size.zero,
        Offset.zero & overlay.size,
      ),
      items: [
        item(_CategoryAction.rename, Icons.edit_outlined, 'Rename category'),
        item(
          _CategoryAction.up,
          Icons.arrow_upward,
          'Move up',
          enabled: index > 0,
        ),
        item(
          _CategoryAction.down,
          Icons.arrow_downward,
          'Move down',
          enabled: index < categories.length - 1,
        ),
        item(
          _CategoryAction.delete,
          Icons.delete_outline,
          'Delete category',
          color: scheme.error,
        ),
      ],
    );
    if (!context.mounted) return;
    switch (action) {
      case _CategoryAction.rename:
        await showTextDialog(
          context,
          title: 'Rename category',
          label: 'Name',
          confirmLabel: 'Rename',
          initial: category.name,
          maxLength: 64,
          onSubmit: (name) =>
              channels.renameCategory(category.categoryId, name),
        );
      case _CategoryAction.up:
        await _showError(
          context,
          () => channels.moveCategory(category.categoryId, -1),
        );
      case _CategoryAction.down:
        await _showError(
          context,
          () => channels.moveCategory(category.categoryId, 1),
        );
      case _CategoryAction.delete:
        final confirmed = await showAdaptiveConfirm(
          context,
          title: 'Delete ${category.name}?',
          message: 'Its channels stay, outside any category.',
          confirmLabel: 'Delete',
          destructive: true,
        );
        if (!confirmed || !context.mounted) return;
        await _showError(
          context,
          () => channels.deleteCategory(category.categoryId),
        );
      case null:
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final category = section.category;
    final canDrag = mayArrange && isDesktopPlatform;

    Widget header = Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        onCreate == null && category == null ? 14 : 8,
        8,
        2,
      ),
      child: Row(
        children: [
          Expanded(child: SectionHeading(section.title)),
          if (onCreate != null)
            IconButton(
              icon: const Icon(Icons.add, size: 18),
              tooltip: section.type == ChannelType.voice
                  ? 'Create voice channel'
                  : 'Create text channel',
              visualDensity: VisualDensity.compact,
              onPressed: onCreate,
            )
          else if (category != null && mayArrange)
            Builder(
              builder: (buttonContext) => IconButton(
                icon: const Icon(Icons.more_horiz, size: 18),
                tooltip: 'Category options',
                visualDensity: VisualDensity.compact,
                onPressed: () {
                  final box = buttonContext.findRenderObject() as RenderBox;
                  _categoryMenu(
                    context,
                    ref,
                    box.localToGlobal(box.size.bottomLeft(Offset.zero)),
                  );
                },
              ),
            )
          else
            const SizedBox(width: 8),
        ],
      ),
    );
    if (canDrag) {
      // Dropped on the heading: at the end here. Its own name, since the
      // builder runs after [header] has become the target around it.
      final inner = header;
      header = DragTarget<Channel>(
        onWillAcceptWithDetails: (_) => true,
        onAcceptWithDetails: (d) => _move(context, ref, d.data.id),
        builder: (context, candidates, _) =>
            _DropHighlight(active: candidates.isNotEmpty, child: inner),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        header,
        for (final (index, channel) in section.channels.indexed) ...[
          _ChannelTile(
            serverId: serverId,
            channel: channel,
            selected: channel.id == selectedChannelId,
            onTap: () => onSelect(channel.id),
            // Offered only what the server would allow us to do here.
            onRename: channel.canRename ? () => onRename(channel) : null,
            onDelete: channel.canDelete ? () => onDelete(channel) : null,
            onEditTopic:
                layoutSupported &&
                    channel.canRename &&
                    channel.type == ChannelType.text
                ? () => _editTopic(context, ref, serverId, channel)
                : null,
            onMoveUp: mayArrange && index > 0
                ? () => _step(context, ref, channel, -1)
                : null,
            onMoveDown: mayArrange && index < section.channels.length - 1
                ? () => _step(context, ref, channel, 1)
                : null,
            onMoveToCategory: mayArrange && categories.isNotEmpty
                ? () => _moveToCategory(
                    context,
                    ref,
                    serverId,
                    channel,
                    categories,
                  )
                : null,
            draggable: canDrag,
            onDropBefore: canDrag
                ? (dropped) =>
                      _move(context, ref, dropped.id, beforeId: channel.id)
                : null,
          ),
          if (channel.type == ChannelType.voice)
            _VoiceChannelParticipants(
              serverId: serverId,
              channelId: channel.id,
              currentUserId: currentUserId,
            ),
        ],
      ],
    );
  }
}

/// The direct channels, under a heading of their own: each is named after the
/// other member, and has only the menu every text channel has (mark as read,
/// mute) — nobody renames, moves or deletes one.
class _DirectSection extends StatelessWidget {
  const _DirectSection({
    required this.serverId,
    required this.channels,
    required this.selectedChannelId,
    required this.onSelect,
  });

  final String serverId;
  final List<Channel> channels;
  final String? selectedChannelId;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeading(
          'Direct messages',
          padding: EdgeInsets.fromLTRB(16, 14, 8, 6),
        ),
        for (final channel in channels)
          _ChannelTile(
            serverId: serverId,
            channel: channel,
            selected: channel.id == selectedChannelId,
            onTap: () => onSelect(channel.id),
          ),
      ],
    );
  }
}

/// A line above what a dragged channel would land before.
class _DropHighlight extends StatelessWidget {
  const _DropHighlight({required this.active, required this.child});

  final bool active;
  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      border: Border(
        top: BorderSide(
          color: active
              ? Theme.of(context).colorScheme.primary
              : Colors.transparent,
          width: 2,
        ),
      ),
    ),
    child: child,
  );
}

/// Who is in a voice channel's call, listed under it — visible to anybody who
/// can see the channel, whether or not they are in the call themselves.
class _VoiceChannelParticipants extends ConsumerWidget {
  const _VoiceChannelParticipants({
    required this.serverId,
    required this.channelId,
    required this.currentUserId,
  });

  final String serverId;
  final String channelId;
  final String currentUserId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final participants =
        ref
            .watch(voiceRosterProvider(serverId))
            .valueOrNull
            ?.inChannel(channelId) ??
        const [];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final participant in participants)
          VoiceParticipantRow(
            serverId: serverId,
            participant: participant,
            isCurrentUser: participant.userId == currentUserId,
          ),
      ],
    );
  }
}

enum _ChannelAction {
  markAsRead,
  mute,
  unmute,
  rename,
  topic,
  disappearing,
  moveUp,
  moveDown,
  moveToCategory,
  delete,
}

/// One channel in the list. Selecting is a tap; everything else is a menu
/// reached the way each platform reaches one: a hover-revealed button and a
/// right-click on desktop, a long press on touch. A text channel's menu marks
/// it read and mutes it, on a server that keeps both; rename and delete are
/// there when the account may do them. A channel with none of these has no
/// menu at all.
///
/// An unread channel has a lamp and a bolder name; a muted one is dimmed with
/// a crossed-out bell, and never shows as unread.
class _ChannelTile extends ConsumerStatefulWidget {
  const _ChannelTile({
    required this.serverId,
    required this.channel,
    required this.selected,
    required this.onTap,
    this.onRename,
    this.onDelete,
    this.onEditTopic,
    this.onMoveUp,
    this.onMoveDown,
    this.onMoveToCategory,
    this.draggable = false,
    this.onDropBefore,
  });

  final String serverId;
  final Channel channel;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onRename;
  final VoidCallback? onDelete;
  final VoidCallback? onEditTopic;
  final VoidCallback? onMoveUp;
  final VoidCallback? onMoveDown;
  final VoidCallback? onMoveToCategory;

  /// Whether the tile can be dragged to another place (desktop only).
  final bool draggable;

  /// A channel dropped on this tile, to go just before it.
  final ValueChanged<Channel>? onDropBefore;

  @override
  ConsumerState<_ChannelTile> createState() => _ChannelTileState();
}

class _ChannelTileState extends ConsumerState<_ChannelTile> {
  bool _hovered = false;

  bool get _hasNotificationActions =>
      widget.channel.type == ChannelType.text &&
      ref.watch(
        notificationStateProvider(widget.serverId)
            .select((state) => state.supported),
      );

  bool get _hasArrangeActions =>
      widget.onEditTopic != null ||
      widget.onMoveUp != null ||
      widget.onMoveDown != null ||
      widget.onMoveToCategory != null;

  /// Whether this account may make the channel's messages disappear here.
  bool get _mayDisappear =>
      widget.channel.canSetDisappearing &&
      ref.watch(disappearingSupportedProvider(widget.serverId));

  bool get _hasMenu =>
      _mayDisappear ||
      _hasNotificationActions ||
      _hasArrangeActions ||
      widget.onRename != null ||
      widget.onDelete != null;

  NotificationScope get _scope => NotificationScope.channel(widget.channel.id);

  Future<void> _openMenu(Offset globalPosition) async {
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final scheme = Theme.of(context).colorScheme;
    final notifications = ref.read(notificationStateProvider(widget.serverId));
    final mute = notifications.channelMute(widget.channel.id);
    final serverMuted = notifications.activeServerMute != null;
    final withNotifications = _hasNotificationActions;

    final action = await showMenu<_ChannelAction>(
      context: context,
      position: RelativeRect.fromRect(
        globalPosition & Size.zero,
        Offset.zero & overlay.size,
      ),
      items: [
        if (withNotifications) ...[
          PopupMenuItem(
            value: _ChannelAction.markAsRead,
            enabled:
                notifications.channels[widget.channel.id]?.hasUnread ?? false,
            child: const ListTile(
              leading: Icon(Icons.mark_chat_read_outlined),
              title: Text('Mark as read'),
              contentPadding: EdgeInsets.zero,
              dense: true,
            ),
          ),
          if (mute == null)
            PopupMenuItem(
              value: _ChannelAction.mute,
              child: ListTile(
                leading: const Icon(Icons.notifications_off_outlined),
                title: const Text('Mute channel…'),
                // Muting the channel still means something once the server
                // is unmuted again.
                subtitle: serverMuted
                    ? const Text('The server is muted')
                    : null,
                contentPadding: EdgeInsets.zero,
                dense: true,
              ),
            )
          else
            PopupMenuItem(
              value: _ChannelAction.unmute,
              child: ListTile(
                leading: const Icon(Icons.notifications_active_outlined),
                title: Text(unmuteLabel('channel', mute)),
                contentPadding: EdgeInsets.zero,
                dense: true,
              ),
            ),
          if (widget.onRename != null ||
              widget.onDelete != null ||
              _hasArrangeActions ||
              _mayDisappear)
            const PopupMenuDivider(),
        ],
        if (_mayDisappear)
          PopupMenuItem(
            value: _ChannelAction.disappearing,
            child: ListTile(
              leading: const Icon(Icons.timer_outlined),
              title: const Text('Disappearing messages…'),
              subtitle: widget.channel.disappearAfter == null
                  ? null
                  : Text(disappearingLabel(widget.channel.disappearAfter!)),
              contentPadding: EdgeInsets.zero,
              dense: true,
            ),
          ),
        if (widget.onRename != null)
          const PopupMenuItem(
            value: _ChannelAction.rename,
            child: ListTile(
              leading: Icon(Icons.edit_outlined),
              title: Text('Rename channel'),
              contentPadding: EdgeInsets.zero,
              dense: true,
            ),
          ),
        if (widget.onEditTopic != null)
          const PopupMenuItem(
            value: _ChannelAction.topic,
            child: ListTile(
              leading: Icon(Icons.short_text),
              title: Text('Edit topic…'),
              contentPadding: EdgeInsets.zero,
              dense: true,
            ),
          ),
        if (widget.onMoveUp != null)
          const PopupMenuItem(
            value: _ChannelAction.moveUp,
            child: ListTile(
              leading: Icon(Icons.arrow_upward),
              title: Text('Move up'),
              contentPadding: EdgeInsets.zero,
              dense: true,
            ),
          ),
        if (widget.onMoveDown != null)
          const PopupMenuItem(
            value: _ChannelAction.moveDown,
            child: ListTile(
              leading: Icon(Icons.arrow_downward),
              title: Text('Move down'),
              contentPadding: EdgeInsets.zero,
              dense: true,
            ),
          ),
        if (widget.onMoveToCategory != null)
          const PopupMenuItem(
            value: _ChannelAction.moveToCategory,
            child: ListTile(
              leading: Icon(Icons.drive_file_move_outline),
              title: Text('Move to category…'),
              contentPadding: EdgeInsets.zero,
              dense: true,
            ),
          ),
        if (widget.onDelete != null)
          PopupMenuItem(
            value: _ChannelAction.delete,
            child: ListTile(
              leading: Icon(Icons.delete_outline, color: scheme.error),
              title: Text(
                'Delete channel',
                style: TextStyle(color: scheme.error),
              ),
              contentPadding: EdgeInsets.zero,
              dense: true,
            ),
          ),
      ],
    );
    if (!mounted) return;

    final controller = ref.read(
      notificationStateProvider(widget.serverId).notifier,
    );
    switch (action) {
      case _ChannelAction.markAsRead:
        final latest = notifications.channels[widget.channel.id]?.latest;
        if (latest != null) {
          await controller.markChannelRead(widget.channel.id, latest.messageId);
        }
      case _ChannelAction.mute:
        final choice = await showMuteMenu(context, globalPosition);
        if (choice == null) return;
        await _changeMute(controller.mute(_scope, choice.duration));
      case _ChannelAction.unmute:
        await _changeMute(controller.unmute(_scope));
      case _ChannelAction.rename:
        widget.onRename?.call();
      case _ChannelAction.topic:
        widget.onEditTopic?.call();
      case _ChannelAction.disappearing:
        await showDisappearingDialog(
          context,
          ref,
          serverId: widget.serverId,
          channel: widget.channel,
        );
      case _ChannelAction.moveUp:
        widget.onMoveUp?.call();
      case _ChannelAction.moveDown:
        widget.onMoveDown?.call();
      case _ChannelAction.moveToCategory:
        widget.onMoveToCategory?.call();
      case _ChannelAction.delete:
        widget.onDelete?.call();
      case null:
    }
  }

  Future<void> _changeMute(Future<void> change) async {
    try {
      await change;
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final channel = widget.channel;
    final selected = widget.selected;
    final showMoreButton = _hasMenu && isDesktopPlatform;
    final channelRef = (serverId: widget.serverId, channelId: channel.id);
    final unread =
        channel.type == ChannelType.text &&
        ref.watch(channelUnreadProvider(channelRef));
    final muted =
        channel.type == ChannelType.text &&
        ref.watch(
          notificationStateProvider(widget.serverId)
              .select((state) => state.channelMute(channel.id) != null),
        );

    final nameColor = selected || unread
        ? scheme.onSurface
        : muted
        ? scheme.onSurfaceVariant.withValues(alpha: 0.75)
        : scheme.onSurfaceVariant;

    Widget tile = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
      child: Material(
        // The same color as the sheet, so the channel and its conversation
        // read as one thing.
        color: selected ? context.surfaces.chat : Colors.transparent,
        borderRadius: BorderRadius.circular(Corner.control),
        child: InkWell(
          borderRadius: BorderRadius.circular(Corner.control),
          onTap: widget.onTap,
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              8,
              showMoreButton ? 2 : 8,
              8,
              showMoreButton ? 2 : 8,
            ),
            child: Row(
              children: [
                Icon(
                  channelIcon(channel),
                  size: 18,
                  color: selected
                      ? scheme.primary
                      : muted
                      ? scheme.onSurfaceVariant.withValues(alpha: 0.75)
                      : scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    channelTitle(ref, widget.serverId, channel),
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontWeight: selected || unread
                          ? FontWeight.w700
                          : FontWeight.w500,
                      color: nameColor,
                    ),
                  ),
                ),
                // The bell or the lamp, and over them the menu's button while
                // the pointer is here. It keeps its room while hidden, so the
                // row does not change height, or reflow its name, when the
                // pointer arrives.
                Stack(
                  alignment: Alignment.center,
                  children: [
                    if (!showMoreButton || !_hovered)
                      if (muted)
                        Icon(
                          Icons.notifications_off_outlined,
                          size: 14,
                          color: scheme.onSurfaceVariant.withValues(
                            alpha: 0.75,
                          ),
                        )
                      else if (unread)
                        const UnreadDot(),
                    if (showMoreButton)
                      Visibility(
                        visible: _hovered,
                        maintainSize: true,
                        maintainAnimation: true,
                        maintainState: true,
                        child: Builder(
                          builder: (buttonContext) => IconButton(
                            icon: const Icon(Icons.more_horiz, size: 18),
                            tooltip: 'Channel options',
                            visualDensity: VisualDensity.compact,
                            onPressed: () {
                              final box =
                                  buttonContext.findRenderObject() as RenderBox;
                              _openMenu(
                                box.localToGlobal(
                                  box.size.bottomLeft(Offset.zero),
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );

    if (widget.onDropBefore case final drop?) {
      final inner = tile;
      tile = DragTarget<Channel>(
        onWillAcceptWithDetails: (d) => d.data.id != channel.id,
        onAcceptWithDetails: (d) => drop(d.data),
        builder: (context, candidates, _) =>
            _DropHighlight(active: candidates.isNotEmpty, child: inner),
      );
    }
    if (widget.draggable) {
      tile = Draggable<Channel>(
        data: channel,
        feedback: Material(
          elevation: 4,
          borderRadius: BorderRadius.circular(Corner.control),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Text(channel.name),
          ),
        ),
        childWhenDragging: Opacity(opacity: 0.4, child: tile),
        child: tile,
      );
    }

    if (!_hasMenu) return tile;

    tile = GestureDetector(
      onLongPressStart: (d) => _openMenu(d.globalPosition),
      onSecondaryTapDown: (d) => _openMenu(d.globalPosition),
      child: tile,
    );

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: tile,
    );
  }
}

class _UserPanel extends ConsumerWidget {
  const _UserPanel({required this.serverId, required this.currentUser});

  final String serverId;
  final UserProfile currentUser;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Not [currentUser]'s, which is the name the session opened with.
    final username =
        ref.watch(ownUsernameProvider(serverId)) ?? currentUser.username;
    return SafeArea(
      top: false,
      left: false,
      right: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Gap.l, Gap.s, Gap.s, Gap.s),
        // The name has a row of its own, so the buttons beside it never cut
        // it short: at the column's default width a username of 25
        // characters shows whole. Longer ones (the server allows 32) still
        // end in an ellipsis rather than pushing the buttons off.
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Stack(
                  children: [
                    Tooltip(
                      message: 'Your profile',
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: () => showProfileEditor(context, serverId),
                        child: MemberAvatar(
                          serverId: serverId,
                          userId: currentUser.userId,
                          name: username,
                        ),
                      ),
                    ),
                    Positioned(
                      right: 0,
                      bottom: 0,
                      child: Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(
                          color: context.surfaces.onlineIndicator,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: context.surfaces.sidebar,
                            width: 2,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    username,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
            // Under the name, lined up with it. Mute, deafen, camera and
            // User settings by default; the layout decides.
            const Padding(
              padding: EdgeInsets.only(left: 32, top: 2),
              child: LayoutSlot(MainSlots.userPanel),
            ),
          ],
        ),
      ),
    );
  }
}
