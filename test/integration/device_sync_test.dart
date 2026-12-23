// A person's second device against a real RaindropServer and the real Rust
// core: it reads what was said before it existed once their first device hands
// the history over, straight from one to the other, and goes on reading the
// channel for itself. Same setup as e2ee_messages_test.dart.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/core/crypto/crypto_engine.dart';
import 'package:raindrop_client/core/crypto/device_channel.dart';
import 'package:raindrop_client/core/crypto/message_payload.dart';
import 'package:raindrop_client/core/crypto/mls_crypto_engine.dart';
import 'package:raindrop_client/core/network/channels_api.dart';
import 'package:raindrop_client/core/network/e2ee_api.dart';
import 'package:raindrop_client/core/network/raindrop_channel.dart';
import 'package:raindrop_client/core/network/text_messages_api.dart';
import 'package:raindrop_client/core/network/users_api.dart';
import 'package:raindrop_client/core/storage/identity_store.dart';
import 'package:raindrop_client/core/sync/sync_link.dart';
import 'package:raindrop_client/features/identity/controllers/device_sync_session.dart';
import 'package:raindrop_client/features/identity/device_sign_in.dart';
import 'package:raindrop_client/features/search/controllers/message_search.dart';
import 'package:raindrop_client/features/security/controllers/channel_groups.dart';
import 'package:uuid/uuid.dart';

import '../support/fake_device.dart';
import 'support/sign_up.dart';

const _uuid = Uuid();

/// One device of somebody's, signed in.
class _Device {
  _Device(this.engine, this.groups, this.token, this.userId);

  final MlsCryptoEngine engine;
  final ChannelGroups groups;
  final String token;
  final String userId;
}

Future<void> _until(FutureOr<bool> Function() done, String what) async {
  final deadline = DateTime.now().add(const Duration(seconds: 20));
  while (!await done()) {
    if (DateTime.now().isAfter(deadline)) fail('waited too long for $what');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

void main() {
  late Directory dir;
  late UsersApi users;
  late ChannelsApi channels;
  late TextMessagesApi messages;
  late E2eeApi api;
  final closing = <Future<void> Function()>[];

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
  });
  setUp(() => dir = Directory.systemTemp.createTempSync('raindrop_devices'));
  tearDown(() async {
    for (final close in closing.reversed) {
      await close();
    }
    closing.clear();
    dir.deleteSync(recursive: true);
  });

  var stores = 0;

  /// A device of [person]'s; their first when there is a [username].
  Future<_Device> device(ClientIdentity person, {String? username}) async {
    final engine = await MlsCryptoEngine.open(
      path: '${dir.path}/${stores++}.db',
      key: Uint8List(32)..fillRange(0, 32, 5),
    );
    closing.add(() async => engine.dispose());
    final session = await signInWithDevice(
      api: users,
      engine: engine,
      identity: person,
      serverKey: (await users.serverInfo()).identityKey!,
      username: username,
    );
    final keys = (await engine.device())!;
    final groups = ChannelGroups(
      engine: engine,
      api: api,
      token: session.token,
      self: DeviceRef(userId: keys.userId, deviceId: keys.deviceId),
      history: (channelId, {before}) => messages.history(
        session.token,
        channelId: channelId,
        before: before,
        limit: 10,
      ),
      updates: (channelId, {before}) => messages.updates(
        session.token,
        channelId: channelId,
        before: before,
        limit: 10,
      ),
    );
    await groups.topUpKeyPackages();
    return _Device(engine, groups, session.token, keys.userId);
  }

  Future<ChannelMessage> say(_Device from, String channelId, String text) =>
      _post(
        from,
        channelId,
        MessagePayload.text(text, clientMessageId: _uuid.v4()),
        (c) async {
          final m = await messages.sendEncrypted(
            from.token,
            channelId: channelId,
            message: c,
          );
          return (m, m.messageId, m.sentAtUtc);
        },
      );

  Future<MessageUpdate> react(_Device from, ChannelMessage to, String emoji) =>
      _post(
        from,
        to.channelId,
        MessagePayload.reaction(to.messageId, emoji, clientMessageId: 'c'),
        (c) async {
          final u = await messages.sendUpdate(
            from.token,
            messageId: to.messageId,
            update: c,
          );
          return (u, u.updateId, u.sentAtUtc);
        },
      );

  /// What [reader] can make of [m], as its chat would.
  Future<String?> read(_Device reader, ChannelMessage m) async {
    final bytes = await reader.groups.decrypt(
      channelId: m.channelId,
      messageId: m.messageId,
      sentAt: m.sentAtUtc,
      ciphertext: m.ciphertext!,
      epoch: m.epoch!,
      authorId: m.authorId,
      senderDeviceId: m.senderDeviceId,
    );
    return bytes == null ? null : MessagePayload.tryDecode(bytes)?.body;
  }

  Future<List<String?>> everything(_Device reader, String channelId) async {
    final said = <String?>[];
    String? before;
    do {
      final page = await messages.history(
        reader.token,
        channelId: channelId,
        before: before,
        limit: 50,
      );
      for (final m in page.messages.reversed) {
        if (!m.deleted) said.add(await read(reader, m));
      }
      before = page.nextCursor;
    } while (before != null);
    return said;
  }

  /// [old] and [young] on one network, approved by each other.
  Future<(DeviceSyncSession, DeviceSyncSession)> meet(
    Uint8List root,
    _Device old,
    _Device young,
  ) async {
    final keys = [await SyncKey.generate(), await SyncKey.generate()];
    final hosts = [FakeDevice('old', keys[0]), FakeDevice('young', keys[1])];
    hosts[0].open['here'] = old.engine;
    hosts[1].open['here'] = young.engine;
    hosts[0].approves(keys[1]);
    hosts[1].approves(keys[0]);
    final listener = await SyncListener.start(root: root, key: keys[0].secret);
    closing.add(listener.close);
    final accepted = listener.links.first;
    final link = await TcpSyncLink.dial(
      InternetAddress.loopbackIPv4,
      listener.port,
      root: root,
      key: keys[1].secret,
    );
    final sessions = [
      for (final (link, host) in [(await accepted, hosts[0]), (link, hosts[1])])
        DeviceSyncSession(
          link: link,
          host: host,
          announceInterval: const Duration(milliseconds: 50),
        ),
    ];
    for (final session in sessions) {
      unawaited(session.run());
      closing.add(session.close);
    }
    await _until(
      () => sessions.every((s) => s.stage == DeviceSyncStage.upToDate),
      'the two to be level',
    );
    return (sessions[0], sessions[1]);
  }

  test(
    'a new device reads the whole history, and the channel after it',
    () async {
      final alice = await newPerson();
      final phone = await device(alice, username: freshName('alice'));
      final bob = await device(await newPerson(), username: freshName('bob'));
      final channelId = (await channels.create(
        phone.token,
        name: freshName('devices'),
      )).channelId;

      // A conversation, over more than one page and more than one sender.
      final sent = <ChannelMessage>[await say(phone, channelId, 'message 0')];
      await bob.groups.onConnected();
      await bob.groups.ensureJoined(channelId);
      for (var i = 1; i < 30; i++) {
        sent.add(await say(i.isEven ? phone : bob, channelId, 'message $i'));
      }
      final reaction = await react(bob, sent[4], '🌧');
      await phone.groups.ensureJoined(channelId);
      expect(await everything(phone, channelId), hasLength(30));

      // The laptop is paired. By itself it reads nothing from before.
      final laptop = await device(alice);
      expect(laptop.userId, phone.userId);
      await laptop.groups.ensureJoined(channelId);
      final alone = await everything(laptop, channelId);
      expect(alone.whereType<String>(), isEmpty);

      final (_, young) = await meet(alice.root, phone, laptop);
      expect(young.messages, greaterThanOrEqualTo(30));
      expect(
        (await everything(laptop, channelId))..sort(),
        [for (var i = 0; i < 30; i++) 'message $i']..sort(),
      );
      // The reaction too, and everything can be searched.
      final reacted = await laptop.groups.decrypt(
        channelId: channelId,
        messageId: reaction.updateId,
        sentAt: reaction.sentAtUtc,
        ciphertext: reaction.ciphertext,
        epoch: reaction.epoch,
        authorId: reaction.authorId,
        senderDeviceId: reaction.senderDeviceId,
      );
      expect(MessagePayload.tryDecode(reacted!)!.body, '🌧');
      await MessageSearch(laptop.engine).catchUp();
      expect(
        await laptop.engine.search('message', channelIds: [channelId]),
        hasLength(30),
      );

      // It takes part like any device: what is said now it reads for itself,
      // and its own words reach the others.
      await phone.groups.ensureJoined(channelId);
      await bob.groups.ensureJoined(channelId);
      final live = await say(bob, channelId, 'and now');
      expect(await read(laptop, live), 'and now');
      final own = await say(laptop, channelId, 'from the laptop');
      expect(await read(bob, own), 'from the laptop');
      expect(await read(phone, own), 'from the laptop');
    },
    skip: integrationSkip,
  );

  test('a deletion one device missed reaches it from the other', () async {
    final alice = await newPerson();
    final phone = await device(alice, username: freshName('alice'));
    final channelId = (await channels.create(
      phone.token,
      name: freshName('gone'),
    )).channelId;
    final regretted = await say(phone, channelId, 'regretted');
    await say(phone, channelId, 'kept');
    final laptop = await device(alice);
    await meet(alice.root, phone, laptop);
    final group = groupIdForChannel(channelId);
    expect(await laptop.engine.cachedMessages(group), hasLength(2));

    await messages.delete(phone.token, messageId: regretted.messageId);
    await phone.groups.forget(channelId, {
      regretted.messageId: regretted.sentAtUtc,
    });
    await _until(
      () async => (await laptop.engine.cachedMessages(group)).length == 1,
      'the deletion',
    );
    expect(await phone.engine.cachedMessages(group), hasLength(1));
  }, skip: integrationSkip);
}

Future<T> _post<T>(
  _Device from,
  String channelId,
  MessagePayload payload,
  Future<(T, String, DateTime)> Function(Uint8List ciphertext) send,
) async {
  final ciphertext = await from.groups.encrypt(channelId, payload.encode());
  final (stored, id, sentAt) = await send(ciphertext);
  await from.groups.rememberSent(
    channelId: channelId,
    messageId: id,
    sentAt: sentAt,
    ciphertext: ciphertext,
  );
  return stored;
}
