// Changing a username against a live RaindropServer: what the server accepts
// and refuses, what other members are told, and the app's own controller
// following it on a real session.
//
//   RAINDROP_TEST_SERVER=localhost:5097 flutter test test/integration/username_test.dart
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/core/models/server_profile.dart';
import 'package:raindrop_client/core/network/api_exception.dart';
import 'package:raindrop_client/core/network/event_stream.dart';
import 'package:raindrop_client/core/network/raindrop_channel.dart';
import 'package:raindrop_client/core/network/users_api.dart';
import 'package:raindrop_client/features/members/controllers/own_username.dart';
import 'package:raindrop_client/features/servers/controllers/server_events.dart';
import 'package:raindrop_client/features/servers/controllers/session_controller.dart';

import 'support/sign_up.dart';

Matcher _apiError(String code) =>
    throwsA(isA<ApiException>().having((e) => e.code, 'code', code));

class _Session extends ServerSessionController {
  _Session(this.session);

  final ServerSession session;

  @override
  Future<ServerSession?> build(String serverId) async => session;
}

void main() {
  late RaindropChannel client;
  late Directory dir;
  late UsersApi users;

  setUpAll(() async {
    dir = Directory.systemTemp.createTempSync('raindrop_username');
    if (integrationSkip != null) return;
    await loadCrypto();
    final parts = testServer!.split(':');
    client = RaindropChannel.firstContact(
      host: parts[0],
      port: int.parse(parts[1]),
    );
    users = UsersApi(client);
  });

  tearDownAll(() async {
    if (integrationSkip == null) await client.close();
    dir.deleteSync(recursive: true);
  });

  Future<SessionResult> register(String name) =>
      signUpIn(dir, users, username: freshName(name));

  test(
    'a rename is kept, told to other members, and frees the old name',
    () async {
      final alice = await register('alice');
      final bob = await register('bob');

      final stream = EventStream(client, bob.token);
      addTearDown(stream.close);
      final ready = stream.events
          .firstWhere((e) => e.type == ServerEventTypes.ready)
          .timeout(const Duration(seconds: 10));
      stream.start();
      await ready;

      final renamed = stream.events
          .firstWhere((e) => e.type == ServerEventTypes.memberRenamed)
          .timeout(const Duration(seconds: 10));
      final name = freshName('carol');
      expect((await users.changeUsername(alice.token, name)).username, name);

      final event = await renamed;
      expect(event.userId, alice.user.userId);
      expect(event.proto.memberRenamed.username, name);
      expect((await users.me(alice.token)).username, name);
      expect((await users.lookup(bob.token, alice.user.userId)).username, name);

      final old = alice.user.username;
      expect((await users.changeUsername(bob.token, old)).username, old);
    },
    skip: integrationSkip,
  );

  test(
    'a taken or malformed name is refused, other capitals are not',
    () async {
      final alice = await register('alice');
      final bob = await register('bob');

      await expectLater(
        users.changeUsername(alice.token, bob.user.username.toUpperCase()),
        _apiError('username_taken'),
      );
      await expectLater(
        users.changeUsername(alice.token, 'a__b'),
        _apiError('invalid_username'),
      );
      expect((await users.me(alice.token)).username, alice.user.username);

      final louder = alice.user.username.toUpperCase();
      expect(
        (await users.changeUsername(alice.token, louder)).username,
        louder,
      );
    },
    skip: integrationSkip,
  );

  test('the app shows the new name without a new session', () async {
    final alice = await register('alice');
    const id = 'server-1';
    final session = ServerSession(
      profile: const ServerProfile(
        id: id,
        host: 'localhost',
        port: 1,
        displayName: 'Home',
      ),
      client: client,
      token: alice.token,
      currentUser: alice.user,
    );
    final container = ProviderContainer(
      overrides: [
        serverSessionProvider.overrideWith(() => _Session(session)),
        serverEventsProvider.overrideWith((ref, _) => null),
      ],
    );
    addTearDown(container.dispose);
    await container.read(serverSessionProvider(id).future);
    final shown = <String?>[];
    container.listen(
      ownUsernameProvider(id),
      (_, name) => shown.add(name),
      fireImmediately: true,
    );

    final name = freshName('dora');
    await container.read(ownUsernameProvider(id).notifier).change(name);
    // Long enough for the lookup that follows to have answered.
    await Future<void>.delayed(const Duration(seconds: 1));

    expect(shown, [alice.user.username, name]);
    expect(container.read(serverSessionProvider(id)).value, same(session));
  }, skip: integrationSkip);
}
