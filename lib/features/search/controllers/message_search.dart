import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/crypto/crypto_engine.dart';
import '../../../core/crypto/message_payload.dart';
import '../../../core/crypto/message_proof.dart';
import '../../security/controllers/device_setup_controller.dart';

/// Searches the messages this device has read on one server.
final messageSearchProvider = FutureProvider.family<MessageSearch, String>(
  (ref, serverId) async =>
      MessageSearch(await ref.watch(cryptoEngineProvider(serverId).future)),
);

/// The index is in the crypto core's encrypted store, which keeps a list of
/// the messages that are not in it yet. Only the app can read a message, so
/// before each search this reads those for it: nothing has to run in between.
class MessageSearch {
  MessageSearch(this._engine);

  final CryptoEngine _engine;
  Future<void>? _catchingUp;

  static const _batch = 200;

  /// The messages in [channelIds] with every word of [query], newest first.
  Future<List<SearchHit>> search(
    String query, {
    required List<String> channelIds,
    int limit = 50,
    int offset = 0,
  }) async {
    await catchUp();
    return _engine.search(
      query,
      channelIds: channelIds,
      limit: limit,
      offset: offset,
    );
  }

  /// Puts everything read since the last time in the index. Calls that overlap
  /// share one run.
  Future<void> catchUp() =>
      _catchingUp ??= _catchUp().whenComplete(() => _catchingUp = null);

  Future<void> _catchUp() async {
    // A message whose time is up is not there to find, even before the
    // janitor's next round.
    await _engine.forgetExpiredMessages(DateTime.now());
    while (true) {
      final pending = await _engine.searchPending(limit: _batch);
      if (pending.isEmpty) return;
      await _engine.indexForSearch(await Future.wait(pending.map(_entryFor)));
    }
  }

  /// Nothing, for a message the chat does not show ([isUnproven]).
  Future<SearchEntry> _entryFor(DecryptedMessage message) async {
    final payload = MessagePayload.tryDecode(message.payload);
    final channelId = channelIdForGroup(message.groupId);
    if (payload != null &&
        channelId != null &&
        await isUnproven(
          _engine,
          payload,
          channelId: channelId,
          senderDeviceId: message.senderDeviceId,
          statedDeviceId: null,
          certificate: message.senderCertificate,
        )) {
      return SearchEntry.nothing(message);
    }
    return searchEntryFor(message);
  }
}

/// What there is to find in [message].
SearchEntry searchEntryFor(DecryptedMessage message) {
  final payload = MessagePayload.tryDecode(message.payload);
  return switch (payload?.type) {
    MessagePayload.textType || MessagePayload.filesType => SearchEntry.message(
      message,
      text: payload!.body,
      files: [for (final file in payload.files) file.name],
    ),
    MessagePayload.editType when payload!.targetMessageId != null =>
      SearchEntry.edit(
        message,
        text: payload.body,
        editOf: payload.targetMessageId!,
      ),
    _ => SearchEntry.nothing(message),
  };
}
