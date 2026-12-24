import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/core/crypto/crypto_engine.dart';
import 'package:raindrop_client/core/crypto/message_payload.dart';
import 'package:raindrop_client/features/search/controllers/message_search.dart';
import 'package:raindrop_client/features/search/widgets/message_search_panel.dart';

class _Engine implements CryptoEngine {
  _Engine(this.waiting);

  final List<DecryptedMessage> waiting;
  final indexed = <SearchEntry>[];
  int reads = 0;

  @override
  Future<List<DecryptedMessage>> searchPending({int limit = 200}) async {
    reads++;
    return waiting.take(limit).toList();
  }

  @override
  Future<void> indexForSearch(List<SearchEntry> entries) async {
    indexed.addAll(entries);
    for (final entry in entries) {
      waiting.remove(entry.message);
    }
  }

  @override
  Future<List<SearchHit>> search(
    String query, {
    required List<String> channelIds,
    int limit = 50,
    int offset = 0,
  }) async {
    expect(waiting, isEmpty, reason: 'searched before everything was indexed');
    return const [];
  }

  /// How many times expired messages were cleared out before a search.
  int expiredRounds = 0;

  @override
  Future<int> forgetExpiredMessages(DateTime now) async {
    expiredRounds++;
    return 0;
  }

  @override
  Future<bool> verifyMessageAttestation({
    required Uint8List certificate,
    required Uint8List canonical,
    required Uint8List signature,
    required bool withFiles,
  }) async => signature.first == 1;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

DecryptedMessage message(Uint8List payload) => DecryptedMessage(
  groupId: Uint8List(16),
  messageId: 'm',
  senderUserId: 'u',
  senderDeviceId: 'd',
  epoch: 1,
  sentAt: DateTime.utc(2026),
  payload: payload,
  senderCertificate: Uint8List(1),
);

DecryptedMessage text(String body) =>
    message(MessagePayload.text(body, clientMessageId: 'c').encode());

void main() {
  test('a search first indexes everything that is waiting, once', () async {
    final engine = _Engine([for (var i = 0; i < 450; i++) text('$i')]);
    final search = MessageSearch(engine);
    await Future.wait([
      search.search('a', channelIds: const ['c']),
      search.search('b', channelIds: const ['c']),
    ]);
    expect(engine.indexed, hasLength(450));
    expect(engine.reads, 4);
    // What has disappeared is cleared out first, so it is never found.
    expect(engine.expiredRounds, 1);
  });

  test('a message the chat hides is not found', () async {
    DecryptedMessage signed(String body, int by) => message(
      MessagePayload.text(
        body,
        clientMessageId: 'c',
      ).withAttestation(Uint8List(64)..[0] = by).encode(),
    );
    final engine = _Engine([
      signed('proven', 1),
      signed('broken', 2),
      text('unsigned'),
    ]);
    await MessageSearch(engine).search('a', channelIds: const ['c']);
    expect(engine.indexed.map((e) => e.text), ['proven', null, null]);
  });

  test('a message is found by its text', () {
    final entry = searchEntryFor(text('hello'));
    expect((entry.text, entry.editOf), ('hello', null));
  });

  test('an edit counts for the message it is of', () {
    final entry = searchEntryFor(
      message(MessagePayload.edit('m1', 'new', clientMessageId: 'c').encode()),
    );
    expect((entry.text, entry.editOf), ('new', 'm1'));
  });

  test('there is nothing to find in a reaction or an unreadable message', () {
    for (final payload in [
      MessagePayload.reaction('m1', '👍', clientMessageId: 'c').encode(),
      Uint8List.fromList([9, 9, 9]),
      Uint8List(0),
    ]) {
      expect(searchEntryFor(message(payload)).text, isNull);
    }
  });

  test('the words that matched are bold and the markers are gone', () {
    final spans = snippetSpans('the \u0001quick\u0002 fox');
    expect(spans.map((s) => s.text), ['the ', 'quick', ' fox']);
    expect(spans.map((s) => s.style?.fontWeight), [
      null,
      FontWeight.bold,
      null,
    ]);
  });
}
