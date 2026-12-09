// Direct messages against a live RaindropServer, with the real Rust core: two
// members write to each other end to end, the server's owner can neither list,
// read nor join their channel, and a block stops posting. The owner must be the
// first account, so this needs a server with a fresh database:
//
//   RAINDROP_TEST_SERVER=localhost:5097 flutter test test/integration/direct_messages_test.dart
import 'dart:io';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/core/crypto/bridge/frb_generated.dart';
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

Matcher _apiError(String code) =>
    throwsA(isA<ApiException>().having((e) => e.code, 'code', code));

typedef _Member = ({ChannelGroups groups, String token, String userId});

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
      key: Uint8List(32)..fillRange(0, 32, name.length + 9),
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
    return (groups: groups, token: account.token, userId: keys.userId);
  }

  late _Member owner;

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
    dir = Directory.systemTemp.createTempSync('raindrop_direct');
    owner = await member('owner');
  });
  tearDownAll(() {
    if (_skip == null) dir.deleteSync(recursive: true);
  });

  test(
    'two members write to each other, and nobody else can list, read or join it',
    () async {
      final info = await users.serverInfo();
      expect(info.capabilities, contains(directMessagesCapability));

      final alice = await member('alice');
      final bob = await member('bob');
      final channel = await channels.openDirect(
        alice.token,
        userId: bob.userId,
      );
      expect(channel.isDirect, isTrue);
      expect(channel.participantIds.toSet(), {alice.userId, bob.userId});
      expect(
        (await channels.openDirect(bob.token, userId: alice.userId)).channelId,
        channel.channelId,
      );

      final payload = MessagePayload.text(
        'just us',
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
      await bob.groups.onConnected();
      final bytes = await bob.groups.decrypt(
        channelId: channel.channelId,
        messageId: sent.messageId,
        sentAt: sent.sentAtUtc,
        ciphertext: ciphertext,
        epoch: sent.epoch!,
        authorId: sent.authorId,
        senderDeviceId: sent.senderDeviceId,
      );
      expect(MessagePayload.tryDecode(bytes!)!.body, 'just us');

      // The owner holds every permission there is, and still sees nothing.
      final theirs = await channels.list(owner.token);
      expect(
        theirs.channels.map((c) => c.channelId),
        isNot(contains(channel.channelId)),
      );
      await expectLater(
        messages.history(owner.token, channelId: channel.channelId),
        _apiError('channel_not_found'),
      );
      await expectLater(
        api.groupState(owner.token, channel.channelId),
        throwsA(isA<ApiException>()),
      );
      await expectLater(
        messages.sendEncrypted(
          owner.token,
          channelId: channel.channelId,
          message: ciphertext,
        ),
        _apiError('channel_not_found'),
      );

      // A block either way stops both; lifting it lets them write again.
      await channels.block(bob.token, userId: alice.userId);
      expect(await channels.blocked(bob.token), [alice.userId]);
      Future<void> say(_Member from) async => messages.sendEncrypted(
        from.token,
        channelId: channel.channelId,
        message: await from.groups.encrypt(
          channel.channelId,
          MessagePayload.text('hi', clientMessageId: _uuid.v4()).encode(),
        ),
      );
      await expectLater(say(alice), _apiError('missing_permission'));
      await expectLater(say(bob), _apiError('missing_permission'));
      await channels.unblock(bob.token, userId: alice.userId);
      await say(alice);

      await expectLater(
        channels.openDirect(alice.token, userId: alice.userId),
        _apiError('invalid_direct'),
      );
    },
    skip: _skip,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
