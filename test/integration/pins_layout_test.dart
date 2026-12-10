// Pinned messages and the channel arrangement (categories, order, topics)
// against a live RaindropServer, with the real Rust core. Both need a
// moderator, so this needs a server with a fresh database, whose first account
// owns it:
//
//   RAINDROP_TEST_SERVER=localhost:5097 flutter test test/integration/pins_layout_test.dart
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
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

import 'support/sign_up.dart';

const _uuid = Uuid();

Matcher _apiError(String code) =>
    throwsA(isA<ApiException>().having((e) => e.code, 'code', code));

void main() {
  late Directory dir;
  late UsersApi users;
  late ChannelsApi channels;
  late TextMessagesApi messages;
  late E2eeApi api;

  /// The server's owner: the first account, made before anything else.
  late String ownerToken;

  setUpAll(() async {
    if (integrationSkip != null) return;
    await loadCrypto();
    final parts = testServer!.split(':');
    final client = RaindropChannel.forServer(
      host: parts[0],
      port: int.parse(parts[1]),
    );
    users = UsersApi(client);
    channels = ChannelsApi(client);
    messages = TextMessagesApi(client);
    api = E2eeApi(client);
    final ownerDir = Directory.systemTemp.createTempSync('raindrop_owner');
    try {
      ownerToken = (await signUpIn(
        ownerDir,
        users,
        username: 'owner${DateTime.now().microsecondsSinceEpoch % 100000000}',
      )).token;
    } finally {
      ownerDir.deleteSync(recursive: true);
    }
  });
  setUp(() => dir = Directory.systemTemp.createTempSync('raindrop_pins'));
  tearDown(() => dir.deleteSync(recursive: true));

  Future<(ChannelGroups, String)> member(String name) async {
    final engine = await MlsCryptoEngine.open(
      path: '${dir.path}/$name.db',
      key: Uint8List(32)..fillRange(0, 32, name.length + 5),
    );
    final account = await signUp(
      users,
      engine,
      username: '$name${DateTime.now().microsecondsSinceEpoch % 100000000}',
    );
    final keys = (await engine.device())!;
    final groups = ChannelGroups(
      engine: engine,
      api: api,
      token: account.token,
      self: DeviceRef(userId: keys.userId, deviceId: keys.deviceId),
    );
    await groups.topUpKeyPackages();
    return (groups, account.token);
  }

  test(
    'a moderator pins a message, everyone finds and reads it, and it goes with the message',
    () async {
      final info = await users.serverInfo();
      expect(info.capabilities, contains(pinsCapability));

      final (carol, carolToken) = await member('carol');
      final (bob, bobToken) = await member('bob');
      final channelId = (await channels.create(
        carolToken,
        name: 'pins${DateTime.now().microsecondsSinceEpoch % 100000}',
      )).channelId;

      final payload = MessagePayload.text(
        'the plan',
        clientMessageId: _uuid.v4(),
      );
      final ciphertext = await carol.encrypt(channelId, payload.encode());
      final stored = await messages.sendEncrypted(
        carolToken,
        channelId: channelId,
        message: ciphertext,
      );

      await expectLater(
        messages.pin(bobToken, messageId: stored.messageId),
        _apiError('missing_permission'),
      );
      final pin = await messages.pin(ownerToken, messageId: stored.messageId);
      expect(pin.messageId, stored.messageId);

      final pins = await messages.pins(bobToken, channelId: channelId);
      expect([for (final p in pins) p.message.messageId], [stored.messageId]);
      await bob.onConnected();
      final pinned = pins.single.message;
      final bytes = await bob.decrypt(
        channelId: channelId,
        messageId: pinned.messageId,
        sentAt: pinned.sentAtUtc,
        ciphertext: pinned.ciphertext!,
        epoch: pinned.epoch!,
        authorId: pinned.authorId,
        senderDeviceId: pinned.senderDeviceId,
      );
      expect(MessagePayload.tryDecode(bytes!)!.body, 'the plan');

      await messages.delete(carolToken, messageId: stored.messageId);
      expect(await messages.pins(bobToken, channelId: channelId), isEmpty);
    },
    skip: integrationSkip,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'channels are put in categories and in order, with topics, for everyone',
    () async {
      final info = await users.serverInfo();
      expect(info.capabilities, contains(channelLayoutCapability));

      final (_, bobToken) = await member('bob');
      final stamp = DateTime.now().microsecondsSinceEpoch % 100000;
      final first = await channels.create(ownerToken, name: 'first$stamp');
      final second = await channels.create(ownerToken, name: 'second$stamp');

      final category = await channels.createCategory(ownerToken, name: 'Work');
      final layout = await channels.arrange(
        ownerToken,
        channels: [
          ChannelPlacement(
            channelId: second.channelId,
            categoryId: category.categoryId,
            position: 0,
          ),
          ChannelPlacement(
            channelId: first.channelId,
            categoryId: category.categoryId,
            position: 1,
          ),
        ],
      );
      expect(
        layout.categories.map((c) => c.categoryId),
        contains(category.categoryId),
      );
      await channels.setTopic(
        ownerToken,
        channelId: first.channelId,
        topic: 'what we do',
      );

      final seen = await channels.list(bobToken);
      final mine = [
        for (final c in seen.channels)
          if (c.categoryId == category.categoryId) c,
      ];
      expect(mine.map((c) => c.channelId), [second.channelId, first.channelId]);
      expect(mine.last.topic, 'what we do');
      expect(seen.categories.map((c) => c.name), contains('Work'));

      await expectLater(
        channels.arrange(
          bobToken,
          channels: [
            ChannelPlacement(
              channelId: first.channelId,
              categoryId: null,
              position: 0,
            ),
          ],
        ),
        _apiError('missing_permission'),
      );
      await expectLater(
        channels.setTopic(bobToken, channelId: first.channelId, topic: 'mine'),
        _apiError('missing_permission'),
      );

      await channels.deleteCategory(
        ownerToken,
        categoryId: category.categoryId,
      );
      final after = await channels.list(bobToken);
      expect(
        after.channels
            .firstWhere((c) => c.channelId == first.channelId)
            .categoryId,
        isNull,
      );
    },
    skip: integrationSkip,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
