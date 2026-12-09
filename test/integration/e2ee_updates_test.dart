// Editing messages and reacting to them, against a real RaindropServer and the
// real Rust core, and searching what was read. Same setup as
// e2ee_messages_test.dart.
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
import 'package:raindrop_client/features/chat/models/message_updates.dart';
import 'package:raindrop_client/features/search/controllers/message_search.dart';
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

class _Member {
  _Member(this.groups, this.token);

  final ChannelGroups groups;
  final String token;
}

void main() {
  late Directory dir;
  late UsersApi users;
  late ChannelsApi channels;
  late TextMessagesApi messages;
  late E2eeApi api;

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
  });
  setUp(() => dir = Directory.systemTemp.createTempSync('raindrop_missed'));
  tearDown(() => dir.deleteSync(recursive: true));

  Future<_Member> member(String name) async {
    final account = await users.register(
      userId: _uuid.v4(),
      username: '$name${DateTime.now().microsecondsSinceEpoch}',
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
      history: (channelId, {before}) => messages.history(
        account.token,
        channelId: channelId,
        before: before,
        limit: 10,
      ),
      updates: (channelId, {before}) => messages.updates(
        account.token,
        channelId: channelId,
        before: before,
        limit: 3,
      ),
    );
    await groups.topUpKeyPackages();
    return _Member(groups, account.token);
  }

  Future<T> post<T>(
    _Member from,
    String channelId,
    MessagePayload payload,
    Future<T> Function(Uint8List ciphertext) send,
    (String, DateTime) Function(T stored) named,
  ) async {
    final ciphertext = await from.groups.encrypt(channelId, payload.encode());
    final stored = await send(ciphertext);
    final (id, sentAt) = named(stored);
    await from.groups.rememberSent(
      channelId: channelId,
      messageId: id,
      sentAt: sentAt,
      ciphertext: ciphertext,
    );
    return stored;
  }

  Future<ChannelMessage> say(_Member from, String channelId, String text) =>
      post(
        from,
        channelId,
        MessagePayload.text(text, clientMessageId: _uuid.v4()),
        (c) => messages.sendEncrypted(
          from.token,
          channelId: channelId,
          message: c,
        ),
        (m) => (m.messageId, m.sentAtUtc),
      );

  Future<MessageUpdate> update(
    _Member from,
    ChannelMessage message,
    MessagePayload payload,
  ) => post(
    from,
    message.channelId,
    payload,
    (c) => messages.sendUpdate(
      from.token,
      messageId: message.messageId,
      update: c,
    ),
    (u) => (u.updateId, u.sentAtUtc),
  );

  Future<MessageUpdate> react(_Member from, ChannelMessage to, String emoji) =>
      update(
        from,
        to,
        MessagePayload.reaction(to.messageId, emoji, clientMessageId: 'c'),
      );

  Future<String?> text(_Member reader, ChannelMessage m) async {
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

  /// What [reader] makes of the updates to [m]: the body of each.
  Future<List<String?>> updatesOf(_Member reader, ChannelMessage m) async => [
    for (final u in m.updates)
      await () async {
        final bytes = await reader.groups.decrypt(
          channelId: u.channelId,
          messageId: u.updateId,
          sentAt: u.sentAtUtc,
          ciphertext: u.ciphertext,
          epoch: u.epoch,
          authorId: u.authorId,
          senderDeviceId: u.senderDeviceId,
        );
        final payload = bytes == null ? null : MessagePayload.tryDecode(bytes);
        return payload == null ? null : ChatUpdate.tryOpen(u, payload)?.body;
      }(),
  ];

  Future<List<ChannelMessage>> history(_Member reader, String channelId) async {
    final page = await messages.history(reader.token, channelId: channelId);
    await reader.groups.ensureJoined(channelId);
    return page.messages;
  }

  Future<(_Member, _Member, String)> pair() async {
    final alice = await member('alice');
    final bob = await member('bob');
    final channelId = (await channels.create(
      alice.token,
      name: 'updates${DateTime.now().microsecondsSinceEpoch}',
    )).channelId;
    await say(alice, channelId, 'first');
    await bob.groups.onConnected();
    await history(bob, channelId);
    return (alice, bob, channelId);
  }

  test(
    'edits and reactions reach everyone, with their message',
    () async {
      final info = await users.serverInfo();
      expect(info.capabilities, contains(messageUpdatesCapability));

      final (alice, bob, channelId) = await pair();
      final message = await say(alice, channelId, 'helo');
      await update(
        alice,
        message,
        MessagePayload.edit(message.messageId, 'hello', clientMessageId: 'c'),
      );
      final thumb = await react(bob, message, '👍');

      for (final reader in [alice, bob]) {
        final page = await history(reader, channelId);
        expect(page, hasLength(2), reason: 'updates are not messages');
        expect(await text(reader, page.last), 'helo');
        expect(await updatesOf(reader, page.last), ['hello', '👍']);
      }

      // Taken back, once or twice.
      await messages.deleteUpdate(bob.token, updateId: thumb.updateId);
      await messages.deleteUpdate(bob.token, updateId: thumb.updateId);
      expect(await updatesOf(bob, (await history(bob, channelId)).last), [
        'hello',
      ]);

      // Deleting the message leaves nothing of it.
      await messages.delete(alice.token, messageId: message.messageId);
      expect((await history(bob, channelId)).last.updates, isEmpty);
    },
    skip: _skip,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'what was read is found, and an edited-away or deleted word is not',
    () async {
      final (alice, bob, channelId) = await pair();
      final meeting = await say(alice, channelId, 'the secret Meeting');
      final lunch = await say(alice, channelId, 'plans for lunch');
      await update(
        alice,
        lunch,
        MessagePayload.edit(
          lunch.messageId,
          'plans for dinner',
          clientMessageId: 'c',
        ),
      );
      for (final m in await history(bob, channelId)) {
        await text(bob, m);
        await updatesOf(bob, m);
      }

      final search = MessageSearch(bob.groups.engine);
      Future<List<String>> found(String query) async => [
        for (final hit in await search.search(query, channelIds: [channelId]))
          hit.messageId,
      ];
      expect(await found('meeting'), [meeting.messageId]);
      expect(await found('din'), [lunch.messageId]);
      expect(await found('lunch'), isEmpty);
      expect(
        (await search.search('dinner', channelIds: [_uuid.v4()])),
        isEmpty,
      );

      await messages.delete(alice.token, messageId: meeting.messageId);
      await bob.groups.forget(channelId, {meeting.messageId: DateTime.now()});
      expect(await found('meeting'), isEmpty);
    },
    skip: _skip,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'an update the server moves to another message is ignored',
    () async {
      final (alice, bob, channelId) = await pair();
      final promise = await say(alice, channelId, 'I will');
      final other = await say(alice, channelId, 'lunch?');
      // Alice edits one message; the ciphertext is attached to another.
      await post(
        alice,
        channelId,
        MessagePayload.edit(other.messageId, 'no', clientMessageId: 'c'),
        (c) => messages.sendUpdate(
          alice.token,
          messageId: promise.messageId,
          update: c,
        ),
        (u) => (u.updateId, u.sentAtUtc),
      );
      final page = await history(bob, channelId);
      final moved = page.firstWhere((m) => m.messageId == promise.messageId);
      expect(moved.updates, hasLength(1));
      expect(await updatesOf(bob, moved), [null]);
    },
    skip: _skip,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'what happened to old messages while away is read with the new ones',
    () async {
      final (alice, bob, channelId) = await pair();
      final old = (await history(bob, channelId)).first;

      // Bob is away: reactions to a message he has long read, among new ones
      // and across group changes.
      final emoji = ['👍', '🎉', '❤️', '😂', '😮', '😢', '🔥', '✅'];
      for (final (i, e) in emoji.indexed) {
        await react(alice, old, e);
        await say(alice, channelId, 'new $i');
        if (i.isOdd) await alice.groups.rotate(channelId);
      }

      final page = await history(bob, channelId);
      for (final m in page.reversed) {
        expect(await text(bob, m), isNotNull);
      }
      expect(await updatesOf(bob, page.first), emoji);
    },
    skip: _skip,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'a mention arrives inside the encryption, and typing outside it',
    () async {
      final info = await users.serverInfo();
      expect(info.capabilities, contains(typingCapability));

      final (alice, bob, channelId) = await pair();
      final sent = await post(
        alice,
        channelId,
        MessagePayload.text(
          'hi @bob',
          clientMessageId: _uuid.v4(),
          mentions: const [MessageMention(userId: 'bob', start: 3, length: 4)],
        ),
        (c) => messages.sendEncrypted(
          alice.token,
          channelId: channelId,
          message: c,
        ),
        (m) => (m.messageId, m.sentAtUtc),
      );
      await bob.groups.ensureJoined(channelId);
      final bytes = await bob.groups.decrypt(
        channelId: channelId,
        messageId: sent.messageId,
        sentAt: sent.sentAtUtc,
        ciphertext: sent.ciphertext!,
        epoch: sent.epoch!,
        authorId: sent.authorId,
        senderDeviceId: sent.senderDeviceId,
      );
      expect(MessagePayload.tryDecode(bytes!)!.mentions.single.userId, 'bob');

      await messages.notifyTyping(alice.token, channelId: channelId);
      await expectLater(
        messages.notifyTyping(bob.token, channelId: _uuid.v4()),
        throwsA(
          isA<ApiException>().having(
            (e) => e.code,
            'code',
            'channel_not_found',
          ),
        ),
      );
    },
    skip: _skip,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'an edit is reported with the signature of the device that made it',
    () async {
      final (alice, bob, channelId) = await pair();
      final message = await say(alice, channelId, 'nice words');
      final unsigned = MessagePayload.edit(
        message.messageId,
        'not so nice wörds',
        clientMessageId: _uuid.v4(),
      );
      final signed = unsigned.withAttestation(
        await alice.groups.engine.signMessageAttestation(
          unsigned.attestationBytes(channelId),
        ),
      );
      final edit = await update(alice, message, signed);

      Future<void> report(String body, {String? updateId}) => messages.report(
        bob.token,
        messageId: message.messageId,
        updateId: updateId,
        body: body,
        clientMessageId: signed.clientMessageId,
        clientSentAt: signed.sentAt,
        type: signed.type,
        attestation: signed.attestation!,
      );
      await report(signed.body, updateId: edit.updateId);
      await expectLater(
        report('other words', updateId: edit.updateId),
        throwsA(
          isA<ApiException>().having(
            (e) => e.code,
            'code',
            'invalid_attestation',
          ),
        ),
      );
    },
    skip: _skip,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
