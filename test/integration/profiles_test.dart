// Profiles against a live RaindropServer, with the real Rust core: a member's
// profile is sealed on their device, the server keeps a blob it cannot open,
// and another member opens it only once a message from them has carried the
// key.
//
//   RAINDROP_TEST_SERVER=localhost:5097 flutter test test/integration/profiles_test.dart
import 'dart:io';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/core/crypto/bridge/frb_generated.dart';
import 'package:raindrop_client/core/crypto/crypto_engine.dart';
import 'package:raindrop_client/core/crypto/identity_crypto.dart';
import 'package:raindrop_client/core/crypto/message_payload.dart';
import 'package:raindrop_client/core/crypto/mls_crypto_engine.dart';
import 'package:raindrop_client/core/network/channels_api.dart';
import 'package:raindrop_client/core/network/e2ee_api.dart';
import 'package:raindrop_client/core/network/members_api.dart';
import 'package:raindrop_client/core/network/raindrop_channel.dart';
import 'package:raindrop_client/core/network/text_messages_api.dart';
import 'package:raindrop_client/core/network/users_api.dart';
import 'package:raindrop_client/features/members/models/member_profile.dart';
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
  late MembersApi members;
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
    members = MembersApi(client);
    messages = TextMessagesApi(client);
    api = E2eeApi(client);
    dir = Directory.systemTemp.createTempSync('raindrop_profiles');
  });
  tearDownAll(() {
    if (_skip == null) dir.deleteSync(recursive: true);
  });

  test(
    'a profile opens for a member only once a message brought its key',
    () async {
      final info = await users.serverInfo();
      expect(info.capabilities, contains(profilesCapability));

      final alice = await member('alice');
      final bob = await member('bob');

      // Alice's key, as any device of hers derives it.
      final root = await IdentityCrypto.newRoot();
      final key = await IdentityCrypto.profileKey(root, info.identityKey!);
      expect(await IdentityCrypto.profileKey(root, info.identityKey!), key);

      const profile = MemberProfile(about: 'Here for the rain.');
      final sealed = await IdentityCrypto.sealProfile(
        key: key,
        userId: alice.userId,
        plaintext: profile.encode(),
      );
      final setAt = await members.setProfile(alice.token, sealed);
      expect(setAt, isNotNull);

      final roster = await members.list(bob.token);
      expect(
        roster.singleWhere((m) => m.userId == alice.userId).profileUpdatedAtUtc,
        setAt,
      );

      // Bob gets the blob but has no key for it yet, and it is hers alone.
      final fetched = (await members.profiles(bob.token, [
        alice.userId,
        bob.userId,
      ])).single;
      expect(fetched.sealed, sealed);
      expect(await bob.engine.profileKey(alice.userId), isNull);
      await expectLater(
        IdentityCrypto.openProfile(
          key: key,
          userId: bob.userId,
          blob: fetched.sealed,
        ),
        throwsA(isA<CryptoException>()),
      );

      // A message from Alice carries it, and Bob's device keeps it.
      final channel = await channels.openDirect(
        alice.token,
        userId: bob.userId,
      );
      final payload = MessagePayload.text(
        'hello',
        clientMessageId: _uuid.v4(),
      ).withProfileKey(key);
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
      final learned = bob.groups.profileKeysLearned.first;
      await bob.groups.decrypt(
        channelId: channel.channelId,
        messageId: sent.messageId,
        sentAt: sent.sentAtUtc,
        ciphertext: ciphertext,
        epoch: sent.epoch!,
        authorId: sent.authorId,
        senderDeviceId: sent.senderDeviceId,
      );
      expect(await learned, alice.userId);

      final known = (await bob.engine.profileKey(alice.userId))!;
      final opened = MemberProfile.tryDecode(
        await IdentityCrypto.openProfile(
          key: known,
          userId: alice.userId,
          blob: fetched.sealed,
        ),
      )!;
      expect(opened.about, 'Here for the rain.');

      // Removing it leaves nothing to fetch.
      expect(await members.setProfile(alice.token, Uint8List(0)), isNull);
      expect(await members.profiles(bob.token, [alice.userId]), isEmpty);
    },
    skip: _skip,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
