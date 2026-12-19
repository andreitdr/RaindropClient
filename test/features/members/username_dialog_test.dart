// Changing your username: the dialog against a server that accepts or
// refuses, and the name following everywhere it is shown without the session
// being replaced.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/core/layout/layout_scope.dart';
import 'package:raindrop_client/core/models/server_profile.dart';
import 'package:raindrop_client/core/network/api_exception.dart';
import 'package:raindrop_client/core/network/raindrop_channel.dart';
import 'package:raindrop_client/core/network/roles_api.dart';
import 'package:raindrop_client/core/network/users_api.dart';
import 'package:raindrop_client/core/storage/app_prefs.dart';
import 'package:raindrop_client/core/theme/theme_controller.dart';
import 'package:raindrop_client/core/theme/app_colors.dart';
import 'package:raindrop_client/features/channels/controllers/channels_controller.dart';
import 'package:raindrop_client/features/channels/models/channel.dart';
import 'package:raindrop_client/features/channels/widgets/channel_sidebar.dart';
import 'package:raindrop_client/features/home/layout/main_layout.dart';
import 'package:raindrop_client/features/members/controllers/own_username.dart';
import 'package:raindrop_client/features/members/controllers/profiles.dart';
import 'package:raindrop_client/features/members/widgets/profile_editor.dart';
import 'package:raindrop_client/features/members/widgets/username_dialog.dart';
import 'package:raindrop_client/features/servers/controllers/server_events.dart';
import 'package:raindrop_client/features/servers/controllers/server_permissions.dart';
import 'package:raindrop_client/features/servers/controllers/session_controller.dart';
import 'package:raindrop_client/features/voice/controllers/voice_call_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _server = ServerProfile(
  id: 'server-1',
  host: 'home.example',
  port: 5001,
  displayName: 'Home',
);

UserProfile _me(String username) => UserProfile(
  userId: 'me',
  username: username,
  state: 'active',
  createdAtUtc: DateTime.utc(2026),
);

class FakeUsers extends Fake implements UsersApi {
  String username = 'alice';
  final asked = <String>[];
  ApiException? refusal;
  bool lookupsFail = false;

  @override
  Future<UserProfile> changeUsername(String token, String username) async {
    asked.add(username);
    if (refusal case final refusal?) throw refusal;
    this.username = username;
    return _me(username);
  }

  @override
  Future<PublicUserProfile> lookup(String token, String userId) async {
    if (lookupsFail) throw const ApiException(0, 'network_error', 'down');
    return PublicUserProfile(
      userId: userId,
      username: username,
      state: 'active',
    );
  }
}

class FakeChannel extends Fake implements RaindropChannel {}

class FakeSession extends ServerSession {
  FakeSession(this.users)
    : super(
        profile: _server,
        client: FakeChannel(),
        token: 't',
        currentUser: _me('alice'),
      );

  final FakeUsers users;

  @override
  UsersApi get usersApi => users;
}

class FakeSessions extends ServerSessionController {
  FakeSessions(this.session);

  final ServerSession? session;

  @override
  Future<ServerSession?> build(String serverId) async => session;
}

class FakeChannels extends ChannelsController {
  @override
  Future<List<Channel>> build(String serverId) async => const [];
}

class FakePermissions extends ServerPermissionsController {
  @override
  Future<MyRoles?> build(String serverId) async => null;
}

/// Never in a call, and without the real one's engine to take down.
class FakeCall extends VoiceCallController {
  @override
  VoiceCallState build() => const VoiceCallState();
}

void main() {
  late FakeUsers users;
  late ProviderContainer container;

  setUp(() => users = FakeUsers());

  Future<void> pump(
    WidgetTester tester,
    Widget child, {
    bool signedIn = true,
    bool profiles = false,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = AppPrefs(await SharedPreferences.getInstance());
    container = ProviderContainer(
      overrides: [
        appPrefsProvider.overrideWithValue(prefs),
        serverSessionProvider.overrideWith(
          () => FakeSessions(signedIn ? FakeSession(users) : null),
        ),
        serverInfoProvider.overrideWith((ref, _) async => null),
        serverEventsProvider.overrideWith((ref, _) => null),
        profilesSupportedProvider.overrideWith((ref, _) => profiles),
        memberProfileProvider.overrideWith((ref, _) => null),
        channelsProvider.overrideWith(FakeChannels.new),
        serverPermissionsProvider.overrideWith(FakePermissions.new),
        voiceCallProvider.overrideWith(FakeCall.new),
      ],
    );
    addTearDown(container.dispose);
    await container.read(serverSessionProvider(_server.id).future);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: ThemeData(extensions: const [AppSurfaces.dark]),
          home: Scaffold(body: child),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> openDialog(WidgetTester tester) async {
    await pump(tester, UsernameTile(serverId: _server.id));
    await tester.tap(find.text('Username'));
    await tester.pumpAndSettle();
  }

  final save = find.widgetWithText(FilledButton, 'Save');
  bool canSave(WidgetTester tester) =>
      tester.widget<FilledButton>(save).onPressed != null;

  testWidgets('claims the trimmed name, closes, and shows it', (tester) async {
    await openDialog(tester);
    final session = container.read(serverSessionProvider(_server.id)).value;

    await tester.enterText(find.byType(TextFormField), '  alice2 ');
    await tester.pump();
    await tester.tap(save);
    await tester.pumpAndSettle();

    expect(users.asked, ['alice2']);
    expect(find.byType(UsernameDialog), findsNothing);
    expect(find.text('alice2'), findsOneWidget);
    expect(
      container.read(serverSessionProvider(_server.id)).value,
      same(session),
    );
  });

  testWidgets('the name it has is not a change, other capitals are', (
    tester,
  ) async {
    await openDialog(tester);
    expect(canSave(tester), isFalse);

    await tester.enterText(find.byType(TextFormField), ' alice ');
    await tester.pump();
    expect(canSave(tester), isFalse);

    await tester.enterText(find.byType(TextFormField), 'Alice');
    await tester.pump();
    expect(canSave(tester), isTrue);
  });

  testWidgets('a name against the rules is not sent', (tester) async {
    await openDialog(tester);
    await tester.enterText(find.byType(TextFormField), 'a__b');
    await tester.pump();
    await tester.tap(save);
    await tester.pumpAndSettle();

    expect(users.asked, isEmpty);
    expect(find.textContaining('two separators'), findsOneWidget);
  });

  testWidgets('a refusal is shown, and the dialog stays for another try', (
    tester,
  ) async {
    users.refusal = const ApiException(9, 'username_taken', 'Already taken.');
    await openDialog(tester);
    await tester.enterText(find.byType(TextFormField), 'bob');
    await tester.pump();
    await tester.tap(save);
    await tester.pumpAndSettle();

    expect(find.text('Already taken.'), findsOneWidget);
    expect(container.read(ownUsernameProvider(_server.id)), 'alice');

    users.refusal = null;
    await tester.enterText(find.byType(TextFormField), 'bobby');
    await tester.pump();
    expect(find.text('Already taken.'), findsNothing);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.byType(UsernameDialog), findsNothing);
    expect(container.read(ownUsernameProvider(_server.id)), 'bobby');
  });

  testWidgets('the new name holds when it cannot be looked up', (tester) async {
    users.lookupsFail = true;
    await openDialog(tester);
    await tester.enterText(find.byType(TextFormField), 'alice2');
    await tester.pump();
    await tester.tap(save);
    await tester.pumpAndSettle();

    expect(find.text('alice2'), findsOneWidget);
  });

  testWidgets('nothing to change when not signed in', (tester) async {
    await pump(tester, UsernameTile(serverId: _server.id), signedIn: false);
    expect(find.byType(ListTile), findsNothing);
  });

  testWidgets('offered in the profile even on a server without profiles', (
    tester,
  ) async {
    await pump(tester, ProfileEditor(serverId: _server.id));
    expect(find.text('This server does not keep profiles.'), findsOneWidget);
    expect(find.text('alice'), findsOneWidget);
  });

  testWidgets('the profile fits a phone with the keyboard up', (tester) async {
    tester.view
      ..physicalSize = const Size(375, 667)
      ..devicePixelRatio = 1
      ..viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.reset);
    await pump(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => showProfileEditor(context, _server.id),
          child: const Text('open'),
        ),
      ),
      profiles: true,
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('alice'), findsOneWidget);
  });

  testWidgets("the sidebar's user panel follows a rename", (tester) async {
    await pump(
      tester,
      LayoutScope(
        config: mainDefaultLayout,
        buttons: const {},
        child: ChannelSidebar(server: _server, currentUser: _me('alice')),
      ),
    );
    expect(find.text('alice'), findsOneWidget);

    await container
        .read(ownUsernameProvider(_server.id).notifier)
        .change('alice2');
    await tester.pumpAndSettle();
    expect(find.text('alice'), findsNothing);
    expect(find.text('alice2'), findsOneWidget);
  });
}
