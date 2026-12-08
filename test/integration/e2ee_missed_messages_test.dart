// Messages that arrive while a device is not looking at their channel: every
// one must still be readable when it does look, against a real RaindropServer
// and the real Rust core. Same setup as e2ee_messages_test.dart.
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
    );
    await groups.topUpKeyPackages();
    return _Member(groups, account.token);
  }

  Future<void> send(_Member from, String channelId, String text) async {
    final payload = MessagePayload.text(
      text,
      clientMessageId: _uuid.v4(),
    ).encode();
    final ciphertext = await from.groups.encrypt(channelId, payload);
    // The server limits how fast one member may post.
    ChannelMessage? stored;
    while (stored == null) {
      try {
        stored = await messages.sendEncrypted(
          from.token,
          channelId: channelId,
          message: ciphertext,
        );
      } on ApiException catch (e) {
        if (e.code != 'rate_limited') rethrow;
        await Future<void>.delayed(const Duration(seconds: 1));
      }
    }
    await from.groups.rememberSent(
      channelId: channelId,
      messageId: stored.messageId,
      sentAt: stored.sentAtUtc,
      ciphertext: ciphertext,
    );
  }

  Future<String?> open(_Member reader, ChannelMessage m) async {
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

  /// Opens the channel as the chat pane does: the newest page, joining the
  /// group, and then "Load earlier messages" to the beginning. Oldest first.
  Future<List<String?>> readAll(_Member reader, String channelId) async {
    final texts = <String?>[];
    String? cursor;
    var first = true;
    do {
      final page = await messages.history(
        reader.token,
        channelId: channelId,
        before: cursor,
        limit: 10,
      );
      if (first) await reader.groups.ensureJoined(channelId);
      first = false;
      texts.insertAll(0, [
        for (final m in page.messages) await open(reader, m),
      ]);
      cursor = page.nextCursor;
    } while (cursor != null);
    return texts;
  }

  Future<(_Member, _Member, String)> pair() async {
    final alice = await member('alice');
    final bob = await member('bob');
    final channelId = (await channels.create(
      alice.token,
      name: 'missed${DateTime.now().microsecondsSinceEpoch}',
    )).channelId;
    await send(alice, channelId, 'first');
    await bob.groups.onConnected();
    expect(await readAll(bob, channelId), ['first']);
    return (alice, bob, channelId);
  }

  test(
    'more than a page of unread messages, read newest page first',
    () async {
      final (alice, bob, channelId) = await pair();
      final texts = [for (var i = 0; i < 35; i++) 'unread $i'];
      for (final text in texts) {
        await send(alice, channelId, text);
      }
      expect(await readAll(bob, channelId), ['first', ...texts]);
    },
    skip: _skip,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'messages sent across several group changes while away',
    () async {
      final (alice, bob, channelId) = await pair();
      final texts = <String>[];
      for (var i = 0; i < 5; i++) {
        texts.add('epoch $i');
        await send(alice, channelId, texts.last);
        await alice.groups.rotate(channelId);
      }
      expect(await readAll(bob, channelId), ['first', ...texts]);
    },
    skip: _skip,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
