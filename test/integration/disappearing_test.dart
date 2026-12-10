// Disappearing messages against a live RaindropServer, with the real Rust
// core: a channel's timer stamps each message with when it goes, and the
// device that read it forgets it then.
//
//   RAINDROP_TEST_SERVER=localhost:5097 flutter test test/integration/disappearing_test.dart
import 'dart:io';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/core/crypto/bridge/frb_generated.dart';
import 'package:raindrop_client/core/crypto/crypto_engine.dart';
import 'package:raindrop_client/core/crypto/message_payload.dart';
import 'package:raindrop_client/core/crypto/mls_crypto_engine.dart';
import 'package:raindrop_client/core/network/api_exception.dart';
import 'package:raindrop_client/core/network/channels_api.dart';
import 'package:raindrop_client/core/network/e2ee_api.dart';
import 'package:raindrop_client/core/network/raindrop_channel.dart';
import 'package:raindrop_client/core/network/text_messages_api.dart';
import 'package:raindrop_client/core/network/users_api.dart';
import 'package:raindrop_client/features/security/controllers/channel_groups.dart';
import 'package:uuid/uuid.dart';

const _library = '../RaindropCrypto/target/debug/libraindrop_crypto_ffi.dylib';
final _server = Platform.environment['RAINDROP_TEST_SERVER'];
final _skip = _server == null
    ? 'set RAINDROP_TEST_SERVER'
    : !File(_library).existsSync()
    ? 'build RaindropCrypto first'
    : null;

const _uuid = Uuid();

typedef _Member = ({
  ChannelGroups groups,
  MlsCryptoEngine engine,
  String token,
  String userId,
});

void main() {
  late Directory dir;
  late UsersApi users;
  late ChannelsApi channels;
  late TextMessagesApi messages;
  late E2eeApi api;

  Future<_Member> member(String name) async {
    final account = await users.register(
      userId: _uuid.v4(),
      username: '$name${DateTime.now().microsecondsSinceEpoch % 100000000}',
      password: 'correct horse battery',
    );
    final engine = await MlsCryptoEngine.open(
      path: '${dir.path}/$name.db',
      key: Uint8List(32)..fillRange(0, 32, name.length + 3),
    );
    final keys = await engine.createIdentity(
      userId: account.user.userId,
      deviceId: _uuid.v4(),
    );
    await api.registerDevice(account.token, keys.certificate);
    final nonce = await api.sessionChallenge(account.token);
    await api.bindSession(
      account.token,
      deviceId: keys.deviceId,
      signature: await engine.signSessionChallenge(nonce),
    );
    final groups = ChannelGroups(
      engine: engine,
      api: api,
      token: account.token,
      self: DeviceRef(userId: keys.userId, deviceId: keys.deviceId),
    );
    await groups.topUpKeyPackages();
    return (
      groups: groups,
      engine: engine,
      token: account.token,
      userId: keys.userId,
    );
  }

  setUpAll(() async {
    if (_skip != null) return;
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(File(_library).absolute.path),
    );
    final parts = _server!.split(':');
    final client = RaindropChannel.forServer(
      host: parts[0],
      port: int.parse(parts[1]),
    );
    users = UsersApi(client);
    channels = ChannelsApi(client);
    messages = TextMessagesApi(client);
    api = E2eeApi(client);
    dir = Directory.systemTemp.createTempSync('raindrop_disappearing');
  });
  tearDownAll(() {
    if (_skip == null) dir.deleteSync(recursive: true);
  });

  test(
    'a message sent under a timer carries its time, and the device forgets it then',
    () async {
      final info = await users.serverInfo();
      expect(info.capabilities, contains(disappearingMessagesCapability));

      final alice = await member('alice');
      final bob = await member('bob');
      final channel = await channels.openDirect(
        alice.token,
        userId: bob.userId,
      );

      await expectLater(
        channels.setDisappearing(
          alice.token,
          channelId: channel.channelId,
          after: const Duration(hours: 1),
        ),
        throwsA(
          isA<ApiException>().having(
            (e) => e.code,
            'code',
            'invalid_disappearing_time',
          ),
        ),
      );
      // Either member of a direct channel may set it.
      final timed = await channels.setDisappearing(
        bob.token,
        channelId: channel.channelId,
        after: const Duration(days: 1),
      );
      expect(timed.disappearAfter, const Duration(days: 1));

      final payload = MessagePayload.text(
        'soon gone',
        clientMessageId: _uuid.v4(),
      );
      final ciphertext = await alice.groups.encrypt(
        channel.channelId,
        payload.encode(),
      );
      final sent = await messages.sendEncrypted(
        alice.token,
        channelId: channel.channelId,
        message: ciphertext,
      );
      expect(sent.expiresAtUtc, sent.sentAtUtc.add(const Duration(days: 1)));

      final history = await messages.history(
        bob.token,
        channelId: channel.channelId,
      );
      expect(history.messages.single.expiresAtUtc, sent.expiresAtUtc);

      await bob.groups.onConnected();
      final bytes = await bob.groups.decrypt(
        channelId: channel.channelId,
        messageId: sent.messageId,
        sentAt: sent.sentAtUtc,
        ciphertext: ciphertext,
        epoch: sent.epoch!,
        authorId: sent.authorId,
        senderDeviceId: sent.senderDeviceId,
        expiresAt: sent.expiresAtUtc,
      );
      expect(MessagePayload.tryDecode(bytes!)!.body, 'soon gone');

      // Not yet: the device keeps it until its time.
      expect(await bob.engine.forgetExpiredMessages(DateTime.now()), 0);
      expect(
        await bob.engine.forgetExpiredMessages(
          sent.expiresAtUtc!.add(const Duration(seconds: 1)),
        ),
        1,
      );
      final group = groupIdForChannel(channel.channelId);
      expect(await bob.engine.cachedMessages(group), isEmpty);

      final cleared = await channels.setDisappearing(
        alice.token,
        channelId: channel.channelId,
        after: null,
      );
      expect(cleared.disappearAfter, isNull);
    },
    skip: _skip,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
