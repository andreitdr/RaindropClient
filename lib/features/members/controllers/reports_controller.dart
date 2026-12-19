import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/network/channels_api.dart';
import '../../../core/network/event_stream.dart';
import '../../../core/network/roles_api.dart';
import '../../../core/network/text_messages_api.dart';
import '../../servers/controllers/live_sync.dart';
import '../../servers/controllers/server_permissions.dart';
import '../../servers/controllers/session_controller.dart';

/// Whether administrators can review reports on this server
/// (`moderation.reports.v1`).
final reportsSupportedProvider = Provider.family<bool, String>(
  (ref, serverId) =>
      ref
          .watch(serverInfoProvider(serverId))
          .valueOrNull
          ?.capabilities
          .contains(reportsCapability) ??
      false,
);

/// Whether a member holding [mine] may review a server's reports: only its
/// administrators do, the owner included. The server lists `administrator`
/// among the permissions of each of them; `manage_messages` is not enough.
bool mayReviewReports(MyRoles? mine) =>
    mine != null && mine.can(ChannelPermissionNames.administrator);

/// The two lists the reports screen shows.
enum ReportsTab {
  /// Reports nobody has dealt with yet.
  open({ReportStatus.open}),

  /// Reports resolved or dismissed.
  closed({ReportStatus.resolved, ReportStatus.dismissed});

  const ReportsTab(this.statuses);

  final Set<ReportStatus> statuses;

  bool holds(MessageReport report) => statuses.contains(report.status);
}

typedef ReportsScope = ({String serverId, ReportsTab tab});

/// One page or more of a server's reports, newest reported first.
class ReportsState {
  const ReportsState({
    this.reports = const [],
    this.nextCursor,
    this.loadingMore = false,
  });

  final List<MessageReport> reports;

  /// Where the next page starts; null once everything is here.
  final String? nextCursor;
  final bool loadingMore;

  bool get hasMore => nextCursor != null;

  ReportsState copyWith({
    List<MessageReport>? reports,
    String? Function()? nextCursor,
    bool? loadingMore,
  }) => ReportsState(
    reports: reports ?? this.reports,
    nextCursor: nextCursor == null ? this.nextCursor : nextCursor(),
    loadingMore: loadingMore ?? this.loadingMore,
  );
}

/// [reports] with [report] merged in for [tab]: replaced where it was, added
/// in its place by when it was reported if the tab holds it now, and taken
/// out if it no longer does (resolved on the open tab, reopened on the closed
/// one). Newest reported first throughout.
List<MessageReport> applyReport(
  List<MessageReport> reports,
  MessageReport report,
  ReportsTab tab,
) {
  final others = [
    for (final r in reports)
      if (r.reportId != report.reportId) r,
  ];
  if (!tab.holds(report)) return others;

  final index = others.indexWhere(
    (r) => r.reportedAtUtc.isBefore(report.reportedAtUtc),
  );
  return [...others]..insert(index < 0 ? others.length : index, report);
}

/// A server's reports for one tab, kept current by `message.reported` and
/// `message.report_updated`. Empty on a server without the capability, or for
/// a member who may not review them (the screen is not offered then).
final reportsProvider = AsyncNotifierProvider.autoDispose
    .family<ReportsController, ReportsState, ReportsScope>(
      ReportsController.new,
    );

/// How many reports are open on a server, as far as they have been read.
typedef OpenReportCount = ({int count, bool hasMore});

extension OpenReportCountLabel on OpenReportCount {
  /// Whether there is nothing to show. Not so when everything read has been
  /// dealt with but there are pages left.
  bool get isZero => count == 0 && !hasMore;

  /// The number to show: "3", or "50+" when there are more than were read.
  String get label => hasMore ? '${count == 0 ? 1 : count}+' : '$count';

  /// The same in words, for tooltips and screen readers.
  String get description =>
      label == '1' ? '1 open report' : '$label open reports';
}

/// How many reports wait on a server, derived from [reportsProvider]'s open
/// tab and so just as live. Null for a member who may not review them, on a
/// server without the capability, and until they are read; nothing is asked
/// of the server in the first two cases.
final openReportCountProvider = Provider.autoDispose
    .family<OpenReportCount?, String>((ref, serverId) {
      if (!ref.watch(reportsSupportedProvider(serverId)) ||
          !mayReviewReports(
            ref.watch(serverPermissionsProvider(serverId)).valueOrNull,
          )) {
        return null;
      }
      final open = ref
          .watch(reportsProvider((serverId: serverId, tab: ReportsTab.open)))
          .valueOrNull;
      return open == null
          ? null
          : (count: open.reports.length, hasMore: open.hasMore);
    });

class ReportsController
    extends AutoDisposeFamilyAsyncNotifier<ReportsState, ReportsScope> {
  ServerSession? _session;

  @override
  Future<ReportsState> build(ReportsScope arg) async {
    _session = null;
    final session = await ref.watch(serverSessionProvider(arg.serverId).future);
    final mine = await ref.watch(
      serverPermissionsProvider(arg.serverId).future,
    );
    if (session == null ||
        !ref.watch(reportsSupportedProvider(arg.serverId)) ||
        !mayReviewReports(mine)) {
      return const ReportsState();
    }
    _session = session;

    // Before the first read, so nothing that happens during it is missed;
    // whatever arrives early is merged on id, which a re-read cannot undo.
    final early = <MessageReport>[];
    var loaded = false;
    LiveSync(
      ref,
      serverId: arg.serverId,
      onEvent: (event) {
        final report = switch (event.type) {
          ServerEventTypes.messageReported => MessageReport.fromProto(
            event.proto.messageReported,
          ),
          ServerEventTypes.messageReportUpdated => MessageReport.fromProto(
            event.proto.messageReportUpdated,
          ),
          _ => null,
        };
        if (report == null) return;
        if (!loaded) {
          early.add(report);
        } else {
          _apply(report);
        }
      },
      resync: _reread,
    );

    final first = await _read(session);
    loaded = true;
    var reports = first.reports;
    for (final report in early) {
      reports = applyReport(reports, report, arg.tab);
    }
    return ReportsState(reports: reports, nextCursor: first.nextCursor);
  }

  /// Reads the next page, older than everything showing.
  Future<void> loadMore() async {
    final session = _session;
    final current = state.valueOrNull;
    if (session == null ||
        current == null ||
        !current.hasMore ||
        current.loadingMore) {
      return;
    }
    state = AsyncData(current.copyWith(loadingMore: true));
    try {
      final page = await _read(session, before: current.nextCursor);
      final latest = state.valueOrNull ?? current;
      var reports = latest.reports;
      for (final report in page.reports) {
        reports = applyReport(reports, report, arg.tab);
      }
      state = AsyncData(
        ReportsState(reports: reports, nextCursor: page.nextCursor),
      );
    } on ApiException {
      state = AsyncData(
        (state.valueOrNull ?? current).copyWith(loadingMore: false),
      );
      rethrow;
    }
  }

  /// Resolves or dismisses [report] with an optional [note], or reopens it.
  Future<MessageReport> resolve(
    MessageReport report,
    ReportStatus status, {
    String? note,
  }) async {
    final session = _requireSession();
    final updated = await session.textMessagesApi.resolveReport(
      session.token,
      reportId: report.reportId,
      status: status,
      note: note,
    );
    _apply(updated);
    return updated;
  }

  /// Deletes the reported message for everyone. Needs `manage_messages` where
  /// it was; a direct message can only be deleted by its author.
  Future<void> deleteMessage(MessageReport report) async {
    final session = _requireSession();
    await session.textMessagesApi.delete(
      session.token,
      messageId: report.messageId,
    );
  }

  void _apply(MessageReport report) {
    final current = state.valueOrNull;
    if (current == null) return;
    state = AsyncData(
      current.copyWith(reports: applyReport(current.reports, report, arg.tab)),
    );
  }

  ServerSession _requireSession() =>
      _session ?? (throw StateError('Not signed in to this server.'));

  Future<ReportsPage> _read(ServerSession session, {String? before}) => session
      .textMessagesApi
      .reports(session.token, statuses: arg.tab.statuses, before: before);

  /// After a reconnect: the newest page again, since anything may have
  /// changed while the stream was down.
  Future<void> _reread() async {
    final session = _session;
    if (session == null) return;
    try {
      final page = await _read(session);
      state = AsyncData(
        ReportsState(reports: page.reports, nextCursor: page.nextCursor),
      );
    } on ApiException {
      // Keep what is showing; the next event or reconnect tries again.
    }
  }
}
