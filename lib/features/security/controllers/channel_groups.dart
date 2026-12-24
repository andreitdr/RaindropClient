import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/crypto/crypto_engine.dart';
import '../../../core/crypto/message_payload.dart';
import '../../../core/crypto/message_proof.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/network/e2ee_api.dart';
import '../../../core/network/event_stream.dart';
import '../../../core/network/text_messages_api.dart';
import '../../../core/theme/theme_controller.dart';
import '../../servers/controllers/server_events.dart';
import '../../servers/controllers/session_controller.dart';
import 'device_setup_controller.dart';
import 'key_rotation.dart';

/// The channel groups for one server, once this device is set up there and
/// the server runs the delivery service. Null otherwise — the chat then falls
/// back to what the server allows.
final channelGroupsProvider = FutureProvider.family<ChannelGroups?, String>((
  ref,
  serverId,
) async {
  final setup = await ref.watch(deviceSetupProvider(serverId).future);
  if (setup is! DeviceSetupReady) return null;

  final session = await ref.watch(serverSessionProvider(serverId).future);
  if (session == null) return null;
  final info = await session.usersApi.serverInfo();
  if (!info.capabilities.contains(e2eeDeliveryCapability)) return null;

  final engine = await ref.watch(cryptoEngineProvider(serverId).future);
  final groups = ChannelGroups(
    engine: engine,
    api: session.e2eeApi,
    token: session.token,
    self: DeviceRef(
      userId: setup.device.userId,
      deviceId: setup.device.deviceId,
    ),
    generations: info.capabilities.contains(e2eeGroupResetCapability),
    history: (channelId, {before}) => session.textMessagesApi.history(
      session.token,
      channelId: channelId,
      before: before,
      limit: ChannelGroups.missedPageSize,
    ),
    updates: info.capabilities.contains(messageUpdatesCapability)
        ? (channelId, {before}) => session.textMessagesApi.updates(
            session.token,
            channelId: channelId,
            before: before,
            limit: ChannelGroups.missedPageSize,
          )
        : null,
    rotationLog: PrefsKeyRotationLog(ref.read(appPrefsProvider), serverId),
  );

  final stream = ref.watch(serverEventsProvider(serverId));
  final subscription = stream?.events.listen(groups.onEvent);
  ref.onDispose(() {
    unawaited(subscription?.cancel());
    groups.dispose();
  });

  unawaited(groups.onConnected());
  // A change met before the app was last closed is still waiting for the
  // person's decision: say so again, so whatever shows it picks it up.
  unawaited(groups.announcePendingIdentityChanges());
  return groups;
});

/// A channel message as [ChannelGroups.decryptOrHeld] opened it: its [payload],
/// or null with the reason — [held] until the person accepts its sender's
/// changed identity key, or the [wrongAuthor]: the server says one member wrote
/// it and the encryption proves another did, so it is shown as nobody's; or it
/// is [unproven], and could not be reported ([isUnproven]). With none of them,
/// this device simply cannot read it.
///
/// [senderCertificate] is the sending device's, when it is known: a report of
/// the message takes it along.
typedef OpenedMessage = ({
  Uint8List? payload,
  bool held,
  bool wrongAuthor,
  bool unproven,
  Uint8List? senderCertificate,
});

const _unreadable = (
  payload: null,
  held: false,
  wrongAuthor: false,
  unproven: false,
  senderCertificate: null,
);

/// Something encrypted in a channel, a message or an update to one, as it is
/// read back in the order it was sent. [ciphertext] is null for one that has
/// none to read: deleted, or plaintext.
typedef _Sent = ({
  String id,
  DateTime sentAt,
  Uint8List? ciphertext,
  int epoch,
  String? deviceId,
  DateTime? expiresAt,
});

/// Runs this device's side of every channel's MLS group on one server:
/// creating or joining a group, catching up on commits, picking up Welcomes,
/// keeping key packages topped up, and reconciling a group with the server's
/// roster. Encrypting and decrypting channel messages go through it too, so
/// they always happen in an up-to-date group.
///
/// **Every group operation runs one at a time** ([_serial]): MLS state moves
/// from epoch to epoch, and two operations interleaving on it (a commit being
/// processed while a message is encrypted) would each see a different epoch.
///
/// **Reconciling is the safety net for membership.** The server cannot read a
/// commit, so it cannot tell which devices a member added. After catching up,
/// a device compares the group with `groups/roster` — every device that
/// belongs — and commits the difference: removing a device that should not be
/// there (added by a misbehaving member, revoked, or somebody who lost
/// access), and adding devices that should. Every member does this, with a
/// little random delay so they do not all race; the server's one-commit-per-
/// epoch rule settles who wins, and the rest find nothing left to do.
///
/// **A member's changed identity key is the person's decision** ([identityChanges]).
/// A message from them is held by the core, undecryptable here until the
/// change is accepted; a commit from them is refused, and refusing a commit is
/// leaving the group, which the core has already done. The core keeps both in
/// its encrypted store, so [pendingIdentityChanges] lists what is waiting —
/// the presented key, the held messages, the channels left — also after a
/// restart. Once the person accepts the change ([acceptChangedIdentity]) the
/// held messages are in the cache and every channel the change took this
/// device out of is joined again.
///
/// **A group nobody can follow is replaced** ([generations]). The server
/// cannot read a commit, so it accepts one no member can process — garbage,
/// or one adding a device whose certificate does not verify — and every member
/// would be stuck behind it. A device that cannot process a logged commit
/// drops its copy (keeping the cached messages) and tries once to join again
/// from the published group info; if that cannot work either, it reports the
/// commit to the server (`ResetGroup`), which starts a new **generation** of
/// the channel's group: a new MLS group with a new group id
/// ([groupIdForChannel]) that the reporting device creates and everybody else
/// joins — by Welcome or external commit, every member validated as always.
/// A generation is only ever followed forwards, and members who find the same
/// broken commit end up in one new generation: the server resets once per
/// generation and tells the others where everyone went. History decrypted in
/// an earlier generation stays in the cache.
///
/// **Messages are read in the order they were sent** ([history]). MLS throws a
/// key away once it is used, the keys before it in the same sender's chain
/// soon after, and an epoch's two commits later, so a message passed over is
/// one this device can never read. Before anything newer is read, or a commit
/// moves the group on, the messages that arrived while nobody was looking are
/// decrypted into the cache, oldest first ([_missedMessages]); and while the
/// event stream is up every message is as it arrives, whichever channel is
/// open. The same goes for edits and reactions ([updates]), which use up their
/// sender's keys just as messages do.
class ChannelGroups {
  ChannelGroups({
    required this.engine,
    required this.api,
    required this.token,
    required this.self,
    this.generations = false,
    this.history,
    this.updates,
    this.rotationLog,
    DateTime Function()? clock,
  }) : clock = clock ?? DateTime.now;

  final CryptoEngine engine;
  final E2eeApi api;
  final String token;
  final DeviceRef self;

  /// Whether the server keeps group generations ([e2eeGroupResetCapability]).
  /// Without it every group is in generation 0 and a commit nobody can process
  /// is an error, as it always was.
  final bool generations;

  /// Reads a page of a channel's messages, the newest or those [before] a
  /// cursor: where the messages this device has not read yet come from. Null
  /// reads each message only when it is asked for.
  final Future<MessageHistoryPage> Function(String channelId, {String? before})?
  history;

  /// Reads a page of a channel's edits and reactions, as [history] does its
  /// messages. Null on a server without them.
  final Future<MessageUpdatesPage> Function(String channelId, {String? before})?
  updates;

  /// Where this device's key rotations are counted ([KeyRotation]). Null
  /// rotates nothing on its own.
  final KeyRotationLog? rotationLog;

  /// Now, for [KeyRotation]; a test's own clock.
  final DateTime Function() clock;

  /// Channels whose rotation is running, so a second message sent meanwhile
  /// does not start another.
  final _rotating = <String>{};

  /// How many messages each page of [history] holds, and how many pages back
  /// to look for the last one this device read. No more than an ordinary page:
  /// an older server cannot send one that comes to over a mebibyte.
  static const missedPageSize = 50;
  static const _missedPages = 40;

  /// How far behind the newest thing this device has read to look for what it
  /// has not, since two sent at once may arrive in either order.
  static const _missedOverlap = Duration(minutes: 1);

  /// How many epochs back the core can still decrypt (`MAX_PAST_EPOCHS`).
  static const _pastEpochs = 2;

  /// How many generations before the one a device learns of on its first
  /// look at a channel it checks for leftover state to drop.
  static const _generationsDropped = 8;

  static const _keyPackageTarget = 50;
  static const _keyPackageLow = 20;
  static const _commitAttempts = 4;

  final _random = Random();
  Future<void> _tail = Future.value();
  bool _disposed = false;

  /// Channels where this device made a commit whose fate it does not know: the
  /// submit failed in a way that does not say whether the server appended it
  /// (a timeout, a dropped connection), and the sync that would tell could not
  /// run either. The core still holds the commit as pending, so its echo merges
  /// if the server did take it, and another commit's merge drops it if not.
  /// The next sync that succeeds ([_catchUp]) settles it: what the server
  /// echoes merges, and if the server has nothing past this device's epoch it
  /// never got the commit, which is then discarded. Only touched inside
  /// [_serial], so it needs no lock of its own.
  final _unsettled = <String>{};

  /// Ciphertexts this device sent whose server echo may arrive before the
  /// plaintext is in the cache: base64 of the ciphertext → the payload, and
  /// the group it was encrypted in (a reset may move the channel on before the
  /// send returns).
  final _inFlight = <String, ({Uint8List payload, Uint8List group})>{};

  /// The generation each channel's group is in, as far as this device knows:
  /// read from the server on first use, then followed from syncs, resets and
  /// `e2ee.group.reset`. Only ever moves forwards ([_moveTo]).
  final _generations = <String, int>{};

  /// Channels with no unread message left behind: everything up to now was
  /// read, and since then the event stream has brought each one. Starts over
  /// with every (re)connection, counted by [_connection], since nothing says
  /// what was sent in between.
  final _readUp = <String>{};
  int _connection = 0;

  /// What [forget] has erased since the app started, so a deleted message that
  /// is seen again and again is not looked for every time.
  final _forgotten = <String>{};

  final _epochChanges = StreamController<String>.broadcast();
  final _identityChanges = StreamController<IdentityChange>.broadcast();
  final _profileKeys = StreamController<String>.broadcast();

  /// The profile key last read for each member this run, so a message read
  /// again does not ask the store again.
  final _knownProfileKeys = <String, String>{};

  /// The channel id of every group whose epoch just changed (a commit
  /// processed or merged, or this device joining). A call follows its
  /// channel's to switch to the new media key.
  Stream<String> get epochChanges => _epochChanges.stream;

  /// Every time a member's identity key is found not to match the one this
  /// device pinned: the person has to compare the new safety number and
  /// accept it ([acceptChangedIdentity]) or not.
  Stream<IdentityChange> get identityChanges => _identityChanges.stream;

  /// The id of every member whose profile key a message just taught this
  /// device, or changed: their profile is worth fetching again.
  Stream<String> get profileKeysLearned => _profileKeys.stream;

  void dispose() {
    _disposed = true;
    unawaited(_epochChanges.close());
    unawaited(_identityChanges.close());
    unawaited(_profileKeys.close());
  }

  /// Keeps the profile key a message from [senderUserId] carries. The caller
  /// has checked that the encryption proves [senderUserId] sent [decoded].
  Future<void> _learnProfileKey(
    String senderUserId,
    MessagePayload? decoded,
  ) async {
    if (senderUserId == self.userId) return;
    final key = decoded?.profileKey;
    if (decoded == null ||
        key == null ||
        (decoded.type != MessagePayload.textType &&
            decoded.type != MessagePayload.filesType)) {
      return;
    }
    final encoded = base64.encode(key);
    if (_knownProfileKeys[senderUserId] == encoded) return;
    try {
      final isNew = await engine.rememberProfileKey(senderUserId, key);
      _knownProfileKeys[senderUserId] = encoded;
      if (isNew && !_disposed) _profileKeys.add(senderUserId);
    } on CryptoException catch (e) {
      debugPrint('channel groups: profile key of $senderUserId: $e');
    }
  }

  /// Notes [error] if it is a changed identity met in [channelId]; returns
  /// whether it was. The core has already written it down (a held message, a
  /// group left), so this only tells whoever is listening.
  bool _noteIdentityChange(
    CryptoException error,
    String channelId, {
    required bool leftGroup,
  }) {
    final userId = error.userId;
    if (error.kind != CryptoErrorKind.identityChanged || userId == null) {
      return false;
    }
    _emitIdentityChange(
      IdentityChange(
        userId: userId,
        channelId: channelId,
        leftGroup: leftGroup,
        pinnedKey: error.pinnedKey,
        presentedKey: error.presentedKey,
      ),
    );
    return true;
  }

  void _emitIdentityChange(IdentityChange change) {
    if (!_identityChanges.isClosed) _identityChanges.add(change);
  }

  /// Every changed identity key waiting for the person's decision, from the
  /// core's encrypted store: complete after a restart, and cleared per key by
  /// [acceptChangedIdentity].
  Future<List<PendingIdentityChange>> pendingIdentityChanges() =>
      engine.pendingIdentityChanges();

  /// Emits an [IdentityChange] for each channel a pending change touches, as
  /// when it was first met. Called when the groups are set up, so a change the
  /// person has not decided on is raised again after a restart.
  Future<void> announcePendingIdentityChanges() => _quietly(() async {
    for (final change in await pendingIdentityChanges()) {
      for (final channelId in change.channelIds) {
        _emitIdentityChange(
          IdentityChange(
            userId: change.userId,
            channelId: channelId,
            leftGroup: change.leftChannelIds.contains(channelId),
            pinnedKey: change.pinnedKey,
            presentedKey: change.presentedKey,
          ),
        );
      }
    }
  });

  /// The person compared the new safety number and accepts [userId]'s changed
  /// [identityKey] (the key they presented: [PendingIdentityChange.presentedKey]).
  /// Their held messages move into the cache (read them again to show them),
  /// and every channel the change took this device out of — as the core
  /// recorded it, so also after a restart — is joined again, each on its own,
  /// so one that still cannot be joined does not keep the others out.
  ///
  /// The channels are read before the core accepts, because accepting clears
  /// their record. A rejoin that does not happen (the app closed in between, or
  /// the server could not be reached) is only postponed: the next use of the
  /// channel joins it, as it does for any channel this device is not in.
  Future<void> acceptChangedIdentity(String userId, Uint8List identityKey) =>
      _serial(() async {
        final channels = {
          for (final change in await engine.pendingIdentityChanges())
            if (change.userId == userId &&
                listEquals(change.presentedKey, identityKey))
              ...change.leftChannelIds,
        };
        await engine.acceptChangedIdentity(userId, identityKey);
        for (final channelId in channels) {
          await _quietly(() => _ensureJoined(channelId));
        }
      });

  void _epochChanged(String channelId) {
    if (!_epochChanges.isClosed) _epochChanges.add(channelId);
  }

  /// Runs [work] after everything queued before it.
  Future<T> _serial<T>(Future<T> Function() work) {
    final result = _tail.then((_) => work());
    _tail = result.then<void>((_) {}, onError: (_) {});
    return result;
  }

  // ── Lifecycle ──

  /// On (re)connecting: Welcomes that arrived while away, and key packages.
  Future<void> onConnected() async {
    try {
      await _serial(_processWelcomes);
      await topUpKeyPackages();
    } on Object catch (e) {
      debugPrint('channel groups: $e');
    }
  }

  void onEvent(ServerEvent event) {
    if (_disposed) return;
    final channelId = event.channelId;
    switch (event.type) {
      case ServerEventTypes.ready:
        _connection++;
        _readUp.clear();
        unawaited(onConnected());
      case ServerEventTypes.messageCreated when history != null:
        final message = ChannelMessage.fromProto(event.proto.messageCreated);
        unawaited(_quietly(() => _arrived(message)));
      case ServerEventTypes.messageUpdated when history != null:
        final update = MessageUpdate.fromProto(event.proto.messageUpdated);
        unawaited(_quietly(() => _updateArrived(update)));
      case ServerEventTypes.messageDeleted when channelId != null:
        final deleted = ChannelMessage.fromProto(event.proto.messageDeleted);
        unawaited(forget(channelId, {deleted.messageId: deleted.sentAtUtc}));
      case ServerEventTypes.messageUpdateRemoved when channelId != null:
        final updateId = event.proto.messageUpdateRemoved.updateId;
        unawaited(forget(channelId, {updateId: null}));
      case E2eeEventTypes.handshake when channelId != null:
        unawaited(_quietly(() => _serial(() => _catchUpIfMember(channelId))));
      case E2eeEventTypes.welcome:
        unawaited(_quietly(() => _serial(_processWelcomes)));
      case E2eeEventTypes.groupReconcile when channelId != null:
        unawaited(_quietly(() => _reconcileLater(channelId)));
      case E2eeEventTypes.keyPackagesLow:
        unawaited(_quietly(topUpKeyPackages));
      case E2eeEventTypes.groupReset when channelId != null && generations:
        final generation = event.proto.groupReset.generation.toInt();
        unawaited(
          _quietly(() => _serial(() => _moveTo(channelId, generation))),
        );
    }
  }

  Future<void> _quietly(Future<void> Function() work) async {
    try {
      await work();
    } on Object catch (e) {
      debugPrint('channel groups: $e');
    }
  }

  // ── Messages ──

  /// Reads a message as it arrives, whether or not its channel is open: its
  /// key may be gone by the time somebody opens it.
  Future<void> _arrived(ChannelMessage message) async {
    final ciphertext = message.ciphertext;
    final epoch = message.epoch;
    if (ciphertext == null || epoch == null) return;
    if (message.senderDeviceId == self.deviceId) return;
    await decryptOrHeld(
      channelId: message.channelId,
      messageId: message.messageId,
      sentAt: message.sentAtUtc,
      ciphertext: ciphertext,
      epoch: epoch,
      authorId: message.authorId,
      senderDeviceId: message.senderDeviceId,
      expiresAt: message.expiresAtUtc,
    );
  }

  /// The same for an edit or a reaction.
  Future<void> _updateArrived(MessageUpdate update) async {
    if (update.senderDeviceId == self.deviceId) return;
    await decryptOrHeld(
      channelId: update.channelId,
      messageId: update.updateId,
      sentAt: update.sentAtUtc,
      ciphertext: update.ciphertext,
      epoch: update.epoch,
      authorId: update.authorId,
      senderDeviceId: update.senderDeviceId,
      expiresAt: update.expiresAtUtc,
    );
  }

  /// Records when a cached message disappears, so the device forgets it then
  /// (`MessageJanitor`). Nothing to do for one that stays.
  Future<void> _expires(
    Uint8List group,
    String messageId,
    DateTime? expiresAt,
  ) async {
    if (expiresAt == null) return;
    try {
      await engine.setMessageExpiry(group, messageId, expiresAt);
    } on CryptoException catch (e) {
      debugPrint('channel groups: expiry of $messageId: $e');
    }
  }

  /// Erases this device's copy of what was [deleted]: messages, each with when
  /// it was sent, so that the edits of it go too, or updates, with null.
  /// Nothing to wait for or to fail: a copy that could not be erased is tried
  /// again whenever the deleted message is next seen.
  Future<void> forget(String channelId, Map<String, DateTime?> deleted) =>
      _quietly(
        () => _serial(() async {
          final ids = deleted.keys.toSet().difference(_forgotten);
          if (ids.isEmpty) return;
          final generation = await _generation(channelId);
          for (var g = 0; g <= generation; g++) {
            final group = groupIdForChannel(channelId, g);
            final edits = await _updatesTo(group, {
              for (final id in ids) id: ?deleted[id],
            });
            for (final id in [...ids, ...edits]) {
              await engine.forgetMessage(group, id);
            }
          }
          _forgotten.addAll(ids);
        }),
      );

  /// The ids of the cached updates to any of [messages], which were sent when
  /// it says. The core cannot tell what a message holds, so this reads back
  /// through everything since.
  Future<List<String>> _updatesTo(
    Uint8List group,
    Map<String, DateTime> messages,
  ) async {
    if (messages.isEmpty) return const [];
    final oldest = messages.values.reduce((a, b) => a.isBefore(b) ? a : b);
    final found = <String>[];
    DateTime? before;
    for (var page = 0; page < _missedPages; page++) {
      final cached = await engine.cachedMessages(
        group,
        before: before,
        limit: 200,
      );
      for (final message in cached) {
        final payload = MessagePayload.tryDecode(message.payload);
        if (payload != null &&
            (payload.type == MessagePayload.editType ||
                payload.type == MessagePayload.reactionType) &&
            messages.containsKey(payload.targetMessageId)) {
          found.add(message.messageId);
        }
      }
      if (cached.isEmpty || cached.last.sentAt.isBefore(oldest)) break;
      before = cached.last.sentAt;
    }
    return found;
  }

  /// What was sent in the channel since the last of it this device read,
  /// messages and updates, oldest first, or none when it has read it all
  /// ([_readUp]). Looks no further back than this device has keys for.
  Future<List<_Sent>> _missedMessages(
    String channelId,
    Uint8List group,
    int generation,
  ) async {
    final history = this.history;
    final updates = this.updates;
    if (history == null || _readUp.contains(channelId)) return [];

    // Only what this device read itself: one another of the person's devices
    // handed over may be newer than some it has yet to read.
    final readUntil = (await engine.lastReceived(group))
        ?.subtract(_missedOverlap);
    final oldestEpoch = await engine.epoch(group) - _pastEpochs;

    Future<List<_Sent>> readBack(
      Future<({List<_Sent> sent, String? next})> Function(String? before) read,
    ) async {
      final missed = <_Sent>[];
      String? before;
      for (var page = 0; page < _missedPages; page++) {
        final ({List<_Sent> sent, String? next}) result;
        try {
          result = await read(before);
        } on ApiException catch (e) {
          if (_transient(e)) rethrow;
          // Not a channel with messages to read (a voice channel), or no
          // longer one for this member.
          return missed;
        }
        for (final one in result.sent.reversed) {
          if (readUntil != null && one.sentAt.isBefore(readUntil)) {
            return missed;
          }
          final ciphertext = one.ciphertext;
          if (ciphertext == null) continue;
          final sent = _messageGeneration(channelId, ciphertext) ?? generation;
          if (sent < generation ||
              (sent == generation && one.epoch < oldestEpoch)) {
            return missed;
          }
          if (sent == generation) missed.add(one);
        }
        before = result.next;
        if (before == null) break;
      }
      return missed;
    }

    return [
      ...await readBack((before) async {
        final page = await history(channelId, before: before);
        return (
          sent: [
            for (final m in page.messages)
              (
                id: m.messageId,
                sentAt: m.sentAtUtc,
                ciphertext: m.epoch == null ? null : m.ciphertext,
                epoch: m.epoch ?? 0,
                deviceId: m.senderDeviceId,
                expiresAt: m.expiresAtUtc,
              ),
          ],
          next: page.nextCursor,
        );
      }),
      if (updates != null)
        ...await readBack((before) async {
          final page = await updates(channelId, before: before);
          return (
            sent: [
              for (final u in page.updates)
                (
                  id: u.updateId,
                  sentAt: u.sentAtUtc,
                  ciphertext: u.ciphertext,
                  epoch: u.epoch,
                  deviceId: u.senderDeviceId,
                  expiresAt: u.expiresAtUtc,
                ),
            ],
            next: page.nextCursor,
          );
        }),
    ]..sort((a, b) {
      final byTime = a.sentAt.compareTo(b.sentAt);
      return byTime != 0 ? byTime : a.id.compareTo(b.id);
    });
  }

  /// Decrypts those of [missed] the group's current epoch has the keys for,
  /// into the cache, and takes them off the list.
  Future<void> _readMissed(
    String channelId,
    Uint8List group,
    List<_Sent> missed,
  ) async {
    if (missed.isEmpty) return;
    final epoch = await engine.epoch(group);
    final readable = [
      for (final one in missed)
        if (one.epoch <= epoch) one,
    ];
    missed.removeWhere((one) => one.epoch <= epoch);
    for (final one in readable) {
      if (one.deviceId == self.deviceId) continue;
      try {
        final read = await engine.receiveMessage(
          messageId: one.id,
          sentAt: one.sentAt,
          message: one.ciphertext!,
        );
        if (read != null) await _expires(read.groupId, one.id, one.expiresAt);
      } on CryptoException catch (e) {
        // Held for a changed identity, or not for this device.
        _noteIdentityChange(e, channelId, leftGroup: false);
      }
    }
  }

  /// Whether [e] says nothing about the channel, only about now.
  static bool _transient(ApiException e) => e.isNetworkError || e.isRateLimited;

  /// Encrypts [payload] for the channel's group, joining it first if need be.
  Future<Uint8List> encrypt(String channelId, Uint8List payload) =>
      _serial(() async {
        await _ensureJoined(channelId);
        final group = await _groupId(channelId);
        final ciphertext = await engine.encrypt(group, payload);
        _inFlight[base64.encode(ciphertext)] = (payload: payload, group: group);
        return ciphertext;
      });

  /// Keeps this device's own message in the cache once the server has it.
  Future<void> rememberSent({
    required String channelId,
    required String messageId,
    required DateTime sentAt,
    required Uint8List ciphertext,
    DateTime? expiresAt,
  }) async {
    final sent = _inFlight.remove(base64.encode(ciphertext));
    if (sent == null) return;
    await engine.rememberSent(
      groupId: sent.group,
      messageId: messageId,
      sentAt: sentAt,
      message: ciphertext,
      payload: sent.payload,
    );
    await _expires(sent.group, messageId, expiresAt);
    final log = rotationLog;
    if (log != null) unawaited(_countSent(log, channelId));
  }

  /// Counts a message this device sent, and rotates its keys in the channel's
  /// group when [KeyRotation] says it is time. In the background: a send never
  /// waits for it, and a rotation that fails is tried again after the next.
  Future<void> _countSent(KeyRotationLog log, String channelId) async {
    try {
      final next = KeyRotation.afterSend(await log.read(channelId), clock());
      await log.write(channelId, next.state);
      if (!next.rotate || _disposed || !_rotating.add(channelId)) return;
      try {
        await rotate(channelId);
        await log.write(
          channelId,
          KeyRotationState(rotatedAt: clock(), sent: 0),
        );
      } finally {
        _rotating.remove(channelId);
      }
    } on Object catch (e) {
      debugPrint('channel groups: rotating keys in $channelId failed: $e');
    }
  }

  /// Forgets an unsent ciphertext.
  void abandon(Uint8List ciphertext) =>
      _inFlight.remove(base64.encode(ciphertext));

  /// The payload of an encrypted channel message, or null when this device
  /// cannot decrypt it — sent before it joined the group, corrupt, or held
  /// for a changed identity — or should not show it, because its author is not
  /// who the server says or it is unproven ([decryptOrHeld] tells those apart).
  Future<Uint8List?> decrypt({
    required String channelId,
    required String messageId,
    required DateTime sentAt,
    required Uint8List ciphertext,
    required int epoch,
    required String authorId,
    required String? senderDeviceId,
    DateTime? expiresAt,
  }) async => (await decryptOrHeld(
    channelId: channelId,
    messageId: messageId,
    sentAt: sentAt,
    ciphertext: ciphertext,
    epoch: epoch,
    authorId: authorId,
    senderDeviceId: senderDeviceId,
    expiresAt: expiresAt,
  )).payload;

  /// As [decrypt], and says whether the message is **held**: its sender's
  /// identity key changed, so the core keeps its plaintext aside until the
  /// person accepts the new key ([acceptChangedIdentity]). A held message has
  /// no payload yet, but it is not an undecryptable one — it is waiting for
  /// them.
  ///
  /// [authorId] is who the server says wrote it. The encryption proves who
  /// did, so a message the server puts in somebody else's mouth is refused
  /// ([OpenedMessage]). So is one that could not be reported, whatever the
  /// device: that is asked each time, and nothing is kept of the answer.
  Future<OpenedMessage> decryptOrHeld({
    required String channelId,
    required String messageId,
    required DateTime sentAt,
    required Uint8List ciphertext,
    required int epoch,
    required String authorId,
    required String? senderDeviceId,
    DateTime? expiresAt,
  }) => _serial(() async {
    // Without the server (offline, or no longer let into the channel) the
    // generation may be unknown; the cache still answers below.
    Uint8List? group;
    try {
      group = await _groupId(channelId);
    } on ApiException catch (e) {
      debugPrint('channel groups: generation of $channelId unknown: $e');
    }
    if (group != null && await _followNewerGeneration(channelId, ciphertext)) {
      group = await _groupId(channelId);
    }
    if (group != null && await engine.hasGroup(group)) {
      final behind = await engine.epoch(group) < epoch;
      // Reading this one before those that came earlier would lose them.
      final unread = history != null && !_readUp.contains(channelId);
      try {
        if (behind || unread) await _catchUp(channelId);
      } on ApiException catch (e) {
        if (behind || _transient(e)) rethrow;
        // Kept out of the group: there is nothing more to read here, and the
        // cache still has what there was.
        debugPrint('channel groups: reading up on $channelId: $e');
        _readUp.add(channelId);
      } on CryptoException {
        // A refused commit took this device out of the group; the message
        // may still be in the cache.
        if (await engine.hasGroup(await _groupId(channelId))) rethrow;
      }
    }

    // Looks in the cache first (a message decrypts only once, and after that
    // the cache is the only copy), then decrypts.
    try {
      final message = await engine.receiveMessage(
        messageId: messageId,
        sentAt: sentAt,
        message: ciphertext,
      );
      if (message != null) {
        await _expires(message.groupId, messageId, expiresAt);
        // Exactly: identity keys are pinned by the exact id.
        if (message.senderUserId != authorId) {
          return (
            payload: null,
            held: false,
            wrongAuthor: true,
            unproven: false,
            senderCertificate: null,
          );
        }
        final payload = MessagePayload.tryDecode(message.payload);
        if (payload != null &&
            await isUnproven(
              engine,
              payload,
              channelId: channelId,
              senderDeviceId: message.senderDeviceId,
              statedDeviceId: senderDeviceId,
              certificate: message.senderCertificate,
            )) {
          return (
            payload: null,
            held: false,
            wrongAuthor: false,
            unproven: true,
            senderCertificate: null,
          );
        }
        await _learnProfileKey(message.senderUserId, payload);
        return (
          payload: message.payload,
          held: false,
          wrongAuthor: false,
          unproven: false,
          senderCertificate: message.senderCertificate,
        );
      }
    } on CryptoException catch (e) {
      // From a member whose identity changed: held until the person decides.
      // Otherwise sent before this device joined, or not for it. Either way
      // there is nothing to show yet: fall through.
      if (_noteIdentityChange(e, channelId, leftGroup: false)) {
        return (
          payload: null,
          held: true,
          wrongAuthor: false,
          unproven: false,
          senderCertificate: null,
        );
      }
    }

    // Our own message, echoed before the send returned and was cached. A
    // device cannot decrypt what it sent itself.
    if (senderDeviceId == self.deviceId) {
      final sent = _inFlight[base64.encode(ciphertext)]?.payload;
      final wrong = self.userId != authorId;
      return (
        payload: wrong ? null : sent,
        held: false,
        wrongAuthor: wrong && sent != null,
        unproven: false,
        senderCertificate: null,
      );
    }
    return _unreadable;
  });

  /// The key a voice call in [channelId] encrypts its media with right now,
  /// and the slot it goes in: exported from the channel's MLS group, so
  /// exactly its current members can derive it — not the server, not the
  /// media server. It changes with every epoch; [epochChanges] says when.
  ///
  /// The slot is the epoch modulo LiveKit's key ring size, so a receiver
  /// still holds the previous key for frames sent just before a change.
  Future<({Uint8List key, int index})> mediaKey(String channelId) =>
      _serial(() async {
        await _ensureJoined(channelId);
        final group = await _groupId(channelId);
        final epoch = await engine.epoch(group);
        final key = await engine.exportSecret(
          group,
          label: mediaKeyLabel,
          context: group,
        );
        return (key: key, index: epoch % mediaKeyRingSize);
      });

  /// Moves the channel's group to a new epoch (a new media key) by rotating
  /// this device's keys. If another commit wins the epoch, that one rotated
  /// the keys just the same.
  Future<void> rotate(String channelId) => _serial(() async {
    await _ensureJoined(channelId);
    final group = await _groupId(channelId);
    try {
      await _submit(channelId, await engine.selfUpdate(group));
    } on _CommitLost {
      await _catchUp(channelId);
    }
  });

  /// What voice media keys are exported under. Distinct from any other use of
  /// the group's exporter, so a media key says nothing about anything else.
  static const mediaKeyLabel = 'raindrop/voice/v1';

  /// Must match the key ring the voice engine gives LiveKit.
  static const mediaKeyRingSize = 16;

  /// Makes sure this device is in the channel's group and caught up: what
  /// opening the channel does. Looks for unread messages whatever [_readUp]
  /// says, since with the event stream down nothing else would.
  Future<void> ensureJoined(String channelId) => _serial(() {
    _readUp.remove(channelId);
    return _ensureJoined(channelId);
  });

  /// A message was refused as stale: catch up so the next one is current.
  Future<void> catchUp(String channelId) => _serial(() => _catchUp(channelId));

  // ── Generations ──

  /// The generation the channel's group is in: known, or asked of the server
  /// once. Always 0 on a server without generations.
  Future<int> _generation(String channelId) async {
    if (!generations) return 0;
    final known = _generations[channelId];
    if (known != null) return known;
    await _moveTo(channelId, await api.groupGeneration(token, channelId));
    return _generations[channelId]!;
  }

  /// The MLS group id of the channel's group in its current generation.
  Future<Uint8List> _groupId(String channelId) async =>
      groupIdForChannel(channelId, await _generation(channelId));

  /// Follows the channel's group to [generation]. Never backwards — a server
  /// cannot lead this device back into a generation it has left — and the
  /// state of every generation left behind is dropped (reset, so the cached
  /// messages stay): those groups are gone, and their keys are no use.
  Future<void> _moveTo(String channelId, int generation) async {
    final known = _generations[channelId];
    if (known != null && generation <= known) return;
    _generations[channelId] = generation;
    _unsettled.remove(channelId);
    var dropped = false;
    for (
      var old = known ?? max(0, generation - _generationsDropped);
      old < generation;
      old++
    ) {
      final group = groupIdForChannel(channelId, old);
      if (await engine.hasGroup(group)) {
        await engine.resetGroup(group);
        dropped = true;
      }
    }
    if (dropped) _epochChanged(channelId);
  }

  /// The generation of [channelId]'s group that [message] was encrypted in,
  /// read from its cleartext MLS framing as the server reads it, or null when
  /// it is not a private message for this channel's group.
  static int? _messageGeneration(String channelId, Uint8List message) {
    // MLS 1.0, wire format private_message, then the group id as a vector
    // whose one-byte length is under 64.
    if (message.length < 5 ||
        message[0] != 0 ||
        message[1] != 1 ||
        message[2] != 0 ||
        message[3] != 2 ||
        message[4] & 0xc0 != 0) {
      return null;
    }
    final length = message[4];
    if (message.length < 5 + length) return null;
    final id = Uint8List.sublistView(message, 5, 5 + length);
    if (channelIdForGroup(id) != channelId.toLowerCase()) return null;
    var generation = 0;
    for (var i = 16; i < id.length; i++) {
      generation = (generation << 8) | id[i];
    }
    return generation;
  }

  /// A message encrypted in a newer generation than this device follows: it
  /// missed the reset. Asks the server where the channel is (a message is
  /// not taken at its word) and joins the group there first, so the message
  /// can be read. Returns whether the channel moved; a failure leaves the
  /// message to be read as it can.
  Future<bool> _followNewerGeneration(
    String channelId,
    Uint8List message,
  ) async {
    final known = _generations[channelId];
    final sent = generations ? _messageGeneration(channelId, message) : null;
    if (known == null || sent == null || sent <= known) return false;
    try {
      await _moveTo(channelId, await api.groupGeneration(token, channelId));
      if (_generations[channelId] == known) return false;
      await _ensureJoined(channelId);
    } on Object catch (e) {
      debugPrint('channel groups: following $channelId to a newer group: $e');
    }
    return true;
  }

  /// Whether [e], met processing a logged commit or joining from the
  /// published group info, says the commit or group info itself cannot be
  /// processed — not a changed identity (the person's decision), a lost
  /// local store or a group this device does not hold.
  static bool _unprocessable(CryptoException e) => switch (e.kind) {
    CryptoErrorKind.verification ||
    CryptoErrorKind.malformed ||
    CryptoErrorKind.other => true,
    _ => false,
  };

  /// Asks the server to start a new generation of the channel's group, because
  /// [generation]'s cannot get past [reported] (a commit made in [epoch], or
  /// the group info describing it), and follows the channel to the generation
  /// it answers — the new one, or the one another member's report already
  /// started.
  Future<void> _report(
    String channelId,
    int generation,
    int epoch,
    Uint8List reported,
  ) async {
    final result = await api.resetGroup(
      token,
      channelId,
      generation: generation,
      reportedEpoch: epoch,
      reportedSha256: Uint8List.fromList(sha256.convert(reported).bytes),
    );
    debugPrint(
      'channel groups: $channelId ${result.reset ? 'reset to' : 'already in'} '
      'generation ${result.generation}',
    );
    await _moveTo(channelId, result.generation);
  }

  /// The commit of [epoch] in [generation] cannot be processed here. Drops
  /// this device's copy of the group (keeping the cache) and, when [rejoin],
  /// tries once to join again from the published group info: if only this
  /// copy was broken, that is all it takes. If it cannot join either, the
  /// group is broken for everyone: report the commit ([_report]) and, when
  /// [rejoin], create or join the new generation.
  ///
  /// A network failure is not a broken group, and a changed identity is the
  /// person's decision: either stops here without reporting.
  Future<void> _recoverFromBroken(
    String channelId,
    int generation,
    int epoch,
    Uint8List commit, {
    required bool rejoin,
  }) async {
    await engine.resetGroup(groupIdForChannel(channelId, generation));
    _epochChanged(channelId);
    if (rejoin) {
      try {
        await _ensureJoined(channelId, rejoin: false, report: false);
        if (await engine.hasGroup(await _groupId(channelId))) return;
      } on ApiException catch (e) {
        if (e.isNetworkError) rethrow;
        debugPrint('channel groups: rejoining $channelId failed: $e');
      } on CryptoException catch (e) {
        if (e.kind == CryptoErrorKind.identityChanged) rethrow;
        debugPrint('channel groups: rejoining $channelId failed: $e');
      }
    }
    await _report(channelId, generation, epoch, commit);
    if (rejoin) await _ensureJoined(channelId, rejoin: false, report: false);
  }

  // ── Joining ──

  /// [rejoin] is passed on to [_catchUp]; it is false only when this is the
  /// rejoin itself, so a group that falls out of sync again is not rejoined
  /// in a loop. With [rejoin], a group that catching up dropped (the server
  /// asked for a resync, or the channel moved to a new generation) is joined
  /// again straight away.
  ///
  /// [report]: when the published group info cannot be joined from — the core
  /// refuses it, or it is older than the group and every join loses the epoch
  /// — report it ([_report]) and join the new generation. False when the
  /// caller reports what broke itself.
  /// In the group, caught up, and alone in it but for who belongs there: this
  /// person's devices from before they replaced their identity go first, so
  /// that nothing sent from here reaches one that was stolen.
  Future<void> _ensureJoined(
    String channelId, {
    bool rejoin = true,
    bool report = true,
  }) async {
    await _join(channelId, rejoin: rejoin, report: report);
    for (var attempt = 0; attempt < _commitAttempts; attempt++) {
      final group = await _groupId(channelId);
      if (!await engine.hasGroup(group)) return;
      final retired = await engine.retiredMembers(group);
      if (retired.isEmpty) return;
      try {
        await _submit(channelId, await engine.removeMembers(group, retired));
        return;
      } on _CommitLost {
        await _catchUp(channelId, rejoin: rejoin);
      }
    }
    throw const ApiException(
      0,
      'group_busy',
      'Could not take your old devices out of the channel; try again.',
    );
  }

  Future<void> _join(
    String channelId, {
    required bool rejoin,
    required bool report,
  }) async {
    if (await engine.hasGroup(await _groupId(channelId))) {
      await _catchUp(channelId, rejoin: rejoin);
      if (!rejoin || await engine.hasGroup(await _groupId(channelId))) return;
    } else {
      await _processWelcomes();
      if (await engine.hasGroup(await _groupId(channelId))) {
        await _catchUp(channelId, rejoin: rejoin);
        return;
      }
    }

    GroupState? last;
    for (var attempt = 0; attempt < _commitAttempts; attempt++) {
      final generation = await _generation(channelId);
      final group = groupIdForChannel(channelId, generation);
      GroupState state;
      try {
        state = await api.groupState(token, channelId);
      } on ApiException catch (e) {
        if (e.code != 'group_not_found') rethrow;
        if (await _createGroup(channelId)) return;
        continue; // Somebody else created it first.
      }
      if (generations && state.generation != generation) {
        // The channel moved on since this device last looked.
        await _moveTo(channelId, state.generation);
        continue;
      }
      last = state;

      final info = state.groupInfo;
      if (info == null) {
        throw const ApiException(
          0,
          'group_unavailable',
          'The group has no published state to join from.',
        );
      }

      final ({Uint8List groupId, GroupCommit commit}) join;
      try {
        join = await engine.joinByExternalCommit(group, info);
      } on CryptoException catch (e) {
        // A member's identity changed: joining waits for the person to
        // accept it. The core kept nothing of the attempt.
        _noteIdentityChange(e, channelId, leftGroup: true);
        if (!(report && generations && _unprocessable(e))) rethrow;
        // Nobody can join from this group info: the group needs a new
        // generation.
        await _report(channelId, generation, state.groupInfoEpoch, info);
        return _join(channelId, rejoin: rejoin, report: false);
      }
      try {
        await api.submitCommit(token, channelId, join.commit.commit);
      } on ApiException catch (e) {
        // A timeout does not mean a refusal: the server may have appended the
        // join. The group is already merged here, so if the log holds exactly
        // this commit, nothing is wrong and resetting would only throw away the
        // epoch (and the messages sent in it). Anything else, including not
        // being able to ask, is a copy that may have forked: start over.
        if (!(e.isNetworkError && await _serverHolds(channelId, join.commit))) {
          // Keep the cached messages: this device may hold history from an
          // earlier membership, and a join that failed has not lost any of it.
          await engine.resetGroup(group);
          if (e.code != 'epoch_conflict') rethrow;
          await _pause();
          continue; // The group moved on; join from its newer state.
        }
      }
      await engine.mergePendingCommit(group);
      _epochChanged(channelId);
      // History is forward-only: nothing before this join can be read.
      _readUp.add(channelId);
      await _publishGroupInfo(channelId);
      await _catchUp(channelId, rejoin: rejoin);
      return;
    }

    // Every join lost the epoch. With a group info older than the group,
    // nobody is publishing one that could be joined from — a commit nobody can
    // process, most likely — so the group needs a new generation. The server
    // only takes that report once the group info has had time to catch up.
    final stale = last;
    final staleInfo = stale?.groupInfo;
    if (report &&
        generations &&
        stale != null &&
        staleInfo != null &&
        stale.groupInfoEpoch < stale.epoch) {
      await _report(
        channelId,
        stale.generation,
        stale.groupInfoEpoch,
        staleInfo,
      );
      return _join(channelId, rejoin: rejoin, report: false);
    }
    throw const ApiException(
      0,
      'group_busy',
      'Could not join the channel\'s encryption group; try again.',
    );
  }

  /// Starts the channel's group with this device in it, then adds everyone
  /// else who belongs. False when another device created it first.
  Future<bool> _createGroup(String channelId) async {
    final group = await _groupId(channelId);
    await engine.createGroup(group);
    try {
      await api.createGroup(token, channelId, await engine.groupInfo(group));
    } on ApiException catch (e) {
      // Reset, not delete: a device that fell out of this group keeps its
      // cached history, and a lost creation race must not erase it.
      await engine.resetGroup(group);
      switch (e.code) {
        case 'group_exists':
          return false;
        case 'group_reserved':
          // Whoever reset the group is creating its new generation; join
          // theirs in a moment.
          await _pause();
          return false;
        case 'wrong_group' when generations:
          // Reset again since this device looked.
          await _moveTo(channelId, await api.groupGeneration(token, channelId));
          return false;
      }
      rethrow;
    }
    // The group exists either way; adding the others is best-effort here.
    // Whoever is missed is added by the next reconcile, or joins by itself.
    try {
      await _reconcile(channelId);
    } on Object catch (e) {
      debugPrint('channel groups: adding members to a new group: $e');
    }
    return true;
  }

  /// Whether the server's log holds exactly [commit] as the commit of the epoch
  /// it was made in. False when the log has another commit there, none, or
  /// cannot be read.
  Future<bool> _serverHolds(String channelId, GroupCommit commit) async {
    final made = commit.epochAfter - 1;
    try {
      final sync = await api.syncGroup(
        token,
        channelId,
        made,
        generation: await _generation(channelId),
      );
      return sync.commits.any(
        (c) => c.epoch == made && listEquals(c.message, commit.commit),
      );
    } on ApiException catch (e) {
      debugPrint('channel groups: could not check $channelId\'s log: $e');
      return false;
    }
  }

  // ── Catching up ──

  Future<void> _catchUpIfMember(String channelId) async {
    if (await engine.hasGroup(await _groupId(channelId))) {
      await _catchUp(channelId);
    }
  }

  /// Processes every commit this device has missed, in order. A device too
  /// far behind (the server pruned what it needs) resets its copy of the group
  /// (keeping its cached messages) and rejoins, if still allowed, the next time
  /// it needs to; one removed from the group deletes the group and its cache.
  ///
  /// A commit that claims to be this device's own but is not the one it holds
  /// ([CryptoErrorKind.resyncRequired] — one it discarded after the server had
  /// taken it, or a forgery) means its copy can no longer follow the server's:
  /// it resets the copy (keeping the cache) and, when [rejoin], joins again by external commit
  /// straight away. A pass that moves the group no further throws
  /// (`group_stalled`) instead of asking for the same commits forever.
  ///
  /// A commit the core refuses for a member's changed identity takes this
  /// device out of the group: the core has already dropped it, keeping its
  /// cached messages, so this does not delete it again, and the error is
  /// rethrown. Joining again checks every member again, so it waits for
  /// [acceptChangedIdentity].
  ///
  /// A commit that cannot be processed at all — it does not decrypt, or a
  /// device it adds does not verify — is a broken group: with [generations]
  /// it is recovered from ([_recoverFromBroken]: rejoin once, else report it
  /// and move to a new generation) and this returns; without, it is rethrown.
  /// A sync that says the channel is in a newer generation drops this
  /// generation's copy and returns.
  ///
  /// A sync that comes back also settles a commit of this device's whose fate
  /// was unknown ([_unsettled]): the commits it brings are processed, which
  /// merges this device's own if it is among them and drops it for another's,
  /// and a log with nothing past this device's epoch proves the server never
  /// got it, so it is discarded.
  ///
  /// Returns whether [ownCommit] was among the commits processed, that is, the
  /// server did take it and this device merged it.
  Future<bool> _catchUp(
    String channelId, {
    bool rejoin = true,
    Uint8List? ownCommit,
  }) async {
    final generation = await _generation(channelId);
    final group = groupIdForChannel(channelId, generation);
    final connection = _connection;
    final missed = await _missedMessages(channelId, group, generation);
    void readUp() {
      if (missed.isEmpty && connection == _connection) _readUp.add(channelId);
    }

    var ownMerged = false;
    while (true) {
      // Before any commit moves the group past the keys they need.
      await _readMissed(channelId, group, missed);
      final local = await engine.epoch(group);
      final sync = await api.syncGroup(
        token,
        channelId,
        local,
        generation: generation,
      );
      final unsettled = _unsettled.remove(channelId);
      if (generations && sync.generation > generation) {
        // The group was reset; this generation's log is gone.
        debugPrint('channel groups: $channelId moved to a new generation');
        await _moveTo(channelId, sync.generation);
        return false;
      }
      if (sync.resyncRequired) {
        // The cached messages are the only copy of their plaintext; keep them.
        await engine.resetGroup(group);
        return false;
      }
      if (sync.commits.isEmpty) {
        if (unsettled) await engine.discardPendingCommit(group);
        readUp();
        return ownMerged;
      }

      for (final commit in sync.commits) {
        if (commit.epoch < await engine.epoch(group)) continue;
        final GroupEvent event;
        try {
          event = await engine.process(commit.message);
        } on CryptoException catch (e) {
          if (e.kind != CryptoErrorKind.resyncRequired) {
            if (!await engine.hasGroup(group)) {
              debugPrint('channel groups: left $channelId, commit refused: $e');
              _epochChanged(channelId);
              _noteIdentityChange(e, channelId, leftGroup: true);
            }
            if (!(generations && _unprocessable(e))) rethrow;
            debugPrint(
              'channel groups: $channelId cannot process the commit of '
              'epoch ${commit.epoch}: $e',
            );
            await _recoverFromBroken(
              channelId,
              generation,
              commit.epoch,
              commit.message,
              rejoin: rejoin,
            );
            return false;
          }
          debugPrint('channel groups: $channelId fell out of sync: $e');
          await engine.resetGroup(group);
          _epochChanged(channelId);
          if (rejoin) await _ensureJoined(channelId, rejoin: false);
          return false;
        }
        if (ownCommit != null && listEquals(commit.message, ownCommit)) {
          ownMerged = true;
        }
        if (event is GroupMembershipChanged && event.removedSelf) {
          // Out of the channel's group: its history goes, in every
          // generation this device kept any of.
          for (var old = 0; old <= generation; old++) {
            await engine.deleteGroup(groupIdForChannel(channelId, old));
          }
          _epochChanged(channelId);
          return false;
        }
        await _readMissed(channelId, group, missed);
      }
      _epochChanged(channelId);
      final reached = await engine.epoch(group);
      if (reached >= sync.epoch) {
        readUp();
        return ownMerged;
      }
      if (reached <= local) {
        throw const ApiException(
          0,
          'group_stalled',
          'Catching up on the channel\'s encryption group made no progress.',
        );
      }
    }
  }

  // ── Reconciling ──

  Future<void> _reconcileLater(String channelId) async {
    // Everyone in the group hears the same event; a random pause keeps most
    // of them from racing to commit the same change.
    await Future<void>.delayed(
      Duration(milliseconds: 200 + _random.nextInt(1800)),
    );
    if (_disposed) return;
    await _serial(() async {
      if (await engine.hasGroup(await _groupId(channelId))) {
        await _catchUp(channelId);
        await _reconcile(channelId);
      }
    });
  }

  /// Commits the difference between the group and the roster.
  Future<void> _reconcile(String channelId) async {
    for (var attempt = 0; attempt < _commitAttempts; attempt++) {
      final group = await _groupId(channelId);
      if (!await engine.hasGroup(group)) return;

      final roster = (await api.roster(token, channelId)).toSet();
      final members = await engine.members(group);
      final present = {
        for (final m in members)
          DeviceRef(userId: m.userId, deviceId: m.deviceId),
      };

      final stale = [
        for (final m in members)
          if (!roster.contains(
                DeviceRef(userId: m.userId, deviceId: m.deviceId),
              ) &&
              m.deviceId != self.deviceId)
            m.leafIndex,
      ];
      final missing = roster
          .where((d) => !present.contains(d) && d != self)
          .toList();

      try {
        if (stale.isNotEmpty) {
          final commit = await engine.removeMembers(group, stale);
          await _submit(channelId, commit);
          continue; // Re-read: the removal may be all that was needed.
        }
        if (missing.isEmpty) return;

        final packages = await api.claimKeyPackages(token, channelId, missing);
        // Devices with no key package left join by themselves when they
        // next open the channel.
        final commit = await _addAll(group, packages);
        if (commit == null) return;
        await _submit(channelId, commit.commit, recipients: commit.recipients);
        return;
      } on _CommitLost {
        await _catchUp(channelId);
      } on ApiException catch (e) {
        // A device we meant to add was revoked, or lost access, between the
        // roster being read and the commit arriving; the server will not
        // welcome it. The commit is already discarded: re-read and retry.
        if (e.code != 'not_allowed_in_group') rethrow;
      }
    }
  }

  /// Commits adding the devices of [packages]. A user whose key package fails
  /// its checks — a changed identity key, most often — is left out, so one
  /// such user does not keep everybody else out of the group; their safety
  /// number change is theirs to resolve.
  Future<({GroupCommit commit, List<DeviceRef> recipients})?> _addAll(
    Uint8List group,
    Map<DeviceRef, Uint8List> packages,
  ) async {
    final candidates = Map.of(packages);
    while (candidates.isNotEmpty) {
      try {
        final commit = await engine.addMembers(
          group,
          candidates.values.toList(),
        );
        return (commit: commit, recipients: candidates.keys.toList());
      } on CryptoException catch (e) {
        debugPrint('channel groups: not adding ${e.userId ?? 'devices'}: $e');
        final userId = e.userId;
        if (userId == null) return null;
        candidates.removeWhere((device, _) => device.userId == userId);
      }
    }
    return null;
  }

  /// Submits [commit]; merges it if accepted, discards it and throws
  /// [_CommitLost] if another commit won the epoch.
  ///
  /// Any other refusal discards it and is rethrown. A network failure is not a
  /// refusal: the server may have appended the commit before the answer was
  /// lost, and a discarded commit that the server took comes back as an echo
  /// this device can no longer follow (a resync, rejoining and losing the
  /// messages in between). So it stays pending until the log says what became of
  /// it ([_settle]).
  Future<void> _submit(
    String channelId,
    GroupCommit commit, {
    List<DeviceRef> recipients = const [],
  }) async {
    final group = await _groupId(channelId);
    try {
      await api.submitCommit(
        token,
        channelId,
        commit.commit,
        welcome: commit.welcome,
        welcomeRecipients: recipients,
      );
    } on ApiException catch (e) {
      if (e.isNetworkError) {
        await _settle(channelId, commit, e);
        return;
      }
      await engine.discardPendingCommit(group);
      if (e.code == 'epoch_conflict') throw const _CommitLost();
      rethrow;
    }
    await engine.mergePendingCommit(group);
    _epochChanged(channelId);
    await _publishGroupInfo(channelId);
  }

  /// [commit] was submitted and the network failed, so the server may or may
  /// not have it. Syncs, which answers: returns if the server had it and this
  /// device merged it, throws [_CommitLost] if another commit took the epoch
  /// (this device followed it, and its own is gone), and throws [cause] if the
  /// server never got it (the commit is discarded) or the group could not be
  /// checked. When the sync cannot run either, the commit stays pending and
  /// [_unsettled] makes the next successful sync decide.
  ///
  /// No new commit is made on the channel while one is pending and unsettled:
  /// every way to make one syncs first, which settles it or throws.
  Future<void> _settle(
    String channelId,
    GroupCommit commit,
    ApiException cause,
  ) async {
    final group = await _groupId(channelId);
    final before = await engine.epoch(group);
    _unsettled.add(channelId);
    final bool merged;
    try {
      // Not rejoining: a group that cannot follow the log is reset, and the
      // next use joins it again, as it would if this had not happened.
      merged = await _catchUp(
        channelId,
        rejoin: false,
        ownCommit: commit.commit,
      );
    } on ApiException catch (e) {
      debugPrint('channel groups: $channelId commit left pending: $e');
      throw cause;
    }
    if (merged) {
      await _publishGroupInfo(channelId);
      return;
    }
    if (await engine.hasGroup(group) && await engine.epoch(group) > before) {
      throw const _CommitLost();
    }
    throw cause;
  }

  Future<void> _publishGroupInfo(String channelId) async {
    try {
      await api.putGroupInfo(
        token,
        channelId,
        await engine.groupInfo(await _groupId(channelId)),
      );
    } on ApiException catch (e) {
      // Somebody committed again already; their group info will do.
      if (e.code != 'epoch_conflict') rethrow;
    }
  }

  // ── Welcomes and key packages ──

  Future<void> _processWelcomes() async {
    final welcomes = await api.welcomes(token);
    if (welcomes.isEmpty) return;

    final done = <String>[];
    for (final welcome in welcomes) {
      try {
        final group = await _groupId(welcome.channelId);
        if (!await engine.hasGroup(group)) {
          final joined = await engine.joinFromWelcome(welcome.welcome);
          if (await _isCurrentGroup(welcome.channelId, joined)) {
            await _catchUp(welcome.channelId, rejoin: false);
          } else {
            // Into a generation the channel has left, or another group
            // altogether: not one to stay in.
            debugPrint(
              'channel groups: welcome to ${welcome.channelId} '
              'is not for its current group',
            );
            await engine.resetGroup(joined);
          }
        }
      } on CryptoException catch (e) {
        // A Welcome this device cannot use (its key package was spent, or a
        // member's identity check failed) is dropped; joining by external
        // commit remains.
        debugPrint('channel groups: welcome to ${welcome.channelId}: $e');
      }
      done.add(welcome.welcomeId);
    }
    await api.ackWelcomes(token, done);
  }

  /// Whether [groupId] is the channel's group in its current generation —
  /// asking the server again before saying no, since a Welcome may be the
  /// first this device hears of a new one.
  Future<bool> _isCurrentGroup(String channelId, Uint8List groupId) async {
    if (listEquals(groupId, await _groupId(channelId))) return true;
    if (!generations) return false;
    await _moveTo(channelId, await api.groupGeneration(token, channelId));
    return listEquals(groupId, await _groupId(channelId));
  }

  /// Uploads key packages when fewer than [_keyPackageLow] are left, so
  /// others can add this device while it is offline.
  Future<void> topUpKeyPackages() async {
    final count = await api.keyPackageCount(token);
    if (count >= _keyPackageLow) return;
    final fresh = await engine.generateKeyPackages(_keyPackageTarget - count);
    final lastResort = await engine.generateKeyPackages(1, lastResort: true);
    await api.uploadKeyPackages(token, fresh, lastResort: lastResort.single);
  }

  Future<void> _pause() =>
      Future<void>.delayed(Duration(milliseconds: 100 + _random.nextInt(400)));
}

/// A member's identity key did not match the one this device pinned for
/// them, met in [channelId]. [leftGroup]: it took this device out of the
/// channel's group (their commit was refused, or joining was), which
/// [ChannelGroups.acceptChangedIdentity] joins again; otherwise a message of
/// theirs is held until then.
@immutable
class IdentityChange {
  const IdentityChange({
    required this.userId,
    required this.channelId,
    required this.leftGroup,
    this.pinnedKey,
    this.presentedKey,
  });

  final String userId;
  final String channelId;
  final bool leftGroup;

  /// The key this device had pinned for them, and the one they presented
  /// (what [ChannelGroups.acceptChangedIdentity] takes). Null when the core
  /// gave none.
  final Uint8List? pinnedKey;
  final Uint8List? presentedKey;
}

class _CommitLost implements Exception {
  const _CommitLost();
}
