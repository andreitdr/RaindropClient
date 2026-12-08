// How ChannelGroups reads a channel's messages: in the order they were sent,
// whether or not the channel is open; only from the author the encryption
// proves; and not at all once deleted. Against a fake engine that, like MLS,
// loses what it passes over.
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/core/crypto/crypto_engine.dart';
import 'package:raindrop_client/core/network/api_exception.dart';
import 'package:raindrop_client/core/network/e2ee_api.dart';
import 'package:raindrop_client/core/network/event_stream.dart';
import 'package:raindrop_client/core/network/grpc/protocol.dart' as pb;
import 'package:raindrop_client/core/network/text_messages_api.dart';
import 'package:raindrop_client/features/security/controllers/channel_groups.dart';

import 'package:fixnum/fixnum.dart';

const _channel = '6f1c2d3e-4a5b-4c6d-8e7f-001122334455';

/// The ciphertext of message [n]: one byte naming it.
Uint8List _cipher(int n) => Uint8List.fromList([n]);

/// Decrypts anything, once: in the order it is asked, with bob as the sender,
/// and (like MLS) nothing older than the newest it has read or than two epochs.
class _Engine implements CryptoEngine {
  int current = 5;
  final epochOf = <int, int>{};
  final cache = <String, DecryptedMessage>{};
  final order = <int>[];
  final forgotten = <String>[];

  @override
  Future<bool> hasGroup(Uint8List groupId) async => true;

  @override
  Future<int> epoch(Uint8List groupId) async => current;

  @override
  Future<GroupEvent> process(Uint8List message) async {
    current++;
    return GroupMembershipChanged(
      groupIdForChannel(_channel),
      current,
      added: const [],
      removed: const [],
      removedSelf: false,
    );
  }

  @override
  Future<DecryptedMessage?> receiveMessage({
    required String messageId,
    required DateTime sentAt,
    required Uint8List message,
  }) async {
    final held = cache[messageId];
    if (held != null) return held;
    final n = message.single;
    final epoch = epochOf[n] ?? 5;
    if ((order.isNotEmpty && n < order.last) ||
        epoch > current ||
        epoch < current - 2) {
      throw const CryptoException(CryptoErrorKind.other, 'key gone');
    }
    order.add(n);
    return cache[messageId] = DecryptedMessage(
      groupId: groupIdForChannel(_channel),
      messageId: messageId,
      senderUserId: 'bob',
      senderDeviceId: 'b1',
      epoch: epoch,
      sentAt: sentAt,
      payload: Uint8List.fromList([100 + n]),
    );
  }

  @override
  Future<List<DecryptedMessage>> cachedMessages(
    Uint8List groupId, {
    DateTime? before,
    int limit = 50,
  }) async =>
      (cache.values.toList()..sort((a, b) => b.sentAt.compareTo(a.sentAt)))
          .take(limit)
          .toList();

  @override
  Future<void> forgetMessage(Uint8List groupId, String messageId) async {
    forgotten.add(messageId);
    cache.remove(messageId);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

/// The delivery service: the group has reached [epoch], one commit for each.
class _Api implements E2eeApi {
  int epoch = 5;

  @override
  Future<GroupSync> syncGroup(
    String token,
    String channelId,
    int fromEpoch, {
    int generation = 0,
  }) async => GroupSync(
    epoch: epoch,
    commits: [
      for (var e = fromEpoch; e < epoch; e++) (epoch: e, message: _cipher(0)),
    ],
    resyncRequired: false,
  );

  @override
  Future<List<PendingWelcome>> welcomes(String token) async => const [];

  @override
  Future<int> keyPackageCount(String token) async => 50;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

void main() {
  late _Engine engine;
  late _Api api;
  late List<int> sent;
  late int pagesRead;
  ApiException? historyError;

  DateTime at(int n) => DateTime.utc(2026, 1, 1, 0, 0, n);

  ChannelMessage stored(int n) => ChannelMessage(
    messageId: 'm$n',
    channelId: _channel,
    authorId: 'bob',
    content: null,
    sentAtUtc: at(n),
    deleted: false,
    ciphertext: _cipher(n),
    epoch: engine.epochOf[n] ?? 5,
    senderDeviceId: 'b1',
  );

  /// Pages of three, newest page first, as the server serves them.
  Future<MessageHistoryPage> history(String channelId, {String? before}) async {
    if (historyError case final error?) throw error;
    pagesRead++;
    final end = before == null ? sent.length : int.parse(before);
    final start = end - 3 < 0 ? 0 : end - 3;
    return MessageHistoryPage(
      channelId: channelId,
      messages: [for (final n in sent.sublist(start, end)) stored(n)],
      nextCursor: start == 0 ? null : '$start',
    );
  }

  ChannelGroups groups() => ChannelGroups(
    engine: engine,
    api: api,
    token: 'token',
    self: const DeviceRef(userId: 'alice', deviceId: 'a1'),
    history: history,
  );

  Future<OpenedMessage> open(
    ChannelGroups groups,
    int n, {
    String author = 'bob',
  }) => groups.decryptOrHeld(
    channelId: _channel,
    messageId: 'm$n',
    sentAt: at(n),
    ciphertext: _cipher(n),
    epoch: engine.epochOf[n] ?? 5,
    authorId: author,
    senderDeviceId: 'b1',
  );

  final ready = ServerEvent(pb.ServerEvent(ready: pb.ReadyEvent()));

  ServerEvent created(int n) => ServerEvent(
    pb.ServerEvent(
      messageCreated: pb.ChannelMessage(
        messageId: 'm$n',
        channelId: _channel,
        authorId: 'bob',
        ciphertext: _cipher(n),
        epoch: Int64(5),
        senderDeviceId: 'b1',
      ),
    ),
  );

  setUp(() {
    engine = _Engine();
    api = _Api();
    sent = [];
    pagesRead = 0;
    historyError = null;
  });

  group('messages are read in the order they were sent:', () {
    test('opening the newest reads every unread one before it', () async {
      sent = [1, 2, 3, 4, 5, 6, 7];
      final g = groups();

      expect((await open(g, 7)).payload, [107]);
      expect(engine.order, [1, 2, 3, 4, 5, 6, 7]);
      expect((await open(g, 1)).payload, [101]);
    });

    test('looks back only as far as the last message read', () async {
      sent = [1, 2, 3, 4, 5, 6, 7];
      await open(groups(), 7);
      sent = [...sent, 8, 9];
      pagesRead = 0;

      // A restart: nothing in memory, everything in the cache.
      expect((await open(groups(), 9)).payload, [109]);
      expect(engine.order.last, 9);
      expect(pagesRead, 1);
    });

    test('each before the commit that would lose its key', () async {
      sent = [1, 2, 3, 4, 5];
      engine.epochOf.addAll({1: 5, 2: 6, 3: 7, 4: 8, 5: 9});
      api.epoch = 9;
      final g = groups();

      await g.ensureJoined(_channel);
      expect(engine.order, [1, 2, 3, 4, 5]);
      expect((await open(g, 1)).payload, [101]);
    });

    test('again after the stream reconnects', () async {
      sent = [1];
      final g = groups();
      await open(g, 1);
      sent = [1, 2, 3, 4, 5, 6];

      g.onEvent(ready);
      await open(g, 6);
      expect(engine.order, [1, 2, 3, 4, 5, 6]);
    });

    test('as they arrive, in a channel nobody opened', () async {
      sent = [1];
      final g = groups();
      await open(g, 1);
      pagesRead = 0;

      g.onEvent(created(2));
      g.onEvent(created(3));
      await pumpEventQueue();
      expect(engine.order, [1, 2, 3]);
      expect(
        pagesRead,
        0,
        reason: 'the stream brings them; nothing to look up',
      );
    });

    test('and not at all while the unread ones cannot be fetched', () async {
      sent = [1, 2, 3];
      historyError = const ApiException(0, 'network_error', 'offline');
      final g = groups();

      await expectLater(open(g, 3), throwsA(isA<ApiException>()));
      expect(engine.order, isEmpty);

      historyError = null;
      expect((await open(g, 3)).payload, [103]);
      expect(engine.order, [1, 2, 3]);
    });

    test('a channel that has no history to read is still followed', () async {
      historyError = const ApiException(0, 'wrong_channel_type', 'voice');
      api.epoch = 7;

      await groups().ensureJoined(_channel);
      expect(engine.current, 7);
    });
  });

  group('the author', () {
    test('is who the encryption says sent it', () async {
      sent = [1];
      final opened = await open(groups(), 1);
      expect(opened.payload, [101]);
      expect(opened.wrongAuthor, isFalse);
    });

    test('named wrongly by the server hides the message', () async {
      sent = [1];
      final opened = await open(groups(), 1, author: 'carol');
      expect(opened.payload, isNull);
      expect(opened.wrongAuthor, isTrue);
      expect(opened.held, isFalse);
    });

    test('is compared whatever the case of the id', () async {
      sent = [1];
      expect((await open(groups(), 1, author: 'BOB')).payload, [101]);
    });
  });

  group('a deleted message', () {
    test('is erased from the device when the deletion arrives', () async {
      sent = [1];
      final g = groups();
      await open(g, 1);

      g.onEvent(
        ServerEvent(
          pb.ServerEvent(
            messageDeleted: pb.ChannelMessage(
              messageId: 'm1',
              channelId: _channel,
              authorId: 'bob',
              deleted: true,
            ),
          ),
        ),
      );
      await pumpEventQueue();
      expect(engine.forgotten, ['m1']);
      expect(engine.cache, isEmpty);
    });

    test('is erased when it is found deleted in the history', () async {
      sent = [1];
      final g = groups();
      await open(g, 1);

      await g.forget(_channel, 'm1');
      expect(engine.cache, isEmpty);
    });
  });
}
