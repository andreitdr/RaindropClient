import 'dart:async';

import 'package:fixnum/fixnum.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:protobuf/well_known_types/google/protobuf/timestamp.pb.dart';
import 'package:raindrop_client/core/layout/layout_scope.dart';
import 'package:raindrop_client/core/models/server_profile.dart';
import 'package:raindrop_client/core/network/event_stream.dart';
import 'package:raindrop_client/core/network/grpc/protocol.dart' as pb;
import 'package:raindrop_client/core/network/raindrop_channel.dart';
import 'package:raindrop_client/core/network/roles_api.dart';
import 'package:raindrop_client/core/network/text_messages_api.dart';
import 'package:raindrop_client/core/network/users_api.dart';
import 'package:raindrop_client/core/theme/app_colors.dart';
import 'package:raindrop_client/features/channels/controllers/channels_controller.dart';
import 'package:raindrop_client/features/channels/models/channel.dart';
import 'package:raindrop_client/features/channels/widgets/channel_sidebar.dart';
import 'package:raindrop_client/features/home/layout/main_layout.dart';
import 'package:raindrop_client/features/members/controllers/profiles.dart';
import 'package:raindrop_client/features/members/controllers/reports_controller.dart';
import 'package:raindrop_client/features/members/screens/reports_screen.dart';
import 'package:raindrop_client/features/roles/controllers/roles_controller.dart';
import 'package:raindrop_client/features/security/controllers/device_setup_controller.dart';
import 'package:raindrop_client/features/servers/controllers/server_events.dart';
import 'package:raindrop_client/features/servers/controllers/server_permissions.dart';
import 'package:raindrop_client/features/servers/controllers/session_controller.dart';
import 'package:raindrop_client/features/servers/controllers/user_lookup.dart';
import 'package:raindrop_client/features/settings/screens/server_settings_screen.dart';
import 'package:raindrop_client/features/voice/controllers/voice_call_controller.dart';

const serverId = 'server-1';

const _server = ServerProfile(
  id: serverId,
  host: 'home.example',
  port: 5001,
  displayName: 'A server with a name far too long for its sidebar',
);

final _me = UserProfile(
  userId: 'me',
  username: 'alice',
  state: 'active',
  createdAtUtc: DateTime.utc(2026),
);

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
  FakeReports(this.reports, this.resolved, {this.nextCursor});

  final List<MessageReport> reports;
  final String? nextCursor;

  /// Shared by every tab's controller: what was resolved, and how.
  final List<(String, ReportStatus)> resolved;

  @override
  Future<ReportsState> build(ReportsScope arg) async => ReportsState(
    reports: [
      for (final r in reports)
        if (arg.tab.holds(r)) r,
    ],
    nextCursor: nextCursor,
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

class FakeChannel extends Fake implements RaindropChannel {}

/// Answers with [page], and counts how often it was asked.
class FakeMessages extends Fake implements TextMessagesApi {
  ReportsPage page = const ReportsPage(reports: []);
  int reads = 0;

  @override
  Future<ReportsPage> reports(
    String token, {
    String? channelId,
    Set<ReportStatus> statuses = const {},
    String? before,
    int? limit,
  }) async {
    reads++;
    return page;
  }
}

class FakeSession extends ServerSession {
  FakeSession(this.messages)
    : super(
        profile: _server,
        client: FakeChannel(),
        token: 't',
        currentUser: _me,
      );

  final FakeMessages messages;

  @override
  TextMessagesApi get textMessagesApi => messages;
}

class FakeSessions extends ServerSessionController {
  FakeSessions(this.session);

  final ServerSession session;

  @override
  Future<ServerSession?> build(String serverId) async => session;
}

/// A live stream the test pushes events into.
class FakeStream extends Fake implements EventStream {
  final _events = StreamController<ServerEvent>.broadcast(sync: true);

  void push(pb.ServerEvent event) => _events.add(ServerEvent(event));

  @override
  Stream<ServerEvent> get events => _events.stream;

  @override
  Stream<EventStreamStatus> get statusChanges => const Stream.empty();

  @override
  bool get isLive => true;
}

class FakeSetup extends DeviceSetupController {
  @override
  Future<DeviceSetupState> build(String arg) async =>
      const DeviceSetupUnsupported();
}

/// Never in a call, and without the real one's engine to take down.
class FakeCall extends VoiceCallController {
  @override
  VoiceCallState build() => const VoiceCallState();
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

  test('only administrators may review reports', () {
    MyRoles holding(List<String> permissions) =>
        MyRoles(userId: 'me', permissions: permissions);
    expect(mayReviewReports(holding(['administrator'])), isTrue);
    expect(
      mayReviewReports(
        holding(['manage_messages', 'kick_members', 'ban_members']),
      ),
      isFalse,
    );
    expect(mayReviewReports(null), isFalse);
  });

  group('openReportCountProvider', () {
    late FakeMessages messages;
    late FakeStream stream;

    setUp(() {
      messages = FakeMessages();
      stream = FakeStream();
    });

    /// The count once everything it is built from has been read.
    Future<OpenReportCount? Function()> watch({
      List<String> permissions = const ['administrator', 'manage_messages'],
      bool supported = true,
    }) async {
      final container = ProviderContainer(
        overrides: [
          reportsSupportedProvider.overrideWith((ref, _) => supported),
          serverPermissionsProvider.overrideWith(
            () => FakePermissions(permissions),
          ),
          serverSessionProvider.overrideWith(
            () => FakeSessions(FakeSession(messages)),
          ),
          serverEventsProvider.overrideWith((ref, _) => stream),
        ],
      );
      addTearDown(container.dispose);
      final count = container.listen(
        openReportCountProvider(serverId),
        (_, _) {},
      );
      await pumpEventQueue();
      return count.read;
    }

    pb.MessageReport wire(String id, {pb.ReportStatus? status}) =>
        pb.MessageReport(
          reportId: id,
          reportedAt: Timestamp(seconds: Int64(1)),
          status: status ?? pb.ReportStatus.REPORT_STATUS_OPEN,
        );

    test('follows new and closed reports', () async {
      messages.page = ReportsPage(reports: [report('r1')]);
      final count = await watch();
      expect(count()?.label, '1');
      expect(count()?.description, '1 open report');

      stream.push(pb.ServerEvent(messageReported: wire('r2')));
      await pumpEventQueue();
      expect(count()?.label, '2');
      expect(count()?.description, '2 open reports');

      for (final id in ['r1', 'r2']) {
        stream.push(
          pb.ServerEvent(
            messageReportUpdated: wire(
              id,
              status: pb.ReportStatus.REPORT_STATUS_RESOLVED,
            ),
          ),
        );
      }
      await pumpEventQueue();
      expect(count()?.isZero, isTrue);
      expect(messages.reads, 1);
    });

    test('says there are more than were read', () async {
      messages.page = ReportsPage(
        reports: [for (var i = 0; i < 50; i++) report('r$i')],
        nextCursor: 'next',
      );
      final count = await watch();
      expect(count()?.label, '50+');
      expect(count()?.description, '50+ open reports');
    });

    test('is not zero while pages are left', () {
      const OpenReportCount left = (count: 0, hasMore: true);
      expect(left.isZero, isFalse);
      expect(left.label, '1+');
    });

    test('is null, and nothing is read, for anybody else', () async {
      messages.page = ReportsPage(reports: [report('r1')]);
      final moderator = await watch(
        permissions: ['manage_messages', 'ban_members'],
      );
      expect(moderator(), isNull);

      final unsupported = await watch(supported: false);
      expect(unsupported(), isNull);
      expect(messages.reads, 0);
    });
  });

  group('the open report count', () {
    Future<void> pump(
      WidgetTester tester,
      Widget child,
      OpenReportCount? count,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            openReportCountProvider.overrideWith((ref, _) => count),
            reportsSupportedProvider.overrideWith((ref, _) => true),
            serverPermissionsProvider.overrideWith(
              () => FakePermissions(const ['administrator']),
            ),
            permissionCatalogueProvider.overrideWith((ref, _) async => []),
            deviceSetupProvider.overrideWith(FakeSetup.new),
            serverSessionProvider.overrideWith(NoSession.new),
            serverInfoProvider.overrideWith((ref, _) async => null),
            serverEventsProvider.overrideWith((ref, _) => null),
            profilesSupportedProvider.overrideWith((ref, _) => false),
            memberProfileProvider.overrideWith((ref, _) => null),
            channelsProvider.overrideWith(FakeChannels.new),
            voiceCallProvider.overrideWith(FakeCall.new),
          ],
          child: MaterialApp(
            theme: ThemeData(extensions: const [AppSurfaces.dark]),
            home: Scaffold(body: child),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    final sidebar = LayoutScope(
      config: mainDefaultLayout,
      buttons: const {},
      child: ChannelSidebar(server: _server, currentUser: _me),
    );
    const settings = SingleChildScrollView(
      child: ServerSettingsBody(server: _server),
    );

    testWidgets('is beside the server name, which still ellipsizes', (
      tester,
    ) async {
      await pump(tester, sidebar, (count: 50, hasMore: true));

      expect(tester.takeException(), isNull);
      expect(find.text('50+'), findsOneWidget);
      expect(find.byIcon(Icons.flag_outlined), findsOneWidget);
      expect(find.byTooltip('50+ open reports'), findsOneWidget);
      expect(
        find.bySemanticsLabel(RegExp(r'50\+ open reports')),
        findsOneWidget,
      );
      final name = tester.renderObject<RenderParagraph>(
        find.text(_server.displayName),
      );
      expect(name.didExceedMaxLines, isTrue);
    });

    testWidgets('is hidden in the sidebar at zero and when null', (
      tester,
    ) async {
      await pump(tester, sidebar, (count: 0, hasMore: false));
      expect(find.byIcon(Icons.flag_outlined), findsNothing);

      await tester.pumpWidget(const SizedBox());
      await pump(tester, sidebar, null);
      expect(find.byIcon(Icons.flag_outlined), findsNothing);
    });

    testWidgets('is on the settings tile, hidden at zero', (tester) async {
      await pump(tester, settings, (count: 3, hasMore: false));
      expect(
        find.descendant(
          of: find.widgetWithText(ListTile, 'Reported messages'),
          matching: find.text('3'),
        ),
        findsOneWidget,
      );
      expect(find.byTooltip('3 open reports'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await pump(tester, settings, (count: 0, hasMore: false));
      expect(find.text('Reported messages'), findsOneWidget);
      expect(find.text('0'), findsNothing);
    });
  });

  group('reportActionsFor', () {
    const general = Channel(
      id: 'c1',
      name: 'general',
      type: ChannelType.text,
      canManageMessages: true,
    );

    test(
      'an open channel report offers everything the administrator may do',
      () {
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
      },
    );

    test(
      'a direct message the administrator is not in: no jump, no delete',
      () {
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
      },
    );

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

    Future<void> pump(
      WidgetTester tester,
      List<MessageReport> reports, {
      String? nextCursor,
    }) async {
      tester.view.physicalSize = const Size(1000, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      resolved = [];

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            reportsProvider.overrideWith(
              () => FakeReports(reports, resolved, nextCursor: nextCursor),
            ),
            serverPermissionsProvider.overrideWith(
              () => FakePermissions(const ['administrator', 'ban_members']),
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

    testWidgets('says nothing is waiting only once every page is read', (
      tester,
    ) async {
      const nothing = 'Nothing is waiting for an administrator.';
      await pump(tester, const [], nextCursor: 'next');
      expect(find.text(nothing), findsNothing);
      expect(find.text('Load more'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await pump(tester, const []);
      expect(find.text(nothing), findsOneWidget);
      expect(find.text('Load more'), findsNothing);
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
