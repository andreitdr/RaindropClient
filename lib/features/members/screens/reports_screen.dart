import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/network/channels_api.dart';
import '../../../core/network/members_api.dart';
import '../../../core/network/text_messages_api.dart';
import '../../../core/widgets/adaptive.dart';
import '../../../core/widgets/readable_width.dart';
import '../../channels/controllers/channels_controller.dart';
import '../../channels/controllers/selected_channel_controller.dart';
import '../../channels/models/channel.dart';
import '../../notifications/controllers/message_notifier.dart';
import '../../servers/controllers/server_permissions.dart';
import '../../servers/controllers/servers_controller.dart';
import '../../servers/controllers/session_controller.dart';
import '../../servers/controllers/user_lookup.dart';
import '../../settings/widgets/settings_app_bar.dart';
import '../../settings/widgets/settings_section_label.dart';
import '../controllers/reports_controller.dart';
import '../widgets/member_removal.dart';
import '../widgets/report_files.dart';

/// The route of one server's reported messages.
String reportsRoute(String serverId) => '/servers/$serverId/reports';

/// What an administrator can do with one report.
enum ReportAction { resolve, dismiss, reopen, jump, delete, kick, ban }

/// One server's reported messages (`/servers/:serverId/reports`), for its
/// administrators ([mayReviewReports]): every channel's, direct messages'
/// included, open or closed. An administrator resolves or dismisses
/// each, and from here can delete the message, open it in its channel, or
/// kick or ban its author. Those actions never close a report by themselves.
class ReportsScreen extends ConsumerStatefulWidget {
  const ReportsScreen({super.key, required this.serverId});

  final String serverId;

  @override
  ConsumerState<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends ConsumerState<ReportsScreen> {
  ReportsTab _tab = ReportsTab.open;
  String? _error;
  bool _busy = false;

  String get _serverId => widget.serverId;
  ReportsScope get _scope => (serverId: _serverId, tab: _tab);

  @override
  Widget build(BuildContext context) {
    final reports = ref.watch(reportsProvider(_scope));

    return Scaffold(
      appBar: settingsAppBar(context, title: const Text('Reported messages')),
      body: ListView(
        padding: readablePadding(context),
        children: [
          SegmentedButton<ReportsTab>(
            segments: const [
              ButtonSegment(value: ReportsTab.open, label: Text('Open')),
              ButtonSegment(value: ReportsTab.closed, label: Text('Closed')),
            ],
            selected: {_tab},
            onSelectionChanged: (selected) => setState(() {
              _tab = selected.single;
              _error = null;
            }),
          ),
          const SizedBox(height: 12),
          Text(
            'Members report messages they think break this server\'s rules. '
            'The text was end-to-end encrypted; the reporter revealed it, and '
            'the server checked that its author\'s device sent it.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          const SizedBox(height: 16),
          SettingsSectionLabel(
            _tab == ReportsTab.open
                ? 'Waiting for an administrator'
                : 'Dealt with',
          ),
          ...switch (reports) {
            // Everything read may have been dealt with while pages are left:
            // then there is only "Load more".
            AsyncData(value: final state)
                when state.reports.isEmpty && !state.hasMore =>
              [
                Card(
                  margin: EdgeInsets.zero,
                  child: ListTile(
                    title: Text(
                      _tab == ReportsTab.open
                          ? 'Nothing is waiting for an administrator.'
                          : 'No report has been resolved or dismissed yet.',
                    ),
                  ),
                ),
              ],
            AsyncData(value: final state) => [
              for (final report in state.reports)
                _ReportCard(
                  serverId: _serverId,
                  report: report,
                  busy: _busy,
                  onAction: (action) => _act(action, report),
                ),
              if (state.hasMore)
                Center(
                  child: state.loadingMore
                      ? const Padding(
                          padding: EdgeInsets.all(16),
                          child: AdaptiveActivityIndicator(),
                        )
                      : TextButton(
                          onPressed: _loadMore,
                          child: const Text('Load more'),
                        ),
                ),
            ],
            AsyncError(:final error) => [
              Card(
                margin: EdgeInsets.zero,
                child: ListTile(
                  title: Text('The reports could not be read: $error'),
                ),
              ),
            ],
            _ => const [
              Padding(
                padding: EdgeInsets.all(16),
                child: Center(child: AdaptiveActivityIndicator()),
              ),
            ],
          },
        ],
      ),
    );
  }

  Future<void> _loadMore() async {
    try {
      await ref.read(reportsProvider(_scope).notifier).loadMore();
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _act(ReportAction action, MessageReport report) async {
    switch (action) {
      case ReportAction.resolve:
        await _close(report, ReportStatus.resolved);
      case ReportAction.dismiss:
        await _close(report, ReportStatus.dismissed);
      case ReportAction.reopen:
        await _run(
          () => ref
              .read(reportsProvider(_scope).notifier)
              .resolve(report, ReportStatus.open),
        );
      case ReportAction.jump:
        _jump(report);
      case ReportAction.delete:
        await _delete(report);
      case ReportAction.kick:
        await _remove(report, RemovalKind.kick);
      case ReportAction.ban:
        await _remove(report, RemovalKind.ban);
    }
  }

  /// Runs [action], showing a refusal above the list.
  Future<bool> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      return true;
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _close(MessageReport report, ReportStatus status) async {
    final note = await _askNote(status);
    if (note == null || !mounted) return;
    await _run(
      () => ref
          .read(reportsProvider(_scope).notifier)
          .resolve(report, status, note: note.isEmpty ? null : note),
    );
  }

  /// Asks for an optional note; null when the administrator cancels, empty
  /// when they wrote none.
  Future<String?> _askNote(ReportStatus status) async {
    final controller = TextEditingController();
    final resolving = status == ReportStatus.resolved;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(resolving ? 'Mark resolved?' : 'Dismiss report?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              resolving
                  ? 'Say what was done about it, for the other administrators.'
                  : 'Dismiss it when it needed nothing. The other '
                        'administrators see who dismissed it and why.',
            ),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              maxLength: 500,
              decoration: const InputDecoration(labelText: 'Note (optional)'),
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
            child: Text(resolving ? 'Resolve' : 'Dismiss'),
          ),
        ],
      ),
    );
    final note = controller.text.trim();
    controller.dispose();
    return confirmed == true ? note : null;
  }

  void _jump(MessageReport report) {
    ref.read(activeServerIdProvider.notifier).select(_serverId);
    ref.read(selectedChannelIdProvider.notifier).select(report.channelId);
    ref.read(pendingJumpProvider.notifier).state = PendingJump(
      serverId: _serverId,
      channelId: report.channelId,
      messageId: report.messageId,
    );
    context.go('/');
  }

  Future<void> _delete(MessageReport report) async {
    final confirmed = await showAdaptiveConfirm(
      context,
      title: 'Delete message?',
      message:
          'This deletes the message for everyone. It was end-to-end '
          'encrypted, so the server keeps no copy, apart from this report.',
      confirmLabel: 'Delete',
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    final done = await _run(
      () => ref.read(reportsProvider(_scope).notifier).deleteMessage(report),
    );
    if (done) _offerResolve(report, 'The message is deleted.');
  }

  Future<void> _remove(MessageReport report, RemovalKind kind) async {
    final name = await _nameOf(report.authorId);
    if (!mounted) return;

    DateTime? until;
    if (kind == RemovalKind.kick) {
      final length = await askKickLength(context, name);
      if (length == null) return;
      until = DateTime.now().add(length);
    } else if (!await confirmBan(context, name)) {
      return;
    }
    if (!mounted) return;

    final done = await _run(() async {
      final session = await ref.read(serverSessionProvider(_serverId).future);
      if (session == null) return;
      await session.membersApi.remove(
        session.token,
        userId: report.authorId,
        kind: kind,
        until: until,
      );
    });
    if (done) {
      _offerResolve(
        report,
        kind == RemovalKind.kick ? '$name is kicked.' : '$name is banned.',
      );
    }
  }

  /// After acting on a report, offers to close it: acting never does.
  void _offerResolve(MessageReport report, String done) {
    if (!mounted || report.status.isClosed) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(done),
        action: SnackBarAction(
          label: 'Mark resolved',
          onPressed: () => _run(
            () => ref
                .read(reportsProvider(_scope).notifier)
                .resolve(report, ReportStatus.resolved),
          ),
        ),
      ),
    );
  }

  Future<String> _nameOf(String userId) async {
    try {
      return (await ref.read(
            userLookupProvider((serverId: _serverId, userId: userId)).future,
          ))?.username ??
          'this member';
    } on ApiException {
      return 'this member';
    }
  }
}

/// One report: who wrote what where, who reported it and why, and, once
/// closed, who closed it.
class _ReportCard extends ConsumerWidget {
  const _ReportCard({
    required this.serverId,
    required this.report,
    required this.busy,
    required this.onAction,
  });

  final String serverId;
  final MessageReport report;
  final bool busy;
  final void Function(ReportAction action) onAction;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final channels = ref.watch(channelsProvider(serverId)).valueOrNull;
    final channel = channels
        ?.where((c) => c.id == report.channelId)
        .firstOrNull;
    final mine = ref.watch(serverPermissionsProvider(serverId)).valueOrNull;
    final me = ref
        .watch(serverSessionProvider(serverId))
        .valueOrNull
        ?.currentUser
        .userId;

    final actions = reportActionsFor(
      report,
      channel: channel,
      me: me,
      mayKick: mine?.can(ChannelPermissionNames.kickMembers) ?? false,
      mayBan: mine?.can(ChannelPermissionNames.banMembers) ?? false,
    );

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 4, 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${_name(ref, report.authorId)} in ${_place(channel)}',
                    style: theme.textTheme.titleSmall,
                  ),
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.only(left: 10),
                    decoration: BoxDecoration(
                      border: Border(
                        left: BorderSide(
                          color: theme.colorScheme.outlineVariant,
                          width: 3,
                        ),
                      ),
                    ),
                    child: report.body.isEmpty
                        ? Text(
                            'The message had no text.',
                            style: theme.textTheme.bodySmall,
                          )
                        : SelectableText(report.body),
                  ),
                  ReportFiles(
                    key: ValueKey(report.reportId),
                    serverId: serverId,
                    report: report,
                  ),
                  if (report.reason case final reason?) ...[
                    const SizedBox(height: 8),
                    Text('Reason: $reason'),
                  ],
                  const SizedBox(height: 8),
                  Text(
                    'Reported by ${_name(ref, report.reporterId)} · '
                    '${_when(report.reportedAtUtc)} · sent '
                    '${_when(report.messageSentAtUtc)}',
                    style: theme.textTheme.bodySmall,
                  ),
                  if (report.status.isClosed)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        _closedLine(ref),
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                ],
              ),
            ),
            PopupMenuButton<ReportAction>(
              tooltip: 'Report actions',
              enabled: !busy,
              onSelected: onAction,
              itemBuilder: (context) => [
                for (final action in actions)
                  PopupMenuItem(value: action, child: Text(_label(action))),
              ],
            ),
          ],
        ),
      ),
    );
  }

  String _place(Channel? channel) {
    if (report.direct) return 'a direct message';
    if (channel != null) return '#${channel.name}';
    return 'a channel you cannot see, or one deleted since';
  }

  String _closedLine(WidgetRef ref) {
    final how = report.status == ReportStatus.resolved
        ? 'Resolved'
        : 'Dismissed';
    final who = report.resolvedBy == null
        ? 'the server owner'
        : _name(ref, report.resolvedBy!);
    final when = report.resolvedAtUtc == null
        ? ''
        : ' · ${_when(report.resolvedAtUtc!)}';
    final note = report.resolutionNote == null
        ? ''
        : ' · ${report.resolutionNote}';
    return '$how by $who$when$note';
  }

  String _name(WidgetRef ref, String userId) =>
      ref
          .watch(userLookupProvider((serverId: serverId, userId: userId)))
          .valueOrNull
          ?.username ??
      'Somebody who left';

  static String _when(DateTime utc) =>
      DateFormat.yMMMd().add_jm().format(utc.toLocal());

  static String _label(ReportAction action) => switch (action) {
    ReportAction.resolve => 'Resolve…',
    ReportAction.dismiss => 'Dismiss…',
    ReportAction.reopen => 'Reopen',
    ReportAction.jump => 'Jump to message',
    ReportAction.delete => 'Delete message…',
    ReportAction.kick => 'Kick author…',
    ReportAction.ban => 'Ban author…',
  };
}

/// Which actions a report offers. [channel] is the reported message's channel
/// as this member sees it, null when they cannot (a direct message they are
/// not in, or a deleted channel).
///
/// - Resolve and dismiss while open, reopen once closed.
/// - Jump only to a channel this member can open.
/// - Delete only outside direct messages, where `manage_messages` lets them:
///   nobody but its author can delete a direct message.
/// - Kick and ban with `kick_members` / `ban_members`, never on themselves.
List<ReportAction> reportActionsFor(
  MessageReport report, {
  required Channel? channel,
  required String? me,
  required bool mayKick,
  required bool mayBan,
}) {
  final ownMessage = me != null && report.authorId == me;
  return [
    if (report.status.isClosed)
      ReportAction.reopen
    else ...[
      ReportAction.resolve,
      ReportAction.dismiss,
    ],
    if (channel != null) ReportAction.jump,
    if (channel != null &&
        !report.direct &&
        !channel.isDirect &&
        (channel.canManageMessages || ownMessage))
      ReportAction.delete,
    if (mayKick && !ownMessage) ReportAction.kick,
    if (mayBan && !ownMessage) ReportAction.ban,
  ];
}
