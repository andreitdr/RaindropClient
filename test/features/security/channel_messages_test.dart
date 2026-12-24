// How ChannelGroups reads a channel's messages: in the order they were sent,
// whether or not the channel is open; only from the author the encryption
// proves; and not at all once deleted. Against a fake engine that, like MLS,
// loses what it passes over.
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/core/crypto/crypto_engine.dart';
import 'package:raindrop_client/core/crypto/message_payload.dart';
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

  /// What message [n] says, when not the one byte `100 + n`.
  final payloads = <int, Uint8List>{};

  /// The profile keys kept, by member.
  final profileKeys = <String, Uint8List>{};

  /// Messages another of the person's devices handed over, by id.
  final synced = <String>{};

  @override
  Future<DateTime?> lastReceived(Uint8List groupId) async {
    final read = [
      for (final message in cache.values)
        if (!synced.contains(message.messageId)) message.sentAt,
    ]..sort();
    return read.lastOrNull;
  }

  /// When each cached message disappears, by id.
  final expiries = <String, DateTime>{};

  @override
  Future<void> setMessageExpiry(
    Uint8List groupId,
    String messageId,
    DateTime expiresAt,
  ) async => expiries[messageId] = expiresAt;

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
      payload: payloads[n] ?? Uint8List.fromList([100 + n]),
      senderCertificate: Uint8List.fromList([7]),
    );
  }

  /// Attestations are checked by the real engine's test: here a good one starts
  /// with a 1.
  @override
  Future<bool> verifyMessageAttestation({
    required Uint8List certificate,
    required Uint8List canonical,
    required Uint8List signature,
    required bool withFiles,
  }) async => signature.first == 1;

  @override
  Future<bool> rememberProfileKey(String userId, Uint8List key) async {
    final isNew = !listEquals(profileKeys[userId], key);
    profileKeys[userId] = key;
    return isNew;
  }

  @override
  Future<List<DecryptedMessage>> cachedMessages(
    Uint8List groupId, {
    DateTime? before,
    int limit = 50,
  }) async =>
      (cache.values
              .where((m) => before == null || m.sentAt.isBefore(before))
              .toList()
            ..sort((a, b) => b.sentAt.compareTo(a.sentAt)))
          .take(limit)
          .toList();

  @override
  Future<void> forgetMessage(Uint8List groupId, String messageId) async {
    forgotten.add(messageId);
    cache.remove(messageId);
  }

  @override
  Future<List<int>> retiredMembers(Uint8List groupId) async => const [];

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
  late List<int> updated;
  late int pagesRead;
  ApiException? historyError;

  // Minutes apart, so that one is clearly sent before the next.
  DateTime at(int n) => DateTime.utc(2026, 1, 1, 0, 2 * n);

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

  MessageUpdate update(int n) => MessageUpdate(
    updateId: 'm$n',
    messageId: 'target',
    channelId: _channel,
    authorId: 'bob',
    sentAtUtc: at(n),
    ciphertext: _cipher(n),
    epoch: engine.epochOf[n] ?? 5,
    senderDeviceId: 'b1',
  );

  /// The channel's edits and reactions, which use up bob's keys like his
  /// messages do, all on one page.
  Future<MessageUpdatesPage> updatesOf(
    String channelId, {
    String? before,
  }) async => MessageUpdatesPage(updates: [for (final n in updated) update(n)]);

  ChannelGroups groups() => ChannelGroups(
    engine: engine,
    api: api,
    token: 'token',
    self: const DeviceRef(userId: 'alice', deviceId: 'a1'),
    history: history,
    updates: updatesOf,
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
    updated = [];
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
      sent = [...sent, 8];
      pagesRead = 0;

      // A restart: nothing in memory, everything in the cache.
      expect((await open(groups(), 8)).payload, [108]);
      expect(engine.order.last, 8);
      expect(pagesRead, 1);
    });

    test('also when another device handed over a newer one', () async {
      sent = [1, 2, 3, 4, 5, 6];
      await open(groups(), 2);
      // The phone gave this device 5; nobody has read 3 and 4 here.
      engine.cache['m5'] = DecryptedMessage(
        groupId: groupIdForChannel(_channel),
        messageId: 'm5',
        senderUserId: 'bob',
        senderDeviceId: 'b1',
        epoch: 5,
        sentAt: at(5),
        payload: Uint8List.fromList([105]),
      );
      engine.synced.add('m5');

      expect((await open(groups(), 6)).payload, [106]);
      expect((await open(groups(), 3)).payload, [103]);
      expect((await open(groups(), 4)).payload, [104]);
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

    test('edits and reactions among the messages', () async {
      sent = [1, 3, 5];
      updated = [2, 4, 6];
      final g = groups();

      expect((await open(g, 5)).payload, [105]);
      expect(engine.order, [1, 2, 3, 4, 5, 6]);
      expect((await open(g, 2)).payload, [102]);
    });

    test('edits and reactions as they arrive', () async {
      sent = [1];
      final g = groups();
      await open(g, 1);

      g.onEvent(
        ServerEvent(
          pb.ServerEvent(
            messageUpdated: pb.MessageUpdate(
              updateId: 'm2',
              messageId: 'm1',
              channelId: _channel,
              authorId: 'bob',
              ciphertext: _cipher(2),
              epoch: Int64(5),
              senderDeviceId: 'b1',
            ),
          ),
        ),
      );
      await pumpEventQueue();
      expect(engine.order, [1, 2]);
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

    test('is compared exactly, as identity keys are pinned', () async {
      sent = [1];
      final opened = await open(groups(), 1, author: 'BOB');
      expect(opened.payload, isNull);
      expect(opened.wrongAuthor, isTrue);
    });
  });

  group('a message that could not be reported', () {
    Uint8List payload(int? attested) {
      final plain = MessagePayload.text('hi', clientMessageId: 'c');
      return (attested == null
              ? plain
              : plain.withAttestation(Uint8List(64)..[0] = attested))
          .encode();
    }

    test('is hidden, and one that could is not', () async {
      sent = [1, 2, 3];
      engine.payloads
        ..[1] = payload(1)
        ..[2] = payload(2)
        ..[3] = payload(null);
      final g = groups();

      final proven = await open(g, 1);
      expect(proven.payload, engine.payloads[1]);
      expect(proven.senderCertificate, [7]);
      expect(proven.unproven, isFalse);
      for (final n in [2, 3]) {
        final opened = await open(g, n);
        expect(opened.payload, isNull);
        expect(opened.unproven, isTrue);
        expect(opened.wrongAuthor, isFalse);
      }
    });

    test('is one from another device than the server says', () async {
      sent = [1];
      engine.payloads[1] = payload(1);
      final opened = await groups().decryptOrHeld(
        channelId: _channel,
        messageId: 'm1',
        sentAt: at(1),
        ciphertext: _cipher(1),
        epoch: 5,
        authorId: 'bob',
        senderDeviceId: 'b2',
      );
      expect(opened.payload, isNull);
      expect(opened.unproven, isTrue);
    });
  });

  group('a disappearing message', () {
    test('has its time kept with the device\'s copy', () async {
      sent = [1, 2];
      final g = groups();
      final at = DateTime.utc(2026, 2, 1);
      await g.decryptOrHeld(
        channelId: _channel,
        messageId: 'm1',
        sentAt: at,
        ciphertext: _cipher(1),
        epoch: 5,
        authorId: 'bob',
        senderDeviceId: 'b1',
        expiresAt: at.add(const Duration(days: 1)),
      );
      await open(g, 2);
      expect(engine.expiries, {'m1': at.add(const Duration(days: 1))});
    });
  });

  group('a profile key', () {
    Uint8List message(String type, Uint8List? key) => MessagePayload(
      type: type,
      body: 'hi',
      clientMessageId: 'c',
      sentAt: DateTime.utc(2026),
      targetMessageId: type == MessagePayload.textType ? null : 'm0',
    ).withProfileKey(key).withAttestation(Uint8List(64)..[0] = 1).encode();

    final key = Uint8List.fromList(List.filled(32, 7));

    test('in a message is kept as its proven sender\'s, once', () async {
      sent = [1, 2];
      engine.payloads[1] = message(MessagePayload.textType, key);
      engine.payloads[2] = message(MessagePayload.textType, key);
      final g = groups();
      final learned = <String>[];
      final subscription = g.profileKeysLearned.listen(learned.add);

      await open(g, 1);
      await open(g, 2);
      await open(g, 1);
      await Future<void>.delayed(Duration.zero);

      expect(engine.profileKeys['bob'], key);
      expect(learned, ['bob']);
      await subscription.cancel();
    });

    test('is not kept from a message the server credits to another', () async {
      sent = [1];
      engine.payloads[1] = message(MessagePayload.textType, key);
      await open(groups(), 1, author: 'carol');
      expect(engine.profileKeys, isEmpty);
    });

    test('is not kept from a message that is not attested', () async {
      sent = [1];
      engine.payloads[1] = MessagePayload.text(
        'hi',
        clientMessageId: 'c',
      ).withProfileKey(key).encode();
      await open(groups(), 1);
      expect(engine.profileKeys, isEmpty);
    });

    test('is not taken from an update', () async {
      sent = [1];
      engine.payloads[1] = message(MessagePayload.reactionType, key);
      await open(groups(), 1);
      expect(engine.profileKeys, isEmpty);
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

    test('takes its edits with it, and nothing else', () async {
      void cached(int n, MessagePayload payload) =>
          engine.cache['m$n'] = DecryptedMessage(
            groupId: groupIdForChannel(_channel),
            messageId: 'm$n',
            senderUserId: 'bob',
            senderDeviceId: 'b1',
            epoch: 5,
            sentAt: at(n),
            payload: payload.encode(),
          );
      cached(1, MessagePayload.text('regret', clientMessageId: 'c'));
      cached(2, MessagePayload.edit('m1', 'more regret', clientMessageId: 'c'));
      cached(3, MessagePayload.reaction('m1', '👍', clientMessageId: 'c'));
      cached(4, MessagePayload.text('no', clientMessageId: 'c', replyTo: 'm1'));
      cached(5, MessagePayload.edit('m4', 'nope', clientMessageId: 'c'));

      await groups().forget(_channel, {'m1': at(1)});
      expect(engine.cache.keys, unorderedEquals(['m4', 'm5']));
    });

    test('an update taken back is erased', () async {
      sent = [1];
      updated = [2];
      final g = groups();
      await open(g, 1);
      expect(engine.cache.keys, contains('m2'));

      g.onEvent(
        ServerEvent(
          pb.ServerEvent(
            messageUpdateRemoved: pb.MessageUpdateRemovedEvent(
              channelId: _channel,
              messageId: 'm1',
              updateId: 'm2',
            ),
          ),
        ),
      );
      await pumpEventQueue();
      expect(engine.cache.keys, ['m1']);
    });

    test('is erased when it is found deleted in the history', () async {
      sent = [1];
      final g = groups();
      await open(g, 1);

      await g.forget(_channel, {'m1': at(1)});
      expect(engine.cache, isEmpty);
    });
  });
}
