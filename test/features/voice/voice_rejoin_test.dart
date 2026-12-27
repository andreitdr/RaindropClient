import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/core/models/server_profile.dart';
import 'package:raindrop_client/core/network/api_exception.dart';
import 'package:raindrop_client/core/network/raindrop_channel.dart';
import 'package:raindrop_client/core/network/users_api.dart';
import 'package:raindrop_client/core/network/voice_api.dart';
import 'package:raindrop_client/core/storage/app_prefs.dart';
import 'package:raindrop_client/core/theme/theme_controller.dart';
import 'package:raindrop_client/core/voice/call_session_host.dart';
import 'package:raindrop_client/core/voice/voice_engine.dart';
import 'package:raindrop_client/features/channels/controllers/channels_controller.dart';
import 'package:raindrop_client/features/channels/models/channel.dart';
import 'package:raindrop_client/features/servers/controllers/server_events.dart';
import 'package:raindrop_client/features/servers/controllers/session_controller.dart';
import 'package:raindrop_client/features/voice/controllers/voice_call_controller.dart';
import 'package:raindrop_client/features/voice/controllers/voice_roster_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _serverId = 'server-1';
const _channelId = 'lounge';

/// The waits between a dropped call's tries, as the controller makes them.
const _waits = [1, 3, 6, 10, 10];

class _NoNetwork implements RaindropChannel {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('${invocation.memberName}');
}

class _Users implements UsersApi {
  @override
  Future<ServerInfo> serverInfo() async =>
      const ServerInfo(protocolVersion: '1');

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('${invocation.memberName}');
}

/// Call control as the test scripts it: `JoinVoice` throws what [failures]
/// holds, one per try, and admits once they run out.
class _Voice implements VoiceApi {
  final failures = <ApiException>[];
  int joins = 0;

  @override
  Future<VoiceJoinResult> join(
    String token, {
    required String channelId,
    bool selfMute = false,
    bool selfDeaf = false,
  }) async {
    joins++;
    if (failures.isNotEmpty) throw failures.removeAt(0);
    return VoiceJoinResult(
      channelId: channelId,
      transport: 'fake',
      url: null,
      path: '/signal',
      token: 'join-token',
      expiresAtUtc: DateTime.utc(2027),
      you: VoiceParticipant(
        channelId: channelId,
        userId: 'me',
        selfMute: selfMute,
        selfDeaf: selfDeaf,
        serverMute: false,
        suppressed: false,
        connected: false,
        joinedAtUtc: DateTime.utc(2026),
      ),
      participants: const [],
    );
  }

  @override
  Future<bool> leave(String token, {required String channelId}) async => true;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('${invocation.memberName}');
}

/// Media that connects at once and drops when told to. Every other stream is
/// silent and every other call does nothing.
class _Engine implements VoiceEngine {
  final drops = StreamController<VoiceDisconnectReason>.broadcast();

  @override
  Stream<VoiceDisconnectReason> get disconnects => drops.stream;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      invocation.isGetter ? const Stream<Never>.empty() : Future<void>.value();
}

class _Session extends ServerSession {
  _Session(this.voice)
    : super(
        profile: const ServerProfile(
          id: _serverId,
          host: 'home.example',
          port: 5001,
          displayName: 'Home',
        ),
        client: _NoNetwork(),
        token: 'session-token',
        currentUser: UserProfile(
          userId: 'me',
          username: 'alice',
          state: 'active',
          createdAtUtc: DateTime.utc(2026),
        ),
      );

  final _Voice voice;

  @override
  UsersApi get usersApi => _Users();

  @override
  VoiceApi get voiceApi => voice;
}

class _Sessions extends ServerSessionController {
  _Sessions(this.session);

  final ServerSession session;

  @override
  Future<ServerSession?> build(String serverId) async => session;
}

class _Channels extends ChannelsController {
  @override
  Future<List<Channel>> build(String arg) async => const [];
}

class _Roster extends VoiceRosterController {
  @override
  Future<VoiceRoster> build(String arg) async => const VoiceRoster(
    available: true,
    transport: 'fake',
    maximumParticipants: 25,
    maximumCameraPublishers: 0,
    maximumScreenShares: 0,
    byChannel: {},
  );
}

/// A call that is up, with the server it is on.
///
/// Its container is never disposed: the controller reads a provider as it is
/// disposed, which a container being disposed refuses. Every test ends with no
/// call, so nothing is left running.
class _Call {
  _Call(this.container, this.voice, this.engines);

  final ProviderContainer container;
  final _Voice voice;

  /// One per join the server admitted.
  final List<_Engine> engines;

  VoiceCallState get state => container.read(voiceCallProvider);

  static Future<_Call> join() async {
    SharedPreferences.setMockInitialValues(const {});
    final prefs = AppPrefs(await SharedPreferences.getInstance());
    final voice = _Voice();
    final engines = <_Engine>[];
    final container = ProviderContainer(
      overrides: [
        appPrefsProvider.overrideWithValue(prefs),
        callSessionHostProvider.overrideWithValue(
          const InactiveCallSessionHost(),
        ),
        voiceEngineFactoryProvider.overrideWithValue((_) {
          final engine = _Engine();
          engines.add(engine);
          return engine;
        }),
        serverSessionProvider.overrideWith(() => _Sessions(_Session(voice))),
        serverEventsProvider.overrideWith((ref, _) => null),
        channelsProvider.overrideWith(_Channels.new),
        voiceRosterProvider.overrideWith(_Roster.new),
      ],
    );
    await container
        .read(voiceCallProvider.notifier)
        .join(_serverId, _channelId);
    return _Call(container, voice, engines);
  }

  /// The media connection is lost, as when a phone changes network.
  Future<void> drop(WidgetTester tester) async {
    engines.last.drops.add(VoiceDisconnectReason.networkFailure);
    await tester.pump();
  }
}

ApiException _unreachable() => ApiException.network('no route to host');

void main() {
  testWidgets('a rejoin outlasts a server that cannot be reached', (
    tester,
  ) async {
    final call = await _Call.join();
    call.voice.failures.addAll([_unreachable(), _unreachable()]);
    await call.drop(tester);

    for (final seconds in _waits.take(2)) {
      await tester.pump(Duration(seconds: seconds));
      expect(call.state.status, VoiceCallStatus.reconnecting);
      expect(call.state.notice, isNull);
    }
    await tester.pump(Duration(seconds: _waits[2]));

    expect(call.state.status, VoiceCallStatus.connected);
    expect(call.voice.joins, 4); // the first, two that failed, and this one
    expect(call.engines, hasLength(2));
    await call.container.read(voiceCallProvider.notifier).leave();
  });

  testWidgets('a rejoin gives up after its five tries', (tester) async {
    final call = await _Call.join();
    call.voice.failures.addAll([for (final _ in _waits) _unreachable()]);
    await call.drop(tester);

    for (final seconds in _waits) {
      await tester.pump(Duration(seconds: seconds));
    }

    expect(call.voice.joins, 1 + _waits.length);
    expect(call.state.status, VoiceCallStatus.idle);
    expect(call.state.notice, 'Lost the connection to the call.');
  });

  testWidgets('a refusal ends a rejoin at once', (tester) async {
    final call = await _Call.join();
    call.voice.failures.add(const ApiException(7, 'missing_permission', 'No.'));
    await call.drop(tester);

    await tester.pump(Duration(seconds: _waits.first));

    expect(call.voice.joins, 2);
    expect(call.state.status, VoiceCallStatus.idle);
    expect(call.state.notice, 'You can no longer join that call.');
  });
}
