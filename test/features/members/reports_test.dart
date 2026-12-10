import 'package:fixnum/fixnum.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:protobuf/well_known_types/google/protobuf/timestamp.pb.dart';
import 'package:raindrop_client/core/network/grpc/protocol.dart' as pb;
import 'package:raindrop_client/core/network/roles_api.dart';
import 'package:raindrop_client/core/network/text_messages_api.dart';
import 'package:raindrop_client/core/network/users_api.dart';
import 'package:raindrop_client/features/channels/controllers/channels_controller.dart';
import 'package:raindrop_client/features/channels/models/channel.dart';
import 'package:raindrop_client/features/members/controllers/reports_controller.dart';
import 'package:raindrop_client/features/members/screens/reports_screen.dart';
import 'package:raindrop_client/features/servers/controllers/server_permissions.dart';
import 'package:raindrop_client/features/servers/controllers/session_controller.dart';
import 'package:raindrop_client/features/servers/controllers/user_lookup.dart';

const serverId = 'server-1';

MessageReport report(
  String id, {
  DateTime? reportedAt,
  ReportStatus status = ReportStatus.open,
  String channelId = 'c1',
  String authorId = 'author',
  bool direct = false,
}) => MessageReport(
  reportId: id,
  messageId: 'm-$id',
  channelId: channelId,
  authorId: authorId,
  senderDeviceId: 'd1',
  reporterId: 'reporter',
  body: 'said $id',
  reason: null,
  messageSentAtUtc: DateTime.utc(2026),
  reportedAtUtc: reportedAt ?? DateTime.utc(2026, 1, 2),
  status: status,
  direct: direct,
);

class FakeReports extends ReportsController {
  FakeReports(this.reports, this.resolved);

  final List<MessageReport> reports;

  /// Shared by every tab's controller: what was resolved, and how.
  final List<(String, ReportStatus)> resolved;

  @override
  Future<ReportsState> build(ReportsScope arg) async => ReportsState(
    reports: [
      for (final r in reports)
        if (arg.tab.holds(r)) r,
    ],
  );

  @override
  Future<MessageReport> resolve(
    MessageReport report,
    ReportStatus status, {
    String? note,
  }) async {
    resolved.add((report.reportId, status));
    return report;
  }
}

class FakePermissions extends ServerPermissionsController {
  FakePermissions(this.permissions);

  final List<String> permissions;

  @override
  Future<MyRoles?> build(String serverId) async =>
      MyRoles(userId: 'me', permissions: permissions);
}

class FakeChannels extends ChannelsController {
  @override
  Future<List<Channel>> build(String serverId) async => const [
    Channel(
      id: 'c1',
      name: 'general',
      type: ChannelType.text,
      canManageMessages: true,
    ),
  ];
}

class NoSession extends ServerSessionController {
  @override
  Future<ServerSession?> build(String serverId) async => null;
}

void main() {
  group('MessageReport.fromProto', () {
    test('reads the status and who closed it', () {
      final closed = MessageReport.fromProto(
        pb.MessageReport(
          reportId: 'r1',
          messageId: 'm1',
          channelId: 'c1',
          authorId: 'a',
          senderDeviceId: 'd',
          reporterId: 'b',
          body: 'hello',
          messageSentAt: Timestamp(seconds: Int64(1)),
          reportedAt: Timestamp(seconds: Int64(2)),
          status: pb.ReportStatus.REPORT_STATUS_DISMISSED,
          resolvedBy: 'mod',
          resolvedAt: Timestamp(seconds: Int64(3)),
          resolutionNote: 'fine',
          direct: true,
        ),
      );
      expect(closed.channelId, 'c1');
      expect(closed.senderDeviceId, 'd');
      expect(closed.status, ReportStatus.dismissed);
      expect(closed.resolvedBy, 'mod');
      expect(
        closed.resolvedAtUtc,
        DateTime.fromMillisecondsSinceEpoch(3000, isUtc: true),
      );
      expect(closed.resolutionNote, 'fine');
      expect(closed.direct, isTrue);
    });

    test('an older server sends no status, which reads as open', () {
      final old = MessageReport.fromProto(
        pb.MessageReport(reportId: 'r1', reportedAt: Timestamp()),
      );
      expect(old.status, ReportStatus.open);
      expect(old.resolvedBy, isNull);
      expect(old.resolvedAtUtc, isNull);
      expect(old.direct, isFalse);
    });

    test('a page carries its cursor only when there is more', () {
      expect(
        ReportsPage.fromProto(pb.ListReportsResponse(nextCursor: 'x'))
            .nextCursor,
        'x',
      );
      expect(
        ReportsPage.fromProto(pb.ListReportsResponse()).nextCursor,
        isNull,
      );
    });
  });

  group('applyReport', () {
    final older = report('old', reportedAt: DateTime.utc(2026, 1, 1));
    final newer = report('new', reportedAt: DateTime.utc(2026, 1, 3));

    test('adds a new report in its place, newest first', () {
      final middle = report('mid', reportedAt: DateTime.utc(2026, 1, 2));
      expect(
        applyReport(
          [newer, older],
          middle,
          ReportsTab.open,
        ).map((r) => r.reportId),
        ['new', 'mid', 'old'],
      );
    });

    test('a report closed leaves the open tab and joins the closed one', () {
      final resolved = report(
        'old',
        reportedAt: older.reportedAtUtc,
        status: ReportStatus.resolved,
      );
      expect(
        applyReport(
          [newer, older],
          resolved,
          ReportsTab.open,
        ).map((r) => r.reportId),
        ['new'],
      );
      expect(
        applyReport(const [], resolved, ReportsTab.closed).single.status,
        ReportStatus.resolved,
      );
    });

    test('a reopened report leaves the closed tab', () {
      expect(applyReport([older], older, ReportsTab.closed), isEmpty);
    });
  });

  group('reportActionsFor', () {
    const general = Channel(
      id: 'c1',
      name: 'general',
      type: ChannelType.text,
      canManageMessages: true,
    );

    test('an open channel report offers everything the moderator may do', () {
      expect(
        reportActionsFor(
          report('r'),
          channel: general,
          me: 'me',
          mayKick: true,
          mayBan: true,
        ),
        [
          ReportAction.resolve,
          ReportAction.dismiss,
          ReportAction.jump,
          ReportAction.delete,
          ReportAction.kick,
          ReportAction.ban,
        ],
      );
    });

    test('a direct message the moderator is not in: no jump, no delete', () {
      expect(
        reportActionsFor(
          report('r', direct: true, channelId: 'dm'),
          channel: null,
          me: 'me',
          mayKick: false,
          mayBan: true,
        ),
        [ReportAction.resolve, ReportAction.dismiss, ReportAction.ban],
      );
    });

    test('closed reports reopen, and nobody removes themselves', () {
      expect(
        reportActionsFor(
          report('r', status: ReportStatus.dismissed, authorId: 'me'),
          channel: general,
          me: 'me',
          mayKick: true,
          mayBan: true,
        ),
        [ReportAction.reopen, ReportAction.jump, ReportAction.delete],
      );
    });
  });

  group('ReportsScreen', () {
    late List<(String, ReportStatus)> resolved;

    Future<void> pump(WidgetTester tester, List<MessageReport> reports) async {
      tester.view.physicalSize = const Size(1000, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      resolved = [];

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            reportsProvider.overrideWith(() => FakeReports(reports, resolved)),
            serverPermissionsProvider.overrideWith(
              () => FakePermissions(const ['manage_messages', 'ban_members']),
            ),
            channelsProvider.overrideWith(FakeChannels.new),
            serverSessionProvider.overrideWith(NoSession.new),
            userLookupProvider.overrideWith(
              (ref, who) async => PublicUserProfile(
                userId: who.userId,
                username: who.userId,
                state: 'active',
              ),
            ),
          ],
          child: MaterialApp.router(
            routerConfig: GoRouter(
              routes: [
                GoRoute(
                  path: '/',
                  builder: (context, state) =>
                      const ReportsScreen(serverId: serverId),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('lists open reports, says where each was, and switches tabs', (
      tester,
    ) async {
      await pump(tester, [
        report('r1'),
        report('r2', direct: true, channelId: 'dm'),
        report('r3', status: ReportStatus.resolved),
      ]);

      expect(find.text('said r1'), findsOneWidget);
      expect(find.text('author in #general'), findsOneWidget);
      expect(find.text('author in a direct message'), findsOneWidget);
      expect(find.text('said r3'), findsNothing);

      await tester.tap(find.text('Closed'));
      await tester.pumpAndSettle();
      expect(find.text('said r3'), findsOneWidget);
      expect(find.text('said r1'), findsNothing);
    });

    testWidgets('resolving asks for a note and calls the controller', (
      tester,
    ) async {
      await pump(tester, [report('r1')]);

      await tester.tap(find.byTooltip('Report actions'));
      await tester.pumpAndSettle();
      expect(find.text('Delete message…'), findsOneWidget);
      expect(find.text('Ban author…'), findsOneWidget);
      expect(find.text('Kick author…'), findsNothing);

      await tester.tap(find.text('Resolve…'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Resolve'));
      await tester.pumpAndSettle();
      expect(resolved, [('r1', ReportStatus.resolved)]);
    });

    testWidgets('a direct message report offers no delete or jump', (
      tester,
    ) async {
      await pump(tester, [report('r2', direct: true, channelId: 'dm')]);

      await tester.tap(find.byTooltip('Report actions'));
      await tester.pumpAndSettle();
      expect(find.text('Delete message…'), findsNothing);
      expect(find.text('Jump to message'), findsNothing);
      expect(find.text('Dismiss…'), findsOneWidget);
    });
  });
}
