import 'dart:typed_data';

/// Which messages a store takes from another of the person's devices: none
/// whose time is up by [now], and none sent before [keepSince], when the
/// person keeps messages for a while only.
class SyncLimits {
  const SyncLimits({required this.now, this.keepSince});

  final DateTime now;
  final DateTime? keepSince;
}

/// What one step of comparing with another device changed here.
class SyncOutcome {
  const SyncOutcome({
    required this.messages,
    required this.forgotten,
    required this.people,
    required this.channelIds,
    required this.received,
    required this.more,
  });

  /// Messages, edits and reactions that were not here.
  final int messages;

  /// Messages erased here, because they were deleted on the server.
  final int forgotten;

  /// Identity pins and profile keys that were not here.
  final int people;

  /// The channels whose messages changed.
  final Set<String> channelIds;

  /// How far into the other store's log this one has now read.
  final int received;

  /// Whether the other store's log goes on.
  final bool more;

  bool get changedAnything => messages > 0 || forgotten > 0 || people > 0;
}

/// One server's message store, as another of the person's devices compares
/// itself with it (`RaindropCrypto/docs/device-sync.md`). The bytes are the
/// Rust core's own; nothing here reads them.
///
/// The store that wants to learn something drives: [syncOffer] on the other
/// device, [syncWant] here, [syncRecords] there, [syncApply] here. A step that
/// is cut short changed nothing.
abstract interface class SyncedStore {
  /// Random, made with the store: what a position in its log belongs to.
  Future<Uint8List> syncStoreId();

  /// The newest position in this store's log.
  Future<int> syncHead();

  /// How far this store has read the log of the one with [storeId] that the
  /// device with [peerKey] (the 32-byte sync key it proved in the handshake)
  /// showed. The id is only the other device's word, so the position is kept
  /// per key: another device cannot move it by naming the same store.
  Future<int> syncReceived(Uint8List peerKey, Uint8List storeId);

  /// Compares everything again with every device, next time: for when this
  /// store takes in what it refused before.
  Future<void> syncRestart();

  /// What this store's log has after [after], as names and times, and whether
  /// there is more after that.
  Future<({Uint8List bytes, bool more})> syncOffer(int after, DateTime now);

  /// What to ask for of [offer]; null for nothing.
  Future<Uint8List?> syncWant(Uint8List offer, SyncLimits limits);

  /// The content of what another device wants.
  Future<Uint8List> syncRecords(Uint8List want);

  /// Takes in [offer] from the device with [peerKey], with the [records] that
  /// came for [syncWant].
  Future<SyncOutcome> syncApply(
    Uint8List peerKey,
    Uint8List offer,
    Uint8List? records,
    SyncLimits limits,
  );
}
