// What the open chat does when another of the person's devices hands over
// messages: what could not be read is looked up again in place, without a read
// from the server, so nothing else in the chat moves.
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/core/crypto/crypto_engine.dart';
import 'package:raindrop_client/core/crypto/message_payload.dart';
import 'package:raindrop_client/core/models/server_profile.dart';
import 'package:raindrop_client/core/network/raindrop_channel.dart';
import 'package:raindrop_client/core/network/text_messages_api.dart';
import 'package:raindrop_client/core/network/users_api.dart';
import 'package:raindrop_client/features/chat/controllers/chat_controller.dart';
import 'package:raindrop_client/features/chat/models/message.dart';
import 'package:raindrop_client/features/members/controllers/profiles.dart';
import 'package:raindrop_client/features/security/controllers/channel_groups.dart';
import 'package:raindrop_client/features/servers/controllers/server_events.dart';
import 'package:raindrop_client/features/servers/controllers/session_controller.dart';

const _serverId = 's1';
const _channel = 'c1';
const _scope = (serverId: _serverId, channelId: _channel);

final _me = UserProfile(
  userId: 'me',
  username: 'alice',
  state: 'active',
  createdAtUtc: DateTime.utc(2026),
);

DateTime _at(int n) => DateTime.utc(2026, 1, 1, 0, n);

class _Channel extends Fake implements RaindropChannel {}

/// A server holding [all], oldest first, that counts how often it is asked.
class _Messages extends Fake implements TextMessagesApi {
  final all = <ChannelMessage>[];
  int reads = 0;
  Completer<void>? sendGate;

  @override
  Future<MessageHistoryPage> history(
    String token, {
    required String channelId,
    String? before,
    String? after,
    String? aroundMessageId,
    int? limit,
  }) async {
    reads++;
    final end = before == null ? all.length : int.parse(before);
    final start = end - limit! < 0 ? 0 : end - limit;
    return MessageHistoryPage(
      channelId: channelId,
      messages: all.sublist(start, end),
      nextCursor: start == 0 ? null : '$start',
    );
  }

  @override
  Future<ChannelMessage> sendEncrypted(
    String token, {
    required String channelId,
    required Uint8List message,
    List<String> attachmentIds = const [],
  }) async {
    await sendGate?.future;
    final stored = _message('sent', 99, message);
    all.add(stored);
    return stored;
  }
}

ChannelMessage _message(String id, int n, [Uint8List? ciphertext]) =>
    ChannelMessage(
      messageId: id,
      channelId: _channel,
      authorId: 'bob',
      content: null,
      sentAtUtc: _at(n),
      deleted: false,
      ciphertext: ciphertext ?? Uint8List.fromList([n]),
      epoch: 1,
      senderDeviceId: 'b1',
    );

class _Engine extends Fake implements CryptoEngine {
  @override
  Future<Uint8List> signMessageAttestation(Uint8List canonical) async =>
      Uint8List(64);
}

/// Reads only the messages in [readable], as a device does once another of its
/// devices has handed them over.
class _Groups extends Fake implements ChannelGroups {
  final readable = <String>{};
  int lookups = 0;
  int running = 0;
  int mostAtOnce = 0;
  Completer<void>? gate;

  @override
  final engine = _Engine();

  @override
  Future<void> ensureJoined(String channelId) async {}

  @override
  Future<void> forget(String channelId, Map<String, DateTime?> deleted) async {}

  @override
  Future<Uint8List> encrypt(String channelId, Uint8List payload) async =>
      payload;

  @override
  Future<void> rememberSent({
    required String channelId,
    required String messageId,
    required DateTime sentAt,
    required Uint8List ciphertext,
    DateTime? expiresAt,
  }) async {}

  @override
  void abandon(Uint8List ciphertext) {}

  @override
  Future<OpenedMessage> decryptOrHeld({
    required String channelId,
    required String messageId,
    required DateTime sentAt,
    required Uint8List ciphertext,
    required int epoch,
    required String authorId,
    required String? senderDeviceId,
    DateTime? expiresAt,
  }) async {
    lookups++;
    running++;
    if (running > mostAtOnce) mostAtOnce = running;
    await gate?.future;
    running--;
    if (messageId == 'sent') {
      return _opened(ciphertext);
    }
    return _opened(
      readable.contains(messageId)
          ? MessagePayload.text(
              'text of $messageId',
              clientMessageId: messageId,
            ).encode()
          : null,
    );
  }

  OpenedMessage _opened(Uint8List? payload) => (
    payload: payload,
    held: false,
    wrongAuthor: false,
    unproven: false,
    senderCertificate: null,
  );
}

class _Sessions extends ServerSessionController {
  _Sessions(this.session);

  final ServerSession session;

  @override
  Future<ServerSession?> build(String serverId) async => session;
}

class _Session extends ServerSession {
  _Session(this.messages)
    : super(
        profile: const ServerProfile(
          id: _serverId,
          host: 'home.example',
          port: 5001,
          displayName: 'Home',
        ),
        client: _Channel(),
        token: 't',
        currentUser: _me,
      );

  final _Messages messages;

  @override
  TextMessagesApi get textMessagesApi => messages;
}

void main() {
  late _Messages server;
  late _Groups groups;
  late ProviderContainer container;

  Future<ChatController> open() async {
    container = ProviderContainer(
      overrides: [
        serverSessionProvider.overrideWith(() => _Sessions(_Session(server))),
        channelGroupsProvider.overrideWith((ref, _) async => groups),
        serverEventsProvider.overrideWith((ref, _) => null),
        profilesSupportedProvider.overrideWith((ref, _) => false),
      ],
    );
    addTearDown(container.dispose);
    container.listen(chatProvider(_scope), (_, _) {});
    await container.read(chatProvider(_scope).future);
    return container.read(chatProvider(_scope).notifier);
  }

  ChatTimeline timeline() => container.read(chatProvider(_scope)).requireValue;

  ChatMessage shown(String id) =>
      timeline().messages.firstWhere((m) => m.id == id);

  setUp(() {
    server = _Messages();
    groups = _Groups();
  });

  test('a message that could not be read shows its text, with no read from '
      'the server', () async {
    server.all.addAll([_message('m1', 1), _message('m2', 2)]);
    groups.readable.add('m1');
    final chat = await open();
    expect(shown('m2').security, MessageSecurity.undecryptable);
    final reads = server.reads;

    groups.readable.add('m2');
    chat.historyArrived();
    await pumpEventQueue();

    expect(shown('m2').content, 'text of m2');
    expect(shown('m2').security, MessageSecurity.encrypted);
    expect(shown('m1').content, 'text of m1');
    expect(server.reads, reads);
  });

  test('a message being sent stays through it and is confirmed', () async {
    server.all.add(_message('m1', 1));
    final chat = await open();
    server.sendGate = Completer();
    final sending = chat.send('hello');
    await pumpEventQueue();
    expect(timeline().pending, hasLength(1));

    groups.readable.add('m1');
    chat.historyArrived();
    await pumpEventQueue();
    expect(shown('m1').content, 'text of m1');
    expect(timeline().pending, hasLength(1));

    server.sendGate!.complete();
    await sending;
    expect(timeline().pending, isEmpty);
    expect(timeline().messages.map((m) => m.id), ['m1', 'sent']);
  });

  test('older pages that were loaded stay', () async {
    for (var i = 0; i < 60; i++) {
      server.all.add(_message('m$i', i));
    }
    final chat = await open();
    await chat.loadOlder();
    expect(timeline().messages, hasLength(60));
    expect(timeline().hasOlder, isFalse);
    final reads = server.reads;

    groups.readable.add('m0');
    chat.historyArrived();
    await pumpEventQueue();

    expect(timeline().messages, hasLength(60));
    expect(shown('m0').content, 'text of m0');
    expect(server.reads, reads);
  });

  test('calls in a row run one at a time, and once more afterwards', () async {
    server.all.add(_message('m1', 1));
    final chat = await open();
    final before = groups.lookups;
    groups.gate = Completer();
    groups.readable.add('m1');

    chat
      ..historyArrived()
      ..historyArrived()
      ..historyArrived();
    await pumpEventQueue();
    expect(groups.lookups - before, 1);

    groups.gate!.complete();
    await pumpEventQueue();
    expect(groups.mostAtOnce, 1);
    // The first run, and one more for the two that came while it ran; the
    // message was read by then, so the extra run may have nothing to look up.
    expect(groups.lookups - before, lessThanOrEqualTo(2));
    expect(shown('m1').content, 'text of m1');
  });
}
