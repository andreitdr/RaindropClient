import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fixnum/fixnum.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/crypto/device_channel.dart';
import '../../../core/crypto/synced_store.dart';
import '../../../core/network/grpc/protocol.dart' as pb;
import '../../../core/platform/app_lifecycle.dart';
import '../../../core/platform/platform_info.dart';
import '../../../core/storage/identity_store.dart';
import '../../../core/sync/local_network.dart';
import '../../../core/sync/peer_discovery.dart';
import '../../../core/sync/sync_link.dart';
import '../../../core/theme/theme_controller.dart';
import '../../chat/controllers/chat_controller.dart';
import '../../chat/controllers/message_janitor.dart';
import '../../members/controllers/profiles.dart';
import '../../security/controllers/device_setup_controller.dart';
import '../../servers/controllers/servers_controller.dart';
import '../models/sync_peers.dart';
import '../models/vault.dart';
import 'app_lock.dart';
import 'device_sync_session.dart';
import 'identity_controller.dart';
import 'pairing.dart';
import 'vault_sync.dart';

/// How this device finds the person's others. Tests put their own here.
final peerDiscoveryProvider = Provider<PeerDiscovery>(
  (ref) => BonsoirPeerDiscovery(),
);

/// How this device dials. Tests put their own here, so that nothing is
/// reached for real.
final syncDiallerProvider =
    Provider<
      Future<TcpSyncLink> Function(
        InternetAddress address,
        int port, {
        required Uint8List root,
        required Uint8List key,
      })
    >((ref) => TcpSyncLink.dial);

/// The time the back-off goes by. Tests move it instead of waiting.
final syncClockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

/// What is known of an address that led nowhere.
class _Backoff {
  _Backoff(this.tried, this.at, this.after);

  /// When it was last dialled, so that old ones are forgotten.
  final DateTime tried;

  /// Not dialled before this.
  final DateTime at;
  final Duration after;
}

/// Another device of the person's, as [DeviceSyncState] shows it while it is
/// connected.
@immutable
class ConnectedDevice {
  const ConnectedDevice({
    required this.installId,
    required this.deviceName,
    required this.publicKey,
    required this.stage,
    this.checkNumber,
    this.done = 0,
    this.total = 0,
    this.messages = 0,
    this.given = 0,
    this.toGive = 0,
    this.gaveEverything = false,
  });

  final String installId;
  final String deviceName;
  final Uint8List publicKey;
  final DeviceSyncStage stage;

  /// What the person compares before they approve it ([syncCheckNumber]): of
  /// this connection only, and null until it can be relied on.
  final String? checkNumber;

  /// How much of what it has was looked at, and how much there is.
  final int done;
  final int total;

  /// Messages taken from it since the app started.
  final int messages;

  /// The same from its side: how much of what is here it has looked at.
  final int given;
  final int toGive;
  final bool gaveEverything;
}

@immutable
class DeviceSyncState {
  const DeviceSyncState({
    this.looking = false,
    this.unavailable = false,
    this.approved = const {},
    this.removed = const {},
    this.connected = const {},
    this.turnedAwayBy = const {},
    this.lastSynced = const {},
    this.arriving,
  });

  /// Whether this device is on the network for the person's others to find.
  final bool looking;

  /// Whether the system would not let it look: no DNS-SD service, or the
  /// person said no to the local network.
  final bool unavailable;

  /// The devices it syncs with, by install id.
  final Map<String, SyncPeer> approved;

  /// The install ids this device knows were removed, by whichever of the two
  /// ways: removed here, heard from an approved device, or in the vault. It
  /// stays when the device is approved again.
  final Set<String> removed;

  /// Whether the device with [installId] was removed before. Not whether it is
  /// banned: one that the vault alone removed connects and can be approved by
  /// its number, while a banned one is closed before it says who it is, so only
  /// the first can show up in [connectedAs].
  bool wasRemoved(String installId) => removed.contains(installId);

  /// The devices connected right now, approved or not, by the public key each
  /// proved (base64), never by the install id it says it has: any device that
  /// holds the root can say it is the person's laptop. Read it through
  /// [connectionOf] and [connectedAs].
  final Map<String, ConnectedDevice> connected;

  /// The connection of the approved device with [installId], by the key it was
  /// approved with. Null when it is not connected, whatever else says it is.
  ConnectedDevice? connectionOf(String installId) {
    final key = approved[installId]?.publicKey;
    return key == null ? null : connected[base64.encode(key)];
  }

  /// The connections that are not approved and say that they are [installId]:
  /// what a person approving that device has to choose from, and watch.
  List<ConnectedDevice> connectedAs(String installId) => [
    for (final device in connected.values)
      if (device.installId == installId && !_isApproved(device.publicKey))
        device,
  ];

  bool _isApproved(Uint8List key) =>
      approved.values.any((peer) => listEquals(peer.publicKey, key));

  /// The keys (base64) of approved devices that keep ending the connection
  /// without a word ([DeviceSyncSession.turnedAway]). Read it through
  /// [turnsAway].
  final Set<String> turnedAwayBy;

  /// Whether the approved device with [installId] no longer lets this one in:
  /// this one was removed there, or on another device that it heard it from.
  /// Nobody tells a removed device so, it is seen from what the other does.
  bool turnsAway(String installId) {
    final key = approved[installId]?.publicKey;
    return key != null && turnedAwayBy.contains(base64.encode(key));
  }

  /// When each was last level with this one, by the install id it was
  /// approved under.
  final Map<String, DateTime> lastSynced;

  /// The install id of the device this one was just paired by and is getting
  /// its history from, until it has it or the person looked away.
  final String? arriving;

  DeviceSyncState copyWith({
    bool? looking,
    bool? unavailable,
    Map<String, SyncPeer>? approved,
    Set<String>? removed,
    Map<String, ConnectedDevice>? connected,
    Set<String>? turnedAwayBy,
    Map<String, DateTime>? lastSynced,
    String? arriving,
    bool clearArriving = false,
  }) => DeviceSyncState(
    looking: looking ?? this.looking,
    unavailable: unavailable ?? this.unavailable,
    approved: approved ?? this.approved,
    removed: removed ?? this.removed,
    connected: connected ?? this.connected,
    turnedAwayBy: turnedAwayBy ?? this.turnedAwayBy,
    lastSynced: lastSynced ?? this.lastSynced,
    arriving: clearArriving ? null : arriving ?? this.arriving,
  );
}

/// Keeps the person's paired devices the same by having them talk to each
/// other directly, whenever two of them are on one network. Watched once by
/// the app's root.
final deviceSyncProvider =
    NotifierProvider<DeviceSyncController, DeviceSyncState>(
      DeviceSyncController.new,
    );

/// Looks for the person's other devices and runs a [DeviceSyncSession] with
/// each one found.
///
/// It is on the network only while there is a reason to be ([_wanted]): the app
/// is unlocked, on screen on a phone (which stops an app that is not), and
/// there is a device to sync with or one being looked for. So the system's
/// question about the local network comes when the person pairs a device, not
/// when they first open the app.
///
/// Two devices find and connect to each other at once, so there may be two
/// connections for a moment. Both keep the one made by the device whose key
/// sorts first, if it is there; a firewall that lets nothing in on one side
/// leaves the other, which is as good.
class DeviceSyncController extends Notifier<DeviceSyncState> {
  static const _store = IdentityStore();
  static const _tick = Duration(seconds: 5);
  static const _retryAtMost = Duration(minutes: 1);

  /// For an address that answered the connection but failed the handshake.
  static const _answeredFirst = Duration(minutes: 1);
  static const _answeredAtMost = Duration(minutes: 10);

  /// An address not dialled for this long is forgotten, and no more than
  /// [_maxRecords] are kept: names and addresses are chosen by whoever
  /// announces them.
  static const _forgetAfter = Duration(minutes: 15);
  static const _maxRecords = 128;

  /// Dials at once, over all names.
  static const _maxDials = 4;
  static const _maxUnapproved = 4;

  /// How long the number of a connection that the other of the two would
  /// replace is held back, so that it does not change under the person's eyes.
  static const _otherComesWithin = Duration(seconds: 2);

  /// How many times in a row an approved device ends the connection without a
  /// word before this one says that it was removed there.
  static const _turnedAwayAfter = 3;

  /// How many numbers are shown to devices that are not approved, over all of
  /// them together, in [_revealWindow].
  static const _maxReveals = 10;
  static const _revealWindow = Duration(minutes: 1);

  /// Set and cleared together, so there is never a list without its root.
  SyncPeers? _peers;
  Uint8List? _root;

  /// How much is running that this device stays off the network for
  /// ([whileOff]).
  int _off = 0;

  SyncListener? _listener;
  StreamSubscription<List<FoundPeer>>? _foundEvents;
  Timer? _ticker;
  int _day = 0;

  /// By the other device's key, in base64.
  final _sessions = <String, DeviceSyncSession>{};

  /// Those whose number is not shown: another is likely to take their place,
  /// or has.
  final _passing = <DeviceSyncSession>{};

  /// Messages taken from each device since this one started, by its key: it may
  /// have been over more than one connection.
  final _messagesFrom = <String, int>{};

  /// How many times in a row each approved device ended the connection without
  /// a word, by its key.
  final _turnedAway = <String, int>{};

  /// When this device last showed its part of the number to a device that is
  /// not approved, newest last.
  final _reveals = <DateTime>[];

  List<FoundPeer> _found = const [];

  /// The device behind each name found, once a connection told; and when each
  /// address that led nowhere is worth another try, by address and port, not
  /// by name: the name is whatever the announcer says.
  final _keyOf = <String, String>{};
  final _retries = <String, _Backoff>{};

  /// The names being dialled, and the addresses (with port) they are on.
  final _dialing = <String>{};
  final _dialingAddresses = <String>{};

  /// Where the device that paired this one was listening.
  SyncInvitation? _invitation;

  /// How many screens are looking for a device to approve.
  int _searching = 0;

  Future<void> _tail = Future.value();
  Timer? _vaultShare;

  /// The latest removal of each device in the vault that tickets were
  /// cancelled for, by install id.
  final _heardRemovals = <String, int>{};
  Timer? _refresh;
  final _refreshChannels = <(String, String)>{};
  final _refreshPeople = <String>{};
  bool _disposed = false;

  /// Held, because stopping it outlives this controller's `ref`.
  late PeerDiscovery _discovery;
  late Future<TcpSyncLink> Function(
    InternetAddress,
    int, {
    required Uint8List root,
    required Uint8List key,
  })
  _dialler;
  late DateTime Function() _clock;

  @override
  DeviceSyncState build() {
    _disposed = false;
    _discovery = ref.read(peerDiscoveryProvider);
    _dialler = ref.read(syncDiallerProvider);
    _clock = ref.read(syncClockProvider);
    ref
      ..listen(appLockProvider, (_, _) => _reconcile())
      ..listen(appLifecycleProvider, (_, _) => _reconcile())
      ..listen(identityProvider, (_, identity) {
        // Before anything is queued: what is queued already may take its time,
        // and a device let in under one root has no business with another.
        if (!listEquals(identity.valueOrNull?.root, _root)) _leave();
        _reconcile();
      })
      ..listen(serversControllerProvider, (_, _) => _compareAgain())
      ..listen(vaultProvider, (_, vault) => _vaultChanged(vault))
      ..listen(keepMessagesProvider, (before, now) => _keepChanged(before, now))
      ..onDispose(() {
        _disposed = true;
        unawaited(_stop());
      });
    _reconcile();
    return DeviceSyncState(
      lastSynced: ref.read(appPrefsProvider).deviceSyncTimes,
    );
  }

  // ── Being on the network ──

  bool get _wanted {
    final peers = _peers;
    if (_off > 0 || peers == null || !ref.read(appLockProvider)) return false;
    if (isMobilePlatform) {
      // `inactive` is a moment under a system sheet, not the app going away.
      final stage = ref.read(appLifecycleProvider);
      if (stage == AppLifecycleState.paused ||
          stage == AppLifecycleState.hidden ||
          stage == AppLifecycleState.detached) {
        return false;
      }
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    return _searching > 0 ||
        peers.peers.isNotEmpty ||
        peers.issued.any((ticket) => ticket.expiresAtMs > now);
  }

  /// One at a time. Nothing in here may wait for another device: one that
  /// stops reading would hold up its own removal.
  Future<void> _serial(Future<void> Function() work) {
    final done = _tail.then((_) => work());
    _tail = done.then(
      (_) {},
      onError: (Object e) => debugPrint('device sync: $e'),
    );
    return done;
  }

  void _reconcile() => unawaited(_serial(_settle).catchError((_) {}));

  /// Keeps this device off the network for as long as [work] runs: nobody
  /// connected to it is told or heard from the moment this is called, and
  /// nobody gets in, not even who was about to. Afterwards it is as it was,
  /// with whatever identity there is then.
  Future<T> whileOff<T>(Future<T> Function() work) async {
    _off++;
    _cut((_) => true);
    _reconcile();
    try {
      return await work();
    } finally {
      _off--;
      _reconcile();
    }
  }

  /// Ends all that belongs to the identity there was, before it returns.
  /// [_settle] takes on the next.
  void _leave() {
    if (_peers == null) return;
    _peers = null;
    _root = null;
    _invitation = null;
    _cut((_) => true);
    _showPeers();
  }

  /// Makes [peers] the list this device goes by, for [root]. Returns false
  /// when the identity was replaced since [root] was read: the next [_settle]
  /// is queued by then.
  bool _takeOn(Uint8List root, SyncPeers peers) {
    if (_disposed ||
        !listEquals(ref.read(identityProvider).valueOrNull?.root, root)) {
      return false;
    }
    _root = root;
    _peers = peers;
    _showPeers();
    return true;
  }

  /// Loads what belongs to the identity there is now, and starts or stops.
  Future<void> _settle() async {
    if (_disposed) return;
    final identity = await ref.read(identityProvider.future);
    if (_disposed) return;
    if (identity == null || isRunningOnWeb) {
      _leave();
      await _stop();
      return;
    }
    if (!listEquals(_root, identity.root)) {
      _leave();
      await _stop();
      final kept = SyncPeers.tryDecode(
        await _store.syncPeers(),
        rootId: rootIdOf(identity.root),
      );
      final stored = kept ?? await SyncPeers.fresh(identity.root);
      if (_disposed) return;
      // It may have changed while nobody was there to hear it.
      final peers = await _asTheVaultSays(stored);
      if (!_takeOn(identity.root, peers)) return;
      if (!identical(peers, kept)) {
        await _store.saveSyncPeers(peers.encode());
      }
    }
    if (_disposed) return;
    if (_wanted) {
      await _start();
    } else {
      await _stop();
    }
  }

  Future<void> _start() async {
    if (_listener != null) return;
    final host = _Host(this, _root!, _peers!.key);
    final listener = _listener = await SyncListener.start(
      root: host.root,
      key: host.key.secret,
    );
    // Until it is closed: what comes in meanwhile is closed as well.
    listener.links.listen((link) => _connected(link, host));
    _foundEvents = _discovery.peers.listen((found) {
      // Whatever the discovery says, at most so many, the first ones.
      _found = [
        for (final peer in found.take(maxFoundPeers))
          FoundPeer(
            name: peer.name,
            addresses: bestAddresses(peer.addresses),
            port: peer.port,
          ),
      ];
      unawaited(_dial());
    });
    _ticker = Timer.periodic(_tick, (_) => _onTick());
    await _announceItself();
    unawaited(_dial());
  }

  Future<void> _announceItself() async {
    final root = _root, listener = _listener;
    if (root == null || listener == null) return;
    final now = DateTime.now().toUtc();
    _day = _dayOf(now);
    const day = Duration(days: 1);
    Future<String> tag(DateTime at) async =>
        base64.encode(await syncTag(root, at));
    var unavailable = false;
    try {
      await _discovery.start(
        port: listener.port,
        tag: await tag(now),
        // The other device's clock may be on the other side of midnight.
        recognised: {
          await tag(now),
          await tag(now.subtract(day)),
          await tag(now.add(day)),
        },
      );
    } on Object catch (e) {
      // Without it, a device that was told an address can still connect.
      debugPrint('device sync: cannot look for other devices: $e');
      unavailable = true;
    }
    if (_disposed) return;
    state = state.copyWith(looking: true, unavailable: unavailable);
  }

  static int _dayOf(DateTime at) =>
      at.millisecondsSinceEpoch ~/ Duration.millisecondsPerDay;

  /// The key of the device that paired this one, while its invitation stands.
  String? get _invitationKey {
    final invitation = _invitation;
    return invitation == null ? null : base64.encode(invitation.from.publicKey);
  }

  Future<void> _stop() async {
    // Before anything that takes time.
    _cut((_) => true);
    _ticker?.cancel();
    _ticker = null;
    _found = const [];
    _keyOf.clear();
    _retries.clear();
    final listener = _listener;
    _listener = null;
    if (listener == null) return;
    await _foundEvents?.cancel();
    await listener.close();
    await _discovery.stop();
    if (!_disposed) state = state.copyWith(looking: false);
  }

  /// Ends the conversations [which] picks before it returns.
  void _cut(bool Function(DeviceSyncSession session) which) {
    for (final session in _sessions.values.toList()) {
      if (which(session)) unawaited(session.close());
    }
  }

  void _onTick() {
    if (_dayOf(DateTime.now().toUtc()) != _day) {
      unawaited(_serial(_announceItself).catchError((_) {}));
    }
    unawaited(_dial());
  }

  // ── Connecting ──

  /// Tries the devices found, and the one that paired this device where it
  /// said it would be, as long as there is no connection with it. Only
  /// addresses on the local network are dialled, at most [_maxDials] at once.
  @visibleForTesting
  Future<void> dialNow() => _dial();

  /// How much is remembered about names and addresses.
  @visibleForTesting
  ({int names, int addresses}) get remembered =>
      (names: _keyOf.length, addresses: _retries.length);

  Future<void> _dial() async {
    if (_listener == null || _off > 0) return;
    final own = await ownAddresses();
    if (_listener == null || _off > 0) return;
    _forget();
    final invitation = _invitation;
    if (invitation != null &&
        !_sessions.containsKey(base64.encode(invitation.from.publicKey))) {
      // First: it is where the device that paired this one said it was.
      unawaited(
        _try(
          'invitation',
          [
            for (final text in invitation.addresses.take(64))
              ?InternetAddress.tryParse(text),
          ],
          invitation.port,
          own,
        ),
      );
    }
    // Those tried longest ago first (never tried before anything), so that
    // dead ones do not keep the others waiting for a place.
    final waiting = <(FoundPeer, DateTime?)>[];
    for (final peer in _found) {
      final key = _keyOf[peer.name];
      if (key != null && _sessions.containsKey(key)) continue;
      DateTime? last;
      for (final address in peer.addresses) {
        final record = _retries[_addressKey(address, peer.port)];
        if (record == null) {
          last = null;
          break;
        }
        if (last == null || record.tried.isBefore(last)) last = record.tried;
      }
      waiting.add((peer, last));
    }
    final never = DateTime.fromMillisecondsSinceEpoch(0);
    final order = [for (var i = 0; i < waiting.length; i++) (i, waiting[i])]
      ..sort((a, b) {
        final byTime = (a.$2.$2 ?? never).compareTo(b.$2.$2 ?? never);
        return byTime != 0 ? byTime : a.$1.compareTo(b.$1);
      });
    for (final (_, (peer, _)) in order) {
      if (_dialing.length >= _maxDials) break;
      unawaited(_try(peer.name, peer.addresses, peer.port, own));
    }
  }

  String _addressKey(InternetAddress address, int port) =>
      '${address.address}#$port';

  /// Forgets what belongs to names that are no longer announced, and the
  /// addresses not dialled for a while.
  void _forget() {
    final now = _clock();
    _retries.removeWhere(
      (_, record) => now.difference(record.tried) > _forgetAfter,
    );
    if (_retries.length > _maxRecords) {
      final oldest = _retries.entries.toList()
        ..sort((a, b) => a.value.tried.compareTo(b.value.tried));
      for (final entry in oldest.take(_retries.length - _maxRecords)) {
        _retries.remove(entry.key);
      }
    }
    final names = {for (final peer in _found) peer.name, 'invitation'};
    _keyOf.removeWhere((name, _) => !names.contains(name));
  }

  Future<void> _try(
    String name,
    List<InternetAddress> announced,
    int port,
    List<InternetAddress> own,
  ) async {
    final root = _root, peers = _peers;
    if (root == null ||
        peers == null ||
        _dialing.length >= _maxDials ||
        _dialing.contains(name)) {
      return;
    }
    final now = _clock();
    final addresses = <InternetAddress>[];
    for (final address in bestAddresses(announced)) {
      final key = _addressKey(address, port);
      final retry = _retries[key];
      if (isOnLocalNetwork(address, own) &&
          !_dialingAddresses.contains(key) &&
          (retry == null || !now.isBefore(retry.at))) {
        addresses.add(address);
      }
    }
    if (addresses.isEmpty) return;
    final keys = [for (final a in addresses) _addressKey(a, port)];
    _dialing.add(name);
    _dialingAddresses.addAll(keys);
    final host = _Host(this, root, peers.key);
    try {
      for (final address in addresses) {
        final key = _addressKey(address, port);
        try {
          final link = await _dialler(
            address,
            port,
            root: host.root,
            key: host.key.secret,
          );
          _keyOf[name] = base64.encode(link.peerKey);
          final taken = _connected(link, host);
          // A removed device, or this one, answers but is never taken, and nor
          // is this one by a device it was removed on: waiting as for one
          // without the root stops it being dialled every tick.
          final refused =
              (!taken && _refused(link.peerKey, host)) ||
              _isTurnedAwayBy(_keyOf[name]!);
          if (refused) {
            _backOff(key, answered: true);
          } else {
            _retries.remove(key);
          }
          _discovery.dialled(name, reached: !refused);
          return;
        } on Object catch (e) {
          debugPrint('device sync: $name at $address: $e');
          // Each time by what happened now: whoever announces an address could
          // refuse the first try to be asked again soon for ever.
          _backOff(
            key,
            answered: !(e is SocketException || e is TimeoutException),
          );
        }
      }
      _discovery.dialled(name, reached: false);
    } finally {
      _dialing.remove(name);
      _dialingAddresses.removeAll(keys);
    }
  }

  /// Whether [peerKey] is one this device never takes a link from (removed, or
  /// its own), while it is on the network for [host]'s identity.
  bool _refused(Uint8List peerKey, _Host host) {
    final peers = _peers;
    return host.isCurrent &&
        _listener != null &&
        peers != null &&
        (peers.isRemoved(peerKey) || listEquals(peerKey, peers.key.publicKey));
  }

  /// Waits before [key] is dialled again: a minute at first and then longer,
  /// for an address that answered, five seconds for one that did not.
  void _backOff(String key, {required bool answered}) {
    final (first, atMost) = answered
        ? (_answeredFirst, _answeredAtMost)
        : (_tick, _retryAtMost);
    final next = (_retries[key]?.after ?? Duration.zero) * 2;
    final wait = next < first ? first : (next > atMost ? atMost : next);
    final at = _clock();
    _retries[key] = _Backoff(at, at.add(wait), wait);
  }

  /// [host] is what the link was made with: one begun before the identity was
  /// replaced proves nothing to this one. Returns whether the link was taken.
  bool _connected(TcpSyncLink link, _Host host) {
    final peers = _peers;
    final key = base64.encode(link.peerKey);
    if (!host.isCurrent || _listener == null || peers == null) {
      unawaited(link.close());
      return false;
    }
    if (peers.isRemoved(link.peerKey) ||
        // This device, found by itself.
        listEquals(link.peerKey, peers.key.publicKey)) {
      unawaited(link.close());
      return false;
    }
    final there = _sessions[key];
    if (there != null) {
      if (_isKeeper(there.link) || !_isKeeper(link)) {
        unawaited(link.close());
        return false;
      }
      // Its number goes before it does: the other device shows that of the new
      // connection, and the person would compare the two.
      _passing.add(there);
      _show(there);
      _sessions.remove(key);
      unawaited(there.close());
    } else if (!peers.isApproved(link.peerKey) &&
        _sessions.values.where((s) => !s.isAdmitted).length >= _maxUnapproved) {
      unawaited(link.close());
      return false;
    }

    late final DeviceSyncSession session;
    session = DeviceSyncSession(
      link: link,
      host: host,
      onChanged: () => _show(session),
      onApplied: (serverId, outcome) {
        _messagesFrom[key] = (_messagesFrom[key] ?? 0) + outcome.messages;
        _applied(serverId, outcome);
      },
    );
    _sessions[key] = session;
    if (!_isKeeper(link)) {
      _passing.add(session);
      Timer(_otherComesWithin, () {
        if (identical(_sessions[key], session) && _passing.remove(session)) {
          _show(session);
        }
      });
    }
    unawaited(
      session.run().whenComplete(() {
        _passing.remove(session);
        if (!identical(_sessions[key], session)) return;
        _sessions.remove(key);
        if (_disposed) return;
        if (session.turnedAway) _countTurnedAway(session.link.peerKey);
        state = state.copyWith(
          connected: {
            for (final entry in state.connected.entries)
              if (entry.key != key) entry.key: entry.value,
          },
        );
      }),
    );
    return true;
  }

  bool _isTurnedAwayBy(String key) =>
      (_turnedAway[key] ?? 0) >= _turnedAwayAfter;

  /// Only of an approved device: one that is not has nothing to take back.
  void _countTurnedAway(Uint8List peerKey) {
    if (!(_peers?.isApproved(peerKey) ?? false)) return;
    final key = base64.encode(peerKey);
    _turnedAway[key] = (_turnedAway[key] ?? 0) + 1;
    if (_isTurnedAwayBy(key)) {
      state = state.copyWith(turnedAwayBy: {...state.turnedAwayBy, key});
    }
  }

  /// It spoke, so it was not that.
  void _letIn(String key) {
    final was = _isTurnedAwayBy(key);
    _turnedAway.remove(key);
    if (!was) return;
    _retries.clear();
    state = state.copyWith(turnedAwayBy: {...state.turnedAwayBy}..remove(key));
  }

  bool _isKeeper(SyncLink link) {
    final own = _peers!.key.publicKey;
    final (from, to) = link.dialed ? (own, link.peerKey) : (link.peerKey, own);
    for (var i = 0; i < from.length; i++) {
      if (from[i] != to[i]) return from[i] < to[i];
    }
    return true;
  }

  void _show(DeviceSyncSession session) {
    final id = session.installId;
    final key = base64.encode(session.link.peerKey);
    // One that was cut off may still be finishing a step.
    if (_disposed || id == null || !identical(_sessions[key], session)) return;
    _letIn(key);
    // Once they are admitted to each other, the invitation has done its work:
    // the device is found like any other from now on.
    if (session.isAdmitted && key == _invitationKey) _invitation = null;
    final level = session.stage == DeviceSyncStage.upToDate;
    final now = DateTime.now();
    final before = state.connected[key];
    final becameLevel = level && before?.stage != DeviceSyncStage.upToDate;
    // Under the id it was approved with, not the one it says now.
    final approvedId = _peers?.peerWithKey(session.link.peerKey)?.installId;
    state = state.copyWith(
      connected: {
        ...state.connected,
        key: ConnectedDevice(
          installId: id,
          deviceName: session.deviceName ?? '',
          publicKey: session.link.peerKey,
          stage: session.stage,
          checkNumber: _passing.contains(session) ? null : session.checkNumber,
          done: session.done,
          total: session.total,
          messages: _messagesFrom[key] ?? 0,
          given: session.given,
          toGive: session.toGive,
          gaveEverything: session.gaveEverything,
        ),
      },
      lastSynced: becameLevel && approvedId != null
          ? {...state.lastSynced, approvedId: now}
          : null,
    );
    if (becameLevel && approvedId != null) {
      unawaited(
        ref.read(appPrefsProvider).setDeviceSyncTimes(state.lastSynced),
      );
    }
  }

  // ── Who it syncs with ──

  void _showPeers() {
    if (_disposed) return;
    final peers = _peers;
    _turnedAway.removeWhere(
      (key, _) => !(peers?.isApproved(base64.decode(key)) ?? false),
    );
    state = state.copyWith(
      turnedAwayBy: {
        for (final key in state.turnedAwayBy)
          if (_turnedAway.containsKey(key)) key,
      },
      approved: peers?.peers ?? const {},
      removed: peers?.removedDevices.keys.toSet() ?? const {},
    );
  }

  /// Whether [key] is the one this device goes by, and it is not kept off the
  /// network. Each root has a key of its own here, and so has each pairing, so
  /// this says that they are still the same as well.
  bool _goesBy(SyncKey key) =>
      !_disposed && _off == 0 && identical(_peers?.key, key);

  /// Who is not on [peers] any more is cut off before they are saved. Nothing
  /// happens when [peers] was made from a list this device has left since: who
  /// is on that is nobody to the identity there is now.
  Future<void> _keep(SyncPeers peers) async {
    if (!identical(peers.key, _peers?.key)) return;
    _peers = peers;
    // A device that was removed is not to be found through its invitation.
    final invitation = _invitation;
    if (invitation != null && peers.isRemoved(invitation.from.publicKey)) {
      _invitation = null;
    }
    _showPeers();
    _cut(
      (s) =>
          peers.isRemoved(s.link.peerKey) ||
          (s.isAdmitted && !peers.isApproved(s.link.peerKey)),
    );
    await _store.saveSyncPeers(peers.encode());
  }

  /// The person compared the number of [device] ([ConnectedDevice.checkNumber])
  /// and says that it is theirs. That number was made with its key, so it is the
  /// key that is approved, over whichever connection it proves that now. Returns
  /// whether it is approved: the key of one that was removed for good is not let
  /// in again, only the device under a new one, once it is paired again.
  Future<bool> approve(ConnectedDevice device) async {
    // There was nothing to compare.
    if (device.checkNumber == null) return false;
    final compared = _peers?.key;
    var approved = false;
    await _serial(() async {
      final peers = _peers;
      if (peers == null || !identical(peers.key, compared)) return;
      await _keep(
        peers.approve(
          SyncPeer(
            installId: device.installId,
            publicKey: device.publicKey,
            deviceName: device.deviceName,
            approvedAtMs: DateTime.now().millisecondsSinceEpoch,
          ),
        ),
      );
      approved = _peers?.isApproved(device.publicKey) ?? false;
      if (!approved) return;
      final session = _sessions[base64.encode(device.publicKey)];
      if (session != null) unawaited(session.approve());
      _sharePeers();
    });
    return approved;
  }

  /// The person took a device off their accounts, or every other one: it is
  /// never let in again, nor is a device it introduced. Their connections end
  /// now, whatever is queued before the rest.
  Future<void> forget(String? installId) {
    final without = installId == null ? null : _peers?.remove([installId]);
    _cut((s) => without?.isRemoved(s.link.peerKey) ?? installId == null);
    return _serial(() async {
      final devices = ref.read(vaultProvider).activeDevices;
      final own = await ref.read(installIdProvider.future);
      final peers = _peers;
      if (peers == null) return;
      await _keep(
        peers.remove([
          if (installId != null)
            installId
          else ...[
            ...peers.peers.keys,
            for (final peer in peers.dropped) peer.installId,
            // Also one that was never met, only heard of.
            for (final device in devices)
              if (device.installId != own) device.installId,
          ],
        ]),
      );
      _sharePeers();
    });
  }

  /// A new sync key for this device, for when the others no longer let it in
  /// (its key was banned, for good) and the only way back is to be a new
  /// device to them. Nobody is approved any more, its tickets and invitation go,
  /// and what it knows of removed keys and devices stays. The root, the
  /// messages, the servers and the identity are untouched. Every connection
  /// ends before this returns, and the device is back on the network under the
  /// new key afterwards. Nothing happens when the identity changes meanwhile:
  /// the key was made for the one there was.
  Future<void> startOver() {
    _cut((_) => true);
    return _serial(() async {
      final peers = _peers, root = _root;
      if (peers == null || root == null) return;
      final key = await SyncKey.generate();
      // Not under another identity, nor another list than the one read above.
      if (!identical(peers, _peers) || !listEquals(root, _root)) return;
      // The listener and what it announces belong to the old key.
      _cut((_) => true);
      await _stop();
      if (!identical(peers, _peers)) return;
      final next = peers.startOver(key);
      if (!_takeOn(root, next)) return;
      _invitation = null;
      await _store.saveSyncPeers(next.encode());
      await _settle();
    });
  }

  void _sharePeers() {
    for (final session in _sessions.values.toList()) {
      unawaited(session.sharePeers());
    }
  }

  /// Looks for the person's devices, also when none is approved yet, until
  /// [stopSearching].
  void startSearching() {
    _searching++;
    _retries.clear();
    _reconcile();
  }

  void stopSearching() {
    if (_searching > 0) _searching--;
    _reconcile();
  }

  /// This device's public sync key.
  @visibleForTesting
  Uint8List? get ownKey => _peers?.key.publicKey;

  // ── Pairing ──

  /// What lets a device being paired from here get the person's history.
  Future<SyncInvitation?> invite() async {
    SyncInvitation? invitation;
    await _serial(() async {
      await _settle();
      final peers = _peers;
      if (peers == null) return;
      final now = DateTime.now();
      final ticket = SyncTicket(
        secret: await newSyncTicket(),
        expiresAtMs: now.add(SyncTicket.lifetime).millisecondsSinceEpoch,
        issuedAtMs: now.millisecondsSinceEpoch,
      );
      await _keep(peers.issue(ticket, now: now));
      await _settle();
      invitation = SyncInvitation(
        from: SyncPeer(
          installId: await ref.read(installIdProvider.future),
          publicKey: peers.key.publicKey,
          deviceName: deviceName(ref.read(appPrefsProvider)),
          approvedAtMs: now.millisecondsSinceEpoch,
        ),
        ticket: ticket.secret,
        addresses: await localAddresses(),
        port: _listener?.port ?? 0,
        peers: peers.told,
      );
    });
    return invitation;
  }

  /// The pairing that [invite] was made for did not come about: its ticket
  /// goes, so that it cannot be used by whoever got hold of it.
  Future<void> takeBack(SyncInvitation invitation) => _serial(() async {
    final peers = _peers;
    if (peers == null) return;
    await _keep(peers.withdraw(invitation.ticket));
  });

  /// On the device that was paired, once it has taken the identity on.
  Future<void> accept(SyncInvitation invitation) => _serial(() async {
    final identity = await ref.read(identityProvider.future);
    if (identity == null) return;
    // A new key and nobody approved, also when the identity is the same as
    // before: the old key may be one the person's devices no longer let in.
    _leave();
    await _stop();
    final own = await ref.read(installIdProvider.future);
    final from = invitation.from;
    final fresh = await _asTheVaultSays(await SyncPeers.fresh(identity.root));
    final peers = fresh
        .approve(
          SyncPeer(
            installId: from.installId,
            publicKey: from.publicKey,
            deviceName: from.deviceName,
            approvedAtMs: DateTime.now().millisecondsSinceEpoch,
          ),
        )
        .learn(
          invitation.peers,
          const [],
          from: from.publicKey,
          ownInstallId: own,
        )
        .withTicket(from.publicKey, invitation.ticket);
    if (!_takeOn(identity.root, peers)) return;
    _invitation = invitation;
    await _store.saveSyncPeers(peers.encode());
    if (_disposed) return;
    state = state.copyWith(arriving: from.installId);
    await _settle();
  });

  /// The person no longer wants to watch the history arrive. It goes on.
  void stopWatching() => state = state.copyWith(clearArriving: true);

  // ── What changed here ──

  void _vaultChanged(Vault vault) {
    _vaultShare?.cancel();
    _vaultShare = Timer(const Duration(milliseconds: 500), () {
      for (final session in _sessions.values.toList()) {
        unawaited(session.shareVault());
      }
    });
    if (_peers == null || !vault.devices.values.any((d) => d.removed)) return;
    _cancelTicketsOfRemoved(vault);
    unawaited(
      _serial(() async {
        final peers = _peers;
        if (peers == null) return;
        final next = await _asTheVaultSays(peers);
        if (identical(next, peers)) return;
        await _keep(next);
        _sharePeers();
      }).catchError((_) {}),
    );
  }

  /// [peers] without the devices the vault calls removed, unless the person
  /// approved them since. On another of their devices they took each off their
  /// accounts, or whoever else holds the root wrote that: the vault cannot tell
  /// the two apart, so nothing is banned for it.
  Future<SyncPeers> _asTheVaultSays(SyncPeers peers) async {
    final devices = ref.read(vaultProvider).devices.values;
    return peers.without({
      for (final device in devices)
        if (device.removed) device.installId: device.updatedAtMs,
    }, ownInstallId: await ref.read(installIdProvider.future));
  }

  /// A device marked removed that was not heard of before cancels the tickets
  /// given out up to then, also when it is no peer here: it may be the one a
  /// ticket went to. Each removal does it once, so that a ticket given out
  /// since lives.
  void _cancelTicketsOfRemoved(Vault vault) {
    var latest = -1;
    for (final entry in vault.devices.entries) {
      final device = entry.value;
      if (!device.removed ||
          device.updatedAtMs <= (_heardRemovals[entry.key] ?? -1)) {
        continue;
      }
      _heardRemovals[entry.key] = device.updatedAtMs;
      if (device.updatedAtMs > latest) latest = device.updatedAtMs;
    }
    if (latest < 0) return;
    // Another device's time may be far ahead: it must not reach tickets given
    // out after this moment. Cancelling too many only means pairing again.
    final now = DateTime.now().millisecondsSinceEpoch;
    final upTo = latest < now ? latest : now;
    unawaited(
      _serial(() async {
        final next = _peers?.withoutTicketsUpTo(upTo);
        if (next != null) await _keep(next);
      }),
    );
  }

  /// Something here now takes in what it passed over (a contact's changed key
  /// was accepted, say): every connected device is compared with again.
  void compareAgain() => _compareAgain();

  void _compareAgain() {
    for (final session in _sessions.values.toList()) {
      unawaited(session.compareAgain());
    }
  }

  /// Keeping messages for longer lets in what was refused before.
  void _keepChanged(int? before, int? now) {
    if (before == null || (now != null && now <= before)) return;
    unawaited(() async {
      for (final store in (await _stores()).values) {
        await store.syncRestart();
      }
      _compareAgain();
    }());
  }

  // ── What sessions ask, through their [_Host] ──

  Future<pb.SyncHello> _hello(Uint8List peerKey) async => pb.SyncHello(
    version: DeviceSyncSession.protocolVersion,
    installId: await ref.read(installIdProvider.future),
    deviceName: deviceName(ref.read(appPrefsProvider)),
    ticket: _peers?.ticketFor(peerKey),
  );

  Future<bool> _admit(_Host host, Uint8List peerKey, pb.SyncHello hello) async {
    var admitted = false;
    await _serial(() async {
      final peers = _peers;
      // Asked here, not before: much may have changed while this was queued.
      if (peers == null || !host.isCurrent || peers.isRemoved(peerKey)) return;
      final known = peers.peerWithKey(peerKey);
      admitted = known != null;
      // A ticket is the person's own approval: it counts for more than the
      // word of the device that named this one before.
      if (!hello.hasTicket() || (known?.introducedBy.isEmpty ?? false)) return;
      final now = DateTime.now();
      final redeemed = peers.redeem(Uint8List.fromList(hello.ticket), now: now);
      if (redeemed == null) return;
      await _keep(
        redeemed.approve(
          SyncPeer(
            installId: hello.installId,
            publicKey: peerKey,
            deviceName: hello.deviceName,
            approvedAtMs: now.millisecondsSinceEpoch,
          ),
        ),
      );
      admitted = _peers?.isApproved(peerKey) ?? false;
    });
    if (admitted) _sharePeers();
    return admitted;
  }

  /// Whether this device may show its part of the number to [peerKey] now. A
  /// man in the middle sees our part and can drop the connection to try again
  /// with another, thousands of times a second, until the first digits of the
  /// number agree by luck, which counts for a person who compares only those.
  /// So at most [_maxReveals] a minute are shown to devices that are not
  /// approved, in total and not for each key or address: both are free to
  /// change with every try. Approved devices are not counted, nor held up.
  bool _mayReveal(Uint8List peerKey) {
    if (_peers?.isApproved(peerKey) ?? false) return true;
    final now = _clock();
    _reveals.removeWhere((at) => now.difference(at) >= _revealWindow);
    if (_reveals.length >= _maxReveals) return false;
    _reveals.add(now);
    return true;
  }

  Future<pb.SyncPeers> _peersToTell() async {
    final peers = _peers;
    return pb.SyncPeers(
      peers: [
        for (final peer in peers?.told ?? const <SyncPeer>[])
          pb.SyncPeer(
            installId: peer.installId,
            publicKey: peer.publicKey,
            deviceName: peer.deviceName,
            introducedBy: peer.introducedBy,
            earlierKeys: peer.earlierKeys,
            approvedAtMs: Int64(peer.approvedAtMs),
          ),
      ],
      removedKeys: [
        for (final key in peers?.removedKeys ?? const <String>{})
          base64.decode(key),
      ],
      removedDevices: [
        for (final MapEntry(key: id, value: at)
            in (peers?.removedDevices ?? const <String, int>{}).entries)
          pb.SyncRemovedDevice(installId: id, removedAtMs: Int64(at)),
      ],
    );
  }

  Future<void> _learnPeers(
    _Host host,
    Uint8List peerKey,
    pb.SyncPeers theirs,
  ) => _serial(() async {
    final peers = _peers;
    if (peers == null || !host.isCurrent) return;
    final own = await ref.read(installIdProvider.future);
    // It sends its list only to a device it has admitted, so the ticket it was
    // given has done its work: it is not kept for another try. Another
    // device's ticket is left as it is.
    final next = peers
        .learn(
          [
            for (final peer in theirs.peers)
              SyncPeer(
                installId: peer.installId,
                publicKey: Uint8List.fromList(peer.publicKey),
                deviceName: peer.deviceName,
                approvedAtMs: peer.approvedAtMs.toInt(),
                introducedBy: _keys(peer.introducedBy),
                earlierKeys: _keys(peer.earlierKeys),
              ),
          ],
          _keys(theirs.removedKeys),
          removedDevices: {
            for (final device in theirs.removedDevices)
              device.installId: device.removedAtMs.toInt(),
          },
          from: peerKey,
          ownInstallId: own,
        )
        .withTicket(peerKey, null);
    if (next.encode() == peers.encode()) return;
    await _keep(next);
    _sharePeers();
  });

  static List<Uint8List> _keys(List<List<int>> keys) => [
    for (final key in keys) Uint8List.fromList(key),
  ];

  Future<Map<String, SyncedStore>> _stores() async {
    final open = <String, SyncedStore>{};
    for (final server in ref.read(serversControllerProvider)) {
      try {
        open[server.id] = await ref.read(
          cryptoEngineProvider(server.id).future,
        );
      } on Object catch (e) {
        debugPrint('device sync: ${server.host} has no store: $e');
      }
    }
    return open;
  }

  SyncLimits _limits() {
    final now = DateTime.now();
    final days = ref.read(keepMessagesProvider);
    return SyncLimits(
      now: now,
      keepSince: days == null ? null : now.subtract(Duration(days: days)),
    );
  }

  /// What came from another device shows where it belongs. Not at every step:
  /// a long history comes in many.
  void _applied(String serverId, SyncOutcome outcome) {
    if (_disposed) return;
    for (final channelId in outcome.channelIds) {
      _refreshChannels.add((serverId, channelId));
    }
    if (outcome.people > 0) _refreshPeople.add(serverId);
    _refresh ??= Timer(const Duration(seconds: 1), () {
      _refresh = null;
      if (_disposed) return;
      for (final (serverId, channelId) in _refreshChannels) {
        final chat = chatProvider((serverId: serverId, channelId: channelId));
        if (ref.exists(chat)) ref.read(chat.notifier).historyArrived();
      }
      for (final serverId in _refreshPeople) {
        final profiles = profilesProvider(serverId);
        if (ref.exists(profiles)) ref.invalidate(profiles);
      }
      _refreshChannels.clear();
      _refreshPeople.clear();
    });
  }
}

/// This device as a session sees it: the device that has [root], with the list
/// of [key]. The session was opened under that root and stays with it. Once
/// this device has another, or is kept off the network, everything here ends
/// the session ([SyncLinkClosed]) instead of answering it: a stolen device
/// that is still connected would otherwise be told the identity that replaces
/// the one it has, or plant something in it.
class _Host implements DeviceSyncHost {
  const _Host(this._sync, this.root, this.key);

  final DeviceSyncController _sync;
  final Uint8List root;
  final SyncKey key;

  @override
  Uint8List get ownKey => key.publicKey;

  bool get isCurrent => _sync._goesBy(key);

  VaultController get _vaults => _sync.ref.read(vaultProvider.notifier);

  void _check() {
    if (!isCurrent) throw const SyncLinkClosed();
  }

  /// Again afterwards, because [ask] takes time.
  Future<T> _answer<T>(Future<T> Function() ask) async {
    _check();
    final answer = await ask();
    _check();
    return answer;
  }

  @override
  Future<pb.SyncHello> hello(Uint8List peerKey) =>
      _answer(() => _sync._hello(peerKey));

  @override
  bool mayReveal(Uint8List peerKey) {
    _check();
    return _sync._mayReveal(peerKey);
  }

  @override
  Future<bool> admit(Uint8List peerKey, pb.SyncHello hello) =>
      _answer(() => _sync._admit(this, peerKey, hello));

  @override
  Future<pb.SyncPeers> peers() => _answer(_sync._peersToTell);

  @override
  Future<void> learnPeers(Uint8List peerKey, pb.SyncPeers peers) =>
      _answer(() => _sync._learnPeers(this, peerKey, peers));

  @override
  Future<Uint8List> vault() => _answer(
    () async =>
        await _vaults.forDevice(root: root) ?? (throw const SyncLinkClosed()),
  );

  @override
  Future<bool> takeVault(Uint8List vault) => _answer(
    () => _vaults.takeFromDevice(vault, root: root, still: () => isCurrent),
  );

  @override
  Future<Map<String, SyncedStore>> stores() => _answer(_sync._stores);

  @override
  SyncLimits limits() {
    _check();
    return _sync._limits();
  }
}
