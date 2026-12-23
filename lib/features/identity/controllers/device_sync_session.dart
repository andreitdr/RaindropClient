import 'dart:async';

import 'package:fixnum/fixnum.dart';
import 'package:flutter/foundation.dart';

import '../../../core/crypto/synced_store.dart';
import '../../../core/network/grpc/protocol.dart' as pb;
import '../../../core/sync/sync_link.dart';
import '../models/sync_peers.dart';

/// What a [DeviceSyncSession] needs of this device: who it syncs with, its
/// vault and its stores. Any of it may throw [SyncLinkClosed], which ends the
/// session: this device is no longer the one the other was talking to.
abstract interface class DeviceSyncHost {
  /// The public sync key this device proved to the other.
  Uint8List get ownKey;

  /// What this device says of itself, with the ticket for the other device when
  /// it has one.
  Future<pb.SyncHello> hello(Uint8List peerKey);

  /// Whether this device may show its part of the number to [peerKey] now. When
  /// not, the session ends without showing it.
  bool mayReveal(Uint8List peerKey);

  /// Whether the device with [peerKey] is approved: already, or by the ticket
  /// it shows.
  Future<bool> admit(Uint8List peerKey, pb.SyncHello hello);

  Future<pb.SyncPeers> peers();

  /// Takes in what the device with [peerKey], which the connection proved, says
  /// of the person's other devices.
  Future<void> learnPeers(Uint8List peerKey, pb.SyncPeers peers);

  Future<Uint8List> vault();

  /// Takes the other device's vault on. Returns whether this device's says
  /// more than it does.
  Future<bool> takeVault(Uint8List vault);

  /// The stores open to syncing, by account id.
  Future<Map<String, SyncedStore>> stores();

  SyncLimits limits();
}

/// Where a [DeviceSyncSession] has got to.
enum DeviceSyncStage {
  /// The connection is up; nobody has said who they are yet.
  greeting,

  /// The other device is not approved here.
  waitingHere,

  /// It is approved here, and this one is not approved there.
  waitingThere,

  /// Taking in what the other device has.
  copying,

  /// Both hold the same.
  upToDate,
}

/// One conversation with another of the person's devices, over an open
/// [SyncLink] (`RaindropProto/raindrop/v1/device_sync.proto`).
///
/// **Nothing is said to a device that is not approved**, beyond a greeting, its
/// part of the [checkNumber] and that it is refused, and nothing else it says
/// is listened to. Each side decides that for itself, and either may decide
/// later ([approve]): the first list of devices from one that had refused this
/// device is answered with everything once more, since what was sent before the
/// other side approved this one went unheard.
///
/// After that each side tells the other what it has, and takes what it
/// lacks by itself: the devices the person approved, the vault, then each
/// server's store, one step at a time ([SyncedStore]). Whatever changes later
/// is announced within [announceInterval].
class DeviceSyncSession {
  DeviceSyncSession({
    required this.link,
    required this.host,
    this.onChanged,
    this.onApplied,
    this.announceInterval = const Duration(seconds: 2),
    this.requestTimeout = const Duration(seconds: 60),
  });

  static const protocolVersion = 1;

  final SyncLink link;
  final DeviceSyncHost host;

  /// Called whenever [stage], [installId] or the progress changed.
  final void Function()? onChanged;

  /// Called after each step that changed a store.
  final void Function(String accountId, SyncOutcome outcome)? onApplied;

  final Duration announceInterval;
  final Duration requestTimeout;

  /// With nothing new to say, something is said this often all the same, and a
  /// connection nothing is heard over for [silenceLimit] is given up: a device
  /// that leaves the network does not say so. One that is not approved hears
  /// that again, or the number would change while the person compares it.
  static const heartbeat = Duration(seconds: 30);
  static const silenceLimit = Duration(seconds: 100);

  DeviceSyncStage _stage = DeviceSyncStage.greeting;
  DeviceSyncStage get stage => _stage;

  /// The other device, as it introduced itself.
  String? installId;
  String? deviceName;

  /// This side's part in the number, and what the other bound itself to before
  /// it was told that.
  final _nonce = newSyncNonce();
  Uint8List? _commitment;

  /// What the person compares before they approve the other device
  /// ([syncCheckNumber]). Null until both sides have shown their part.
  String? get checkNumber => _checkNumber;
  String? _checkNumber;

  bool _admitted = false;
  bool _refusedThere = false;
  bool _ended = false;

  /// What the other device has, by account id.
  Map<String, pb.SyncStore> _theirs = const {};

  /// The heads it was last told of, by account id.
  final _announced = <String, int>{};
  Uint8List? _sentVault;

  /// How much of what the other device has was looked at, over every server.
  /// Counted in log entries, not messages.
  int done = 0;
  int total = 0;

  /// Messages taken in over this connection.
  int messages = 0;

  /// How far the other device has read each store here, and how far each goes:
  /// the same seen from this side.
  final _given = <String, ({int at, int head})>{};

  int get given => _given.values.fold(0, (sum, store) => sum + store.at);
  int get toGive => _given.values.fold(0, (sum, store) => sum + store.head);

  /// Whether the other device says it has taken in all there is here.
  bool get gaveEverything => _caughtUpThere;
  bool _caughtUpThere = false;

  /// Whether this one has taken in all there is there, and what it last said of
  /// that.
  bool _caughtUp = false;
  bool _saidCaughtUp = false;

  int _requests = 0;
  final _waiting = <int, Completer<Uint8List?>>{};
  Timer? _announcer;
  Timer? _refuser;
  Timer? _silence;
  DateTime _spokeAt = DateTime.now();
  bool _pulling = false;
  bool _pullAgain = false;
  bool _sharingPeers = false;
  bool _sharePeersAgain = false;

  bool get isAdmitted => _admitted;

  /// Whether the other device ended this without a word, after it had proved
  /// its key and been greeted. That is what a device does to a key that was
  /// removed for good, and all it lets that one know; a connection that breaks
  /// early looks the same, so once says little.
  bool get turnedAway => _turnedAway;
  bool _turnedAway = false;

  /// Runs until the connection ends.
  Future<void> run() async {
    var greets = false;
    // Nobody here ended it, and nothing was heard.
    void endedThere() => _turnedAway = greets && !_ended && _commitment == null;
    try {
      _listenedTo();
      final hello = await host.hello(link.peerKey)
        ..checkCommitment = syncCheckCommitment(
          from: host.ownKey,
          to: link.peerKey,
          nonce: _nonce,
        );
      greets = true;
      await _send(pb.DeviceSyncFrame(hello: hello));
      await for (final bytes in link.frames) {
        // What it said before it was cut off is not listened to any more.
        if (_ended) break;
        _listenedTo();
        await _take(bytes);
      }
      endedThere();
    } on SyncLinkClosed {
      endedThere();
    } on Object catch (e) {
      debugPrint('device sync: $e');
    } finally {
      await close();
    }
  }

  void _listenedTo() {
    _silence?.cancel();
    if (!_ended) _silence = Timer(silenceLimit, () => unawaited(close()));
  }

  Future<void> close() async {
    if (_ended) return;
    _ended = true;
    _silence?.cancel();
    _announcer?.cancel();
    _refuser?.cancel();
    for (final waiting in _waiting.values) {
      waiting.complete(null);
    }
    _waiting.clear();
    await link.close();
  }

  /// The person approved the other device while it was connected.
  Future<void> approve() async {
    if (_admitted || _ended) return;
    _admitted = true;
    // One that has not said who it is yet is told everything once it does.
    if (_commitment != null) await _quietly(_tellEverything);
  }

  /// This device's vault may have changed.
  Future<void> shareVault() async {
    if (!_admitted || _ended) return;
    await _quietly(() async {
      final vault = await host.vault();
      if (listEquals(vault, _sentVault)) return;
      _sentVault = vault;
      await _send(pb.DeviceSyncFrame(vault: pb.SyncVault(vault: vault)));
    });
  }

  /// The devices approved here changed. However often they do while the other
  /// device is slow to read, one more list waits for it, not one for each.
  Future<void> sharePeers() async {
    if (!_admitted || _ended) return;
    if (_sharingPeers) {
      _sharePeersAgain = true;
      return;
    }
    _sharingPeers = true;
    await _quietly(() async {
      do {
        _sharePeersAgain = false;
        await _send(pb.DeviceSyncFrame(peers: await host.peers()));
      } while (_sharePeersAgain);
    });
    _sharingPeers = false;
  }

  /// This device now has servers, or takes messages, it did not before.
  Future<void> compareAgain() async {
    if (!_admitted || _ended) return;
    await _quietly(_announce);
    unawaited(_pull());
  }

  Future<void> _quietly(Future<void> Function() work) async {
    try {
      await work();
    } on SyncLinkClosed {
      // run() ends by itself.
    } on Object catch (e) {
      debugPrint('device sync: $e');
    }
  }

  Future<void> _send(pb.DeviceSyncFrame frame) =>
      link.send(frame.writeToBuffer());

  // ── What the other device says ──

  Future<void> _take(Uint8List bytes) async {
    final pb.DeviceSyncFrame frame;
    try {
      frame = pb.DeviceSyncFrame.fromBuffer(bytes);
    } on Object {
      throw const FormatException('a frame that is not one');
    }
    switch (frame.whichFrame()) {
      case pb.DeviceSyncFrame_Frame.hello:
        await _greeted(frame.hello);
      case pb.DeviceSyncFrame_Frame.reveal:
        _revealed(_bytes(frame.reveal.nonce));
      case pb.DeviceSyncFrame_Frame.refused:
        if (_refusedThere) break; // Only to say that it is still there.
        _refusedThere = true;
        _setStage();
      case pb.DeviceSyncFrame_Frame.notSet:
        break; // From a newer build.
      case _ when !_admitted:
        break;
      case pb.DeviceSyncFrame_Frame.peers:
        // It approved this device since: what it was told before went unheard.
        final again = _refusedThere;
        _refusedThere = false;
        await host.learnPeers(link.peerKey, frame.peers);
        if (again) await _tellEverything();
      case pb.DeviceSyncFrame_Frame.vault:
        final ours = await host.takeVault(_bytes(frame.vault.vault));
        if (ours) await shareVault();
      case pb.DeviceSyncFrame_Frame.stores:
        _theirs = {for (final s in frame.stores.stores) s.accountId: s};
        if (_caughtUpThere != frame.stores.caughtUp) {
          _caughtUpThere = frame.stores.caughtUp;
          onChanged?.call();
        }
        unawaited(_pull());
      case pb.DeviceSyncFrame_Frame.pull:
        await _answerPull(frame.pull);
      case pb.DeviceSyncFrame_Frame.want:
        await _answerWant(frame.want);
      case pb.DeviceSyncFrame_Frame.offer:
        _answered(
          frame.offer.requestId,
          frame.offer.hasOffer() ? _bytes(frame.offer.offer) : null,
        );
      case pb.DeviceSyncFrame_Frame.records:
        _answered(
          frame.records.requestId,
          frame.records.hasRecords() ? _bytes(frame.records.records) : null,
        );
    }
  }

  Future<void> _greeted(pb.SyncHello hello) async {
    // With another commitment it could choose again, knowing this side's part.
    if (_commitment != null) throw const FormatException('a second greeting');
    if (hello.version != protocolVersion) {
      debugPrint('device sync: the other device speaks ${hello.version}');
      await close();
      return;
    }
    final commitment = _bytes(hello.checkCommitment);
    if (commitment.length != syncCheckLength) {
      throw const FormatException('a greeting without a commitment');
    }
    // Before it is shown anything of this device, or this one anything of it.
    if (!host.mayReveal(link.peerKey)) throw const SyncLinkClosed();
    _commitment = commitment;
    installId = hello.installId;
    deviceName = hello.deviceName;
    // Not before: the other side is bound to its own part from here on.
    await _send(pb.DeviceSyncFrame(reveal: pb.SyncReveal(nonce: _nonce)));
    if (_admitted) {
      await _tellEverything();
    } else {
      await _decide(hello);
    }
  }

  /// The other side's part in the number, which has to be the one it bound
  /// itself to.
  void _revealed(Uint8List nonce) {
    final commitment = _commitment;
    if (commitment == null || _checkNumber != null) {
      throw const FormatException('a nonce out of turn');
    }
    if (nonce.length != syncCheckLength ||
        !listEquals(
          commitment,
          syncCheckCommitment(
            from: link.peerKey,
            to: host.ownKey,
            nonce: nonce,
          ),
        )) {
      throw const FormatException('a nonce the other device did not commit to');
    }
    _checkNumber = syncCheckNumber(
      ownKey: host.ownKey,
      ownNonce: _nonce,
      peerKey: link.peerKey,
      peerNonce: nonce,
    );
    onChanged?.call();
  }

  /// Lets the other device in if it is approved here, and refuses it if not.
  /// That is looked up again for as long as it is refused, since one of the
  /// person's other devices may vouch for it meanwhile.
  Future<void> _decide(pb.SyncHello hello) async {
    final approved = await host.admit(link.peerKey, hello);
    // By the person, meanwhile: [approve] told it everything.
    if (_admitted || _ended) return;
    if (approved) {
      _admitted = true;
      await _tellEverything();
      return;
    }
    await _send(pb.DeviceSyncFrame(refused: pb.SyncRefused()));
    if (_ended || _refuser != null) return;
    _refuser = Timer.periodic(heartbeat, (timer) {
      if (_admitted) return timer.cancel();
      unawaited(_quietly(() => _decide(hello)));
    });
    _setStage();
  }

  Future<void> _tellEverything() async {
    await _send(pb.DeviceSyncFrame(peers: await host.peers()));
    _sentVault = await host.vault();
    await _send(pb.DeviceSyncFrame(vault: pb.SyncVault(vault: _sentVault)));
    _announced.clear();
    _given.clear();
    _caughtUp = false;
    _caughtUpThere = false;
    await _announce(always: true);
    // Closed while it was telling: close() has already cancelled the timer
    // it would otherwise leave running for ever.
    if (_ended) return;
    _announcer ??= Timer.periodic(
      announceInterval,
      (_) => unawaited(_quietly(_announce)),
    );
    _setStage();
  }

  /// Says what this device has, when there is something new.
  Future<void> _announce({bool always = false}) async {
    if (_ended) return;
    final stores = <pb.SyncStore>[];
    var changed = always || _caughtUp != _saidCaughtUp;
    for (final entry in (await host.stores()).entries) {
      try {
        final head = await entry.value.syncHead();
        if (_announced[entry.key] != head) {
          changed = true;
          _announced[entry.key] = head;
        }
        stores.add(
          pb.SyncStore(
            accountId: entry.key,
            storeId: await entry.value.syncStoreId(),
            head: Int64(head),
          ),
        );
      } on Object catch (e) {
        // Closed: its server is being removed.
        debugPrint('device sync: ${entry.key}: $e');
      }
    }
    final now = DateTime.now();
    if (changed || now.difference(_spokeAt) >= heartbeat) {
      _spokeAt = now;
      _saidCaughtUp = _caughtUp;
      await _send(
        pb.DeviceSyncFrame(
          stores: pb.SyncStores(stores: stores, caughtUp: _caughtUp),
        ),
      );
    }
  }

  // ── What it asks for ──

  Future<void> _answerPull(pb.SyncPull pull) async {
    final answer = pb.SyncOffer(requestId: pull.requestId);
    final after = pull.after.toInt();
    await _fromStore(pull.accountId, (store) async {
      final offer = await store.syncOffer(after, host.limits().now);
      answer.offer = offer.bytes;
      final head = await store.syncHead();
      // Asked for the last of it: taken as given.
      _given[pull.accountId] = (at: offer.more ? after : head, head: head);
      onChanged?.call();
    });
    await _send(pb.DeviceSyncFrame(offer: answer));
  }

  Future<void> _answerWant(pb.SyncWant want) async {
    final answer = pb.SyncRecords(requestId: want.requestId);
    await _fromStore(want.accountId, (store) async {
      answer.records = await store.syncRecords(_bytes(want.want));
    });
    await _send(pb.DeviceSyncFrame(records: answer));
  }

  /// A store that is not there, or cannot answer, leaves the answer empty.
  Future<void> _fromStore(
    String accountId,
    Future<void> Function(SyncedStore store) read,
  ) async {
    final store = (await host.stores())[accountId];
    if (store == null) return;
    try {
      await read(store);
    } on Object catch (e) {
      debugPrint('device sync: $accountId: $e');
    }
  }

  // ── What this device asks for ──

  /// Takes in whatever the other device has that this one has not looked at.
  Future<void> _pull() async {
    if (_pulling) {
      _pullAgain = true;
      return;
    }
    _pulling = true;
    var finished = false;
    try {
      do {
        _pullAgain = false;
        final stores = await host.stores();
        done = 0;
        total = 0;
        final from = <String, int>{};
        for (final theirs in _theirs.values) {
          final store = stores[theirs.accountId];
          if (store == null) continue;
          await _withStore(theirs.accountId, () async {
            final at = await store.syncReceived(
              link.peerKey,
              _bytes(theirs.storeId),
            );
            from[theirs.accountId] = at;
            final head = theirs.head.toInt();
            // A head below the position is a store that went back to an older
            // copy: it is read in full.
            if (head < at) {
              total += head;
            } else {
              total += head - at;
            }
          });
        }
        _setStage();
        for (final entry in from.entries) {
          final theirs = _theirs[entry.key];
          if (_ended || theirs == null) break;
          await _withStore(
            entry.key,
            () => _pullStore(theirs, stores[entry.key]!, entry.value),
          );
        }
      } while (_pullAgain && !_ended);
      finished = true;
    } on SyncLinkClosed {
      // run() ends by itself.
    } finally {
      _pulling = false;
      _caughtUp = finished;
      done = 0;
      total = 0;
      if (!_ended) {
        _setStage();
        unawaited(_quietly(_announce));
      }
    }
  }

  /// A store that was closed under this (its server was removed), or that would
  /// not take what came, does not keep the others from going on. The next
  /// announcement tries it again.
  Future<void> _withStore(
    String accountId,
    Future<void> Function() work,
  ) async {
    try {
      await work();
    } on SyncLinkClosed {
      rethrow;
    } on Object catch (e) {
      debugPrint('device sync: $accountId: $e');
    }
  }

  /// How many times a step may find the positions forgotten under it before a
  /// pull gives the store up until the next announcement.
  static const maxRestarts = 3;

  Future<void> _pullStore(
    pb.SyncStore theirs,
    SyncedStore store,
    int from,
  ) async {
    final head = theirs.head.toInt();
    var at = from;
    // A head below the position means the other store went back to an older
    // copy and gives positions out again: read it from the start. That step is
    // taken even when the head is 0, so that the position settles at the head
    // and this is not done again at the next announcement.
    var fresh = head < at;
    if (fresh) at = 0;
    var restarts = 0;
    while (!_ended && (head > at || fresh)) {
      fresh = false;
      final offer = await _ask(
        (id) => pb.DeviceSyncFrame(
          pull: pb.SyncPull(
            requestId: id,
            accountId: theirs.accountId,
            after: Int64(at),
          ),
        ),
      );
      if (offer == null) return;
      final want = await store.syncWant(offer, host.limits());
      final records = want == null
          ? null
          : await _ask(
              (id) => pb.DeviceSyncFrame(
                want: pb.SyncWant(
                  requestId: id,
                  accountId: theirs.accountId,
                  want: want,
                ),
              ),
            );
      if (want != null && records == null) return;
      final outcome = await store.syncApply(
        link.peerKey,
        offer,
        records,
        host.limits(),
      );
      messages += outcome.messages;
      // Progress only goes forward, whatever the position did.
      if (outcome.received > at) done += outcome.received - at;
      if (done > total) total = done;
      if (outcome.changedAnything) onApplied?.call(theirs.accountId, outcome);
      onChanged?.call();
      // A step that gets nowhere would be taken for ever.
      if (outcome.received == at) return;
      if (outcome.received < at) {
        // The positions were forgotten while the step was under way (the
        // core applied it all the same): go on from what is kept, but only a
        // few times, so that an odd peer cannot keep this going.
        if (!outcome.more || ++restarts > maxRestarts) return;
      } else if (!outcome.more) {
        return;
      }
      at = outcome.received;
    }
  }

  Future<Uint8List?> _ask(pb.DeviceSyncFrame Function(int id) request) async {
    final id = ++_requests;
    final answer = _waiting[id] = Completer<Uint8List?>();
    await _send(request(id));
    return answer.future.timeout(
      requestTimeout,
      onTimeout: () {
        unawaited(close());
        throw const SyncLinkClosed();
      },
    );
  }

  void _answered(int id, Uint8List? answer) =>
      _waiting.remove(id)?.complete(answer);

  void _setStage() {
    _stage = !_admitted
        ? (installId == null
              ? DeviceSyncStage.greeting
              : DeviceSyncStage.waitingHere)
        : _refusedThere
        ? DeviceSyncStage.waitingThere
        : !_caughtUp || (_pulling && total > 0)
        ? DeviceSyncStage.copying
        : DeviceSyncStage.upToDate;
    onChanged?.call();
  }
}

Uint8List _bytes(List<int> bytes) =>
    bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
