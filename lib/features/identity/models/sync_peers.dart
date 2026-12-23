import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../../../core/crypto/device_channel.dart';
import 'vault.dart';

/// Another of the person's devices that they approved to sync with this one.
@immutable
class SyncPeer {
  const SyncPeer({
    required this.installId,
    required this.publicKey,
    required this.deviceName,
    required this.approvedAtMs,
    this.introducedBy = const [],
    this.earlierKeys = const [],
  });

  final String installId;

  /// What the connection proves the device by.
  final Uint8List publicKey;
  final String deviceName;

  /// When the person approved it, by the clock of the device they did that on.
  /// 0 for an approval from another device without a time that can be one.
  final int approvedAtMs;

  /// The keys of the devices this approval came through, nearest first: it
  /// goes when one of them is removed. Empty when the person approved the
  /// device here.
  final List<Uint8List> introducedBy;

  /// The keys it had before it was paired again, newest first. They are never
  /// let in again, but what they introduced stands for as long as this device.
  final List<Uint8List> earlierKeys;

  SyncPeer _with({
    int? approvedAtMs,
    List<Uint8List>? introducedBy,
    List<Uint8List>? earlierKeys,
  }) => SyncPeer(
    installId: installId,
    publicKey: publicKey,
    deviceName: deviceName,
    approvedAtMs: approvedAtMs ?? this.approvedAtMs,
    introducedBy: introducedBy ?? this.introducedBy,
    earlierKeys: earlierKeys ?? this.earlierKeys,
  );

  bool _hasOrHad(Uint8List key) =>
      listEquals(publicKey, key) || _holds(earlierKeys, key);

  Map<String, dynamic> toJson() => {
    'id': installId,
    'key': base64.encode(publicKey),
    'name': deviceName,
    'at': approvedAtMs,
    if (introducedBy.isNotEmpty) 'via': [...introducedBy.map(base64.encode)],
    if (earlierKeys.isNotEmpty) 'was': [...earlierKeys.map(base64.encode)],
  };

  factory SyncPeer.fromJson(Map<String, dynamic> j) => SyncPeer(
    installId: j['id'] as String,
    publicKey: base64.decode(j['key'] as String),
    deviceName: j['name'] as String,
    approvedAtMs: (j['at'] as int?) ?? 0,
    introducedBy: _keys(j['via']),
    earlierKeys: _keys(j['was']),
  );

  static List<Uint8List> _keys(Object? json) => [
    for (final key in json as List? ?? const []) base64.decode(key as String),
  ];
}

bool _holds(Iterable<Uint8List> keys, Uint8List key) =>
    keys.any((held) => listEquals(held, key));

/// The devices of [peers], by install id, that go with the one with
/// [installId] when the person removes it: those it introduced, directly or
/// through others.
List<SyncPeer> introducedThrough(
  Map<String, SyncPeer> peers,
  String installId,
) {
  final device = peers[installId];
  if (device == null) return const [];
  final left = _standing(peers.values, {base64.encode(device.publicKey)});
  return [
    for (final peer in peers.values)
      if (peer.installId != installId && !left.contains(peer)) peer,
  ];
}

/// [peers] without those whose key is among [gone], and without all that came
/// through one that goes, however many devices away. Their keys join [gone].
Set<SyncPeer> _standing(Iterable<SyncPeer> peers, Set<String> gone) {
  final left = {...peers};
  int before;
  do {
    before = left.length;
    left.removeWhere((peer) {
      final goes = [
        peer.publicKey,
        ...peer.introducedBy,
      ].any((key) => gone.contains(base64.encode(key)));
      if (goes) {
        gone.addAll([peer.publicKey, ...peer.earlierKeys].map(base64.encode));
      }
      return goes;
    });
  } while (left.length < before);
  return left;
}

/// A one-time secret handed out in a pairing approval: the device that shows
/// it is the one that was paired.
@immutable
class SyncTicket {
  const SyncTicket({
    required this.secret,
    required this.expiresAtMs,
    required this.issuedAtMs,
  });

  /// How long a device that was paired has to turn up on the same network.
  static const lifetime = Duration(days: 7);

  final Uint8List secret;
  final int expiresAtMs;

  /// When it was given out, so that a device removed since can be told apart
  /// from one paired after.
  final int issuedAtMs;

  Map<String, dynamic> toJson() => {
    'secret': base64.encode(secret),
    'until': expiresAtMs,
    'from': issuedAtMs,
  };

  factory SyncTicket.fromJson(Map<String, dynamic> j) => SyncTicket(
    secret: base64.decode(j['secret'] as String),
    expiresAtMs: j['until'] as int,
    // Without a time it counts as the oldest, so the next removal cancels it.
    issuedAtMs: (j['from'] as int?) ?? 0,
  );
}

/// This device's sync key, and which devices it syncs with. All of it belongs
/// to one root: with another (the identity was replaced, or this device was
/// paired again) it starts over with a new key and nobody approved.
///
/// **Holding the root is not enough to be let in**, because a device that was
/// lost holds it too, and so does whoever got in with the recovery words. A
/// device is approved by being paired from here ([issued]), by the person
/// comparing numbers, or by a device already approved ([learn]).
///
/// **There are two ways to be out.** The key of a device that the person removed
/// here, or that an approved device says was removed, is never let in again
/// ([removedKeys]). The vault's word is not worth that: whoever holds the root
/// writes it, and could ban the person's own devices from each other. It takes a
/// device off the list ([without]), by its id and the time ([removedDevices]),
/// until the person approves it again: the later of the two counts.
///
/// **A device goes with the one that introduced it**: one that was lost may
/// have named any key it likes before. So each approval says which devices it
/// came through ([SyncPeer.introducedBy]), and removing one of them takes away
/// what it brought, in the same of the two ways, until the person approves it
/// here themselves.
@immutable
class SyncPeers {
  const SyncPeers({
    required this.rootId,
    required this.key,
    this.peers = const {},
    this.removedKeys = const {},
    this.removedDevices = const {},
    this.dropped = const [],
    this.issued = const [],
    this.tickets = const {},
  });

  /// The most devices an approval may have come through, and the most earlier
  /// keys a device may have.
  static const maxChain = 8;

  /// The most that other devices can add: devices in all, removed keys and
  /// removed devices in all, [dropped] ones, and characters in a name or an id.
  /// What the person approves or removes here always fits.
  static const maxPeers = 32;
  static const maxRemovedKeys = 1000;
  static const maxRemovedDevices = 1000;
  static const maxDropped = 100;
  static const maxNameLength = 64;

  static const _keyLength = 32;

  final String rootId;
  final SyncKey key;

  /// By install id.
  final Map<String, SyncPeer> peers;

  /// Base64 of each.
  final Set<String> removedKeys;

  /// When each device was last taken off, by install id: what is known of one
  /// whose key was never seen here, and all that the vault says. It stays when
  /// the device is approved again, since that is later, so that a device that
  /// only knows it by the key it had hears that it was removed in between.
  final Map<String, int> removedDevices;

  /// The devices taken off by that alone, as they were: one that went itself,
  /// and those that came through it. No key of theirs is banned, but none
  /// counts as a way for another to come in, until the device itself is let in
  /// again. Once one is removed for good, the others go with it as they would
  /// have from [peers].
  final List<SyncPeer> dropped;

  /// Tickets this device gave to devices it paired, until they are used.
  final List<SyncTicket> issued;

  /// Tickets this device was given, by the base64 key of the device that will
  /// take it.
  final Map<String, Uint8List> tickets;

  static Future<SyncPeers> fresh(Uint8List root) async =>
      SyncPeers(rootId: rootIdOf(root), key: await SyncKey.generate());

  /// This device under the new [key]: nobody is approved, and no ticket given
  /// or held counts. What it knows of removed keys and devices stays, so that a
  /// device that was lost cannot get in through this. The old key is not banned:
  /// the devices it introduced stand for as long as the device does, and
  /// banning it would take them away. The person's other devices see an unknown
  /// key under the same install id, and approve it by comparing numbers.
  SyncPeers startOver(SyncKey key) => SyncPeers(
    rootId: rootId,
    key: key,
    removedKeys: removedKeys,
    removedDevices: removedDevices,
    dropped: dropped,
  );

  bool isApproved(Uint8List publicKey) =>
      peers.values.any((peer) => listEquals(peer.publicKey, publicKey));

  SyncPeer? peerWithKey(Uint8List publicKey) {
    for (final peer in peers.values) {
      if (listEquals(peer.publicKey, publicKey)) return peer;
    }
    return null;
  }

  /// Whether [publicKey] is never let in (again): its device was removed, or
  /// was paired again and has another.
  bool isRemoved(Uint8List publicKey) =>
      removedKeys.contains(base64.encode(publicKey)) ||
      [
        ...peers.values,
        ...dropped,
      ].any((peer) => _holds(peer.earlierKeys, publicKey));

  /// Whether [peer] was approved since its device was last removed.
  bool _outlives(SyncPeer peer) =>
      peer.approvedAtMs > (removedDevices[peer.installId] ?? -1);

  SyncPeers _with({
    Map<String, SyncPeer>? peers,
    Set<String>? removedKeys,
    Map<String, int>? removedDevices,
    List<SyncPeer>? dropped,
    List<SyncTicket>? issued,
    Map<String, Uint8List>? tickets,
  }) => SyncPeers(
    rootId: rootId,
    key: key,
    peers: peers ?? this.peers,
    removedKeys: removedKeys ?? this.removedKeys,
    removedDevices: removedDevices ?? this.removedDevices,
    dropped: dropped ?? this.dropped,
    issued: issued ?? this.issued,
    tickets: tickets ?? this.tickets,
  );

  /// With [peer] approved by the person on this device, unless its key was
  /// removed for good, or is this device's own. Whoever else named it no longer
  /// matters, nor that the device was removed before now, whatever clock that
  /// was told by. A device approved before under another key (it was paired
  /// again) is only known by the new one from now on, here and on the person's
  /// other devices.
  SyncPeers approve(SyncPeer peer) {
    if (isRemoved(peer.publicKey) ||
        listEquals(peer.publicKey, key.publicKey) ||
        peer.publicKey.length != key.publicKey.length) {
      return this;
    }
    final removedAt = removedDevices[peer.installId] ?? -1;
    return _put(
      peer._with(
        approvedAtMs: max(peer.approvedAtMs, removedAt + 1),
        introducedBy: const [],
        earlierKeys: const [],
      ),
    );
  }

  /// With [peer] in the place of what was known under its install id or under
  /// its key. A key its device had until now becomes an earlier one. It is no
  /// longer [dropped] under any key it has or is said to have had.
  SyncPeers _put(SyncPeer peer) {
    final before = peers[peer.installId];
    final same = peerWithKey(peer.publicKey);
    final back = dropped.where((other) => peer._hasOrHad(other.publicKey));
    final earlier = {
      for (final key in [
        ...peer.earlierKeys,
        if (before != null) ...[before.publicKey, ...before.earlierKeys],
        ...?same?.earlierKeys,
        for (final other in back) ...other.earlierKeys,
      ])
        base64.encode(key): key,
    }..remove(base64.encode(peer.publicKey));
    earlier.removeWhere((key, _) => removedKeys.contains(key));

    // What the key before introduced was worth no more than that key: it also
    // goes with whoever that came through, even if the person approves the new
    // one. The entry may have been planted under this device's id.
    final brought = before != null && !identical(before, same)
        ? before.introducedBy
        : const <Uint8List>[];
    final gone = {...earlier.keys.skip(maxChain)};
    final next = {
      for (final other in peers.values)
        if (other.installId != peer.installId && !identical(other, same))
          other.installId:
              brought.isNotEmpty &&
                  _holds(other.introducedBy, before!.publicKey)
              ? other._with(
                  introducedBy: _distinct([...other.introducedBy, ...brought]),
                )
              : other,
      peer.installId: peer._with(
        earlierKeys: earlier.values.take(maxChain).toList(),
      ),
    };
    for (final other in next.values) {
      // Never cut short: what is left out may be the one that is lost.
      if (other.introducedBy.length > maxChain) {
        gone.add(base64.encode(other.publicKey));
      }
    }
    return _with(
      peers: next,
      dropped: [
        for (final other in dropped)
          if (!peer._hasOrHad(other.publicKey)) other,
      ],
    )._without(gone);
  }

  static List<Uint8List> _distinct(Iterable<Uint8List> keys) =>
      {for (final key in keys) base64.encode(key): key}.values.toList();

  /// Without the devices with a key among [keys], nor those that came through
  /// them: none of their keys is let in again. It makes no difference whether
  /// they were [dropped] before.
  SyncPeers _without(Iterable<String> keys) {
    final gone = {...removedKeys, ...keys};
    final left = _standing([...peers.values, ...dropped], gone);
    SyncPeer known(SyncPeer peer) =>
        peer.earlierKeys.any((key) => gone.contains(base64.encode(key)))
        ? peer._with(
            earlierKeys: [
              for (final key in peer.earlierKeys)
                if (!gone.contains(base64.encode(key))) key,
            ],
          )
        : peer;
    return _with(
      removedKeys: gone,
      peers: {
        for (final peer in peers.values)
          if (left.contains(peer)) peer.installId: known(peer),
      },
      dropped: [
        for (final peer in dropped)
          if (left.contains(peer)) known(peer),
      ],
    );
  }

  /// Without the devices that [removed] names, by install id with the time of
  /// each, unless they were approved since, nor those that came through them.
  /// No key is banned: this is the vault's word, or that of a device that may
  /// have it from there. The one with [ownInstallId] is this device.
  SyncPeers without(Map<String, int> removed, {required String ownInstallId}) {
    final times = {...removedDevices};
    final here = {
      ...peers.keys,
      for (final peer in dropped) peer.installId,
      ...times.keys,
    };
    var heard = false;
    for (final MapEntry(key: id, value: at) in removed.entries) {
      if (id == ownInstallId || at <= (times[id] ?? 0)) continue;
      // As with keys, what says something of a device here always fits.
      if (!here.contains(id) &&
          (id.length > maxNameLength || times.length >= maxRemovedDevices)) {
        continue;
      }
      times[id] = at;
      heard = true;
    }
    return heard ? _with(removedDevices: times)._settled() : this;
  }

  /// With every device [dropped] that was removed since it was approved, or that
  /// came through one that is.
  SyncPeers _settled() {
    final left = _standing(peers.values, {
      for (final peer in peers.values)
        if (!_outlives(peer)) base64.encode(peer.publicKey),
      for (final peer in dropped)
        for (final key in [peer.publicKey, ...peer.earlierKeys])
          base64.encode(key),
    });
    if (left.length == peers.length) return this;
    return _with(
      peers: {for (final peer in left) peer.installId: peer},
      dropped: [
        ...dropped,
        for (final peer in peers.values)
          if (!left.contains(peer)) peer,
      ],
    );
  }

  /// Without the devices [installIds] names and those they introduced, whose
  /// keys are never let in again, also when they are [dropped] by now. One whose
  /// key was never seen here is known by its id. Every ticket is cancelled too,
  /// also when no device matches: a ticket does not say whom it went to, and one
  /// for a device that has not connected yet is not among the peers. Pairing
  /// again is the cost.
  SyncPeers remove(Iterable<String> installIds, {DateTime? now}) {
    final ids = installIds.toSet();
    return _with(
      issued: const [],
      removedDevices: {
        ...removedDevices,
        for (final id in ids)
          id: timeAfter(
            max(removedDevices[id] ?? 0, peers[id]?.approvedAtMs ?? 0),
            now: now,
          ),
      },
    )._without([
      for (final peer in [...peers.values, ...dropped])
        if (ids.contains(peer.installId)) base64.encode(peer.publicKey),
    ]);
  }

  /// The peers as another device is told of them, each with every device it
  /// came through that is known here. That one may not know one in between,
  /// and then could not tell that the two go together.
  List<SyncPeer> get told => [
    for (final peer in peers.values)
      peer._with(introducedBy: _cameThrough(peer)),
  ];

  List<Uint8List> _cameThrough(SyncPeer peer) {
    final through = <String, Uint8List>{};
    final next = [...peer.introducedBy];
    for (var i = 0; i < next.length; i++) {
      final key = next[i];
      if (listEquals(peer.publicKey, key) ||
          through.containsKey(base64.encode(key))) {
        continue;
      }
      through[base64.encode(key)] = key;
      for (final other in peers.values) {
        if (other._hasOrHad(key)) next.addAll(other.introducedBy);
      }
    }
    return through.values.toList();
  }

  /// With what the approved device with the key [from] says of the person's
  /// other devices; nothing of it counts when there is no such device (any
  /// more). [from] is the key its connection proved, never its word. The one
  /// with [ownInstallId] is this device. A device already approved here keeps
  /// the key it was approved with, unless that is one it had before, and the
  /// time: a later one that another device gives would let it outlive a removal.
  /// [removedDevices] says when devices were removed, by install id. [now] is
  /// this device's clock, which no time may be far ahead of ([timeFrom]).
  SyncPeers learn(
    Iterable<SyncPeer> theirs,
    Iterable<Uint8List> removed, {
    required Uint8List from,
    required String ownInstallId,
    Map<String, int> removedDevices = const {},
    DateTime? now,
  }) {
    final speaker = peerWithKey(from);
    if (speaker == null) return this;
    final clock = now ?? DateTime.now();
    final heard = [for (final peer in theirs) ?_asToldBy(from, peer, clock)];
    // Whoever another came through has the shorter way: when it was dropped, it
    // has to be let in again before what it introduced.
    mergeSort(
      heard,
      compare: (a, b) => a.introducedBy.length.compareTo(b.introducedBy.length),
    );
    final gone = _heardRemoved(removed);
    var next = this;
    // Before anything goes, because what the person approved on the other
    // device does not go with one that had named it here.
    if (speaker.introducedBy.isEmpty &&
        !gone.contains(base64.encode(speaker.publicKey))) {
      for (final peer in heard) {
        next = next._firstHand(
          peer,
          gone,
          from: from,
          ownInstallId: ownInstallId,
        );
      }
    }
    next = next._without(gone).without({
      for (final entry in removedDevices.entries)
        entry.key: timeFrom(entry.value, now: clock),
    }, ownInstallId: ownInstallId);
    for (final peer in heard) {
      next = next._take(peer, from: from, ownInstallId: ownInstallId);
    }
    return next;
  }

  /// [peer] as the device with the key [from] names it, with that key in front
  /// of what it says the approval came through. Null when it is over a limit.
  static SyncPeer? _asToldBy(Uint8List from, SyncPeer peer, DateTime now) {
    if (peer.installId.length > maxNameLength ||
        peer.introducedBy.length > maxChain ||
        peer.earlierKeys.length > maxChain) {
      return null;
    }
    final through = _distinct([from, ...peer.introducedBy]);
    if (through.length > maxChain ||
        [
          peer.publicKey,
          ...through,
          ...peer.earlierKeys,
        ].any((key) => key.length != _keyLength)) {
      return null;
    }
    return SyncPeer(
      installId: peer.installId,
      publicKey: peer.publicKey,
      // Whole characters, so that none is cut in two.
      deviceName: String.fromCharCodes(
        peer.deviceName.runes.take(maxNameLength),
      ),
      approvedAtMs: timeFrom(peer.approvedAtMs, now: now),
      introducedBy: through,
      earlierKeys: peer.earlierKeys,
    );
  }

  /// Which of the keys another device calls [removed] are taken: always those
  /// that say something of a device here, so that a list filled up beforehand
  /// cannot keep a lost device in; others while there is room.
  Set<String> _heardRemoved(Iterable<Uint8List> removed) {
    final here = {
      for (final peer in [...peers.values, ...dropped])
        for (final key in [
          peer.publicKey,
          ...peer.earlierKeys,
          ...peer.introducedBy,
        ])
          base64.encode(key),
    };
    final taken = <String>{};
    for (final key in removed) {
      if (key.length != _keyLength) continue;
      final text = base64.encode(key);
      if (here.contains(text) ||
          (!removedKeys.contains(text) &&
              removedKeys.length + taken.length < maxRemovedKeys)) {
        taken.add(text);
      }
    }
    return taken;
  }

  /// With [peer] known through the device that speaks alone, when the person
  /// approved both that device here and [peer] there, and [peer] was known a
  /// longer way or through one of [gone], or was [dropped] with one. That
  /// approval is the one that counts from then on, with its time.
  SyncPeers _firstHand(
    SyncPeer peer,
    Set<String> gone, {
    required Uint8List from,
    required String ownInstallId,
  }) {
    if (peer.introducedBy.length > 1 || !_outlives(peer)) return this;
    if (dropped.any((other) => listEquals(other.publicKey, peer.publicKey))) {
      return _take(peer, from: from, ownInstallId: ownInstallId);
    }
    final known = peers[peer.installId];
    if (known == null ||
        known.introducedBy.isEmpty ||
        !listEquals(known.publicKey, peer.publicKey)) {
      return this;
    }
    if (known.introducedBy.length == 1) {
      final by = peerWithKey(known.introducedBy.single);
      if (by != null &&
          by.introducedBy.isEmpty &&
          !gone.contains(base64.encode(by.publicKey))) {
        return this;
      }
    }
    return _with(
      peers: {
        ...peers,
        known.installId: known._with(
          approvedAtMs: peer.approvedAtMs,
          introducedBy: peer.introducedBy,
        ),
      },
    );
  }

  /// With [peer], which the device with the key [from] named, if it may be
  /// taken: not one that was removed since it was approved, nor one that came
  /// through one that is [dropped]. One that is here already is replaced only
  /// when [peer] says that its key is one it had before.
  SyncPeers _take(
    SyncPeer peer, {
    required Uint8List from,
    required String ownInstallId,
  }) {
    final known = peers[peer.installId];
    if (peer.installId == ownInstallId ||
        listEquals(peer.publicKey, key.publicKey) ||
        isRemoved(peer.publicKey) ||
        // One key is one device, or removing the one would ban the other.
        peerWithKey(peer.publicKey) != null ||
        peer.introducedBy.any(
          (key) => removedKeys.contains(base64.encode(key)),
        ) ||
        removedKeys.length >= maxRemovedKeys ||
        removedDevices.length >= maxRemovedDevices ||
        dropped.length >= maxDropped) {
      return this;
    }
    if (!_outlives(peer)) return _drop(peer);
    if (peer.introducedBy.any(
      (key) => dropped.any((other) => other._hasOrHad(key)),
    )) {
      return this;
    }
    if (known == null
        ? peers.length >= maxPeers
        // A device does not say of itself that it has another key.
        : listEquals(known.publicKey, from) ||
              !_holds(peer.earlierKeys, known.publicKey)) {
      return this;
    }
    final othersKeys = peer.earlierKeys.any(
      (key) =>
          listEquals(key, this.key.publicKey) ||
          peers.values.any(
            (other) => !identical(other, known) && other._hasOrHad(key),
          ),
    );
    return othersKeys ? this : _put(peer);
  }

  /// With [peer], which another device still has, among the [dropped]: now that
  /// its keys are known, nothing comes in through it either. Not a key of a
  /// device that is here: a hostile device could name one.
  SyncPeers _drop(SyncPeer peer) {
    if (dropped.any((other) => other._hasOrHad(peer.publicKey))) return this;
    return _with(
      dropped: [
        ...dropped,
        peer._with(
          earlierKeys: [
            for (final key in peer.earlierKeys)
              if (!listEquals(key, this.key.publicKey) &&
                  !peers.values.any((other) => other._hasOrHad(key)))
                key,
          ],
        ),
      ],
    )._settled();
  }

  /// Without the tickets given out at or before [ms]: a device was removed
  /// then, and one of them may have gone to it. Null when none is.
  SyncPeers? withoutTicketsUpTo(int ms) {
    final kept = [
      for (final ticket in issued)
        if (ticket.issuedAtMs > ms) ticket,
    ];
    return kept.length == issued.length ? null : _with(issued: kept);
  }

  /// Without the ticket with [secret], which was not handed on after all.
  SyncPeers withdraw(Uint8List secret) => _with(
    issued: [
      for (final ticket in issued)
        if (!_sameSecret(ticket.secret, secret)) ticket,
    ],
  );

  SyncPeers issue(SyncTicket ticket, {required DateTime now}) => _with(
    issued: [
      for (final kept in issued)
        if (kept.expiresAtMs > now.millisecondsSinceEpoch) kept,
      ticket,
    ],
  );

  /// With [secret] used up, or null when this device issued no such ticket, or
  /// too long ago.
  SyncPeers? redeem(Uint8List secret, {required DateTime now}) {
    final used = issued
        .where(
          (ticket) =>
              ticket.expiresAtMs > now.millisecondsSinceEpoch &&
              _sameSecret(ticket.secret, secret),
        )
        .firstOrNull;
    if (used == null) return null;
    return _with(
      issued: [
        for (final ticket in issued)
          if (!identical(ticket, used)) ticket,
      ],
    );
  }

  /// With [ticket] to show the device with [publicKey], or with none.
  SyncPeers withTicket(Uint8List publicKey, Uint8List? ticket) => _with(
    tickets: {
      for (final entry in tickets.entries)
        if (entry.key != base64.encode(publicKey)) entry.key: entry.value,
      base64.encode(publicKey): ?ticket,
    },
  );

  Uint8List? ticketFor(Uint8List publicKey) =>
      tickets[base64.encode(publicKey)];

  /// Without an early exit, so that timing says nothing of how much matched.
  static bool _sameSecret(Uint8List a, Uint8List b) {
    if (a.length != b.length) return false;
    var different = 0;
    for (var i = 0; i < a.length; i++) {
      different |= a[i] ^ b[i];
    }
    return different == 0;
  }

  String encode() => jsonEncode({
    'v': 1,
    'root': rootId,
    'secret': base64.encode(key.secret),
    'public': base64.encode(key.publicKey),
    'peers': [for (final peer in peers.values) peer.toJson()],
    'removed': removedKeys.toList(),
    'removedAt': removedDevices,
    'dropped': [for (final peer in dropped) peer.toJson()],
    'issued': [for (final ticket in issued) ticket.toJson()],
    'tickets': {
      for (final entry in tickets.entries)
        entry.key: base64.encode(entry.value),
    },
  });

  /// Null for anything but what [encode] wrote for the root with [rootId].
  static SyncPeers? tryDecode(String? text, {required String rootId}) {
    if (text == null) return null;
    try {
      final j = jsonDecode(text) as Map<String, dynamic>;
      if (j['v'] != 1 || j['root'] != rootId) return null;
      List<SyncPeer> listed(List<dynamic> peers) => [
        for (final p in peers)
          SyncPeer.fromJson((p as Map).cast<String, dynamic>()),
      ];
      final peers = listed(j['peers'] as List);
      return SyncPeers(
        rootId: rootId,
        key: SyncKey(
          secret: base64.decode(j['secret'] as String),
          publicKey: base64.decode(j['public'] as String),
        ),
        peers: {for (final peer in peers) peer.installId: peer},
        removedKeys: {...(j['removed'] as List).cast<String>()},
        // Neither is in a list stored before they were kept.
        removedDevices: {
          ...((j['removedAt'] as Map?) ?? const {}).cast<String, int>(),
        },
        dropped: listed((j['dropped'] as List?) ?? const []),
        issued: [
          for (final t in j['issued'] as List)
            SyncTicket.fromJson((t as Map).cast<String, dynamic>()),
        ],
        tickets: {
          for (final entry in (j['tickets'] as Map).entries)
            entry.key as String: base64.decode(entry.value as String),
        },
      );
    } on Object {
      return null;
    }
  }
}

/// How many bytes a nonce has, and a commitment to one.
const syncCheckLength = 32;

/// This device's part in the number of one connection.
Uint8List newSyncNonce() {
  final random = Random.secure();
  return Uint8List.fromList([
    for (var i = 0; i < syncCheckLength; i++) random.nextInt(256),
  ]);
}

/// What the device with the key [from] says to the one with [to] before either
/// shows its nonce. A device between two others would otherwise choose its own
/// after seeing theirs, until both screens show one number. With both keys in
/// it, it cannot be passed on as somebody else's either.
Uint8List syncCheckCommitment({
  required Uint8List from,
  required Uint8List to,
  required Uint8List nonce,
}) => Uint8List.fromList(
  sha256.convert([
    ...ascii.encode('raindrop/device-sync/check-commitment/v1\n'),
    ...from,
    ...to,
    ...nonce,
  ]).bytes,
);

/// Twenty digits that are the same on two devices only if each sees the
/// other's real key: what the person compares before approving a device that
/// was not paired from here. Both nonces are in it, so each connection has its
/// own, and nobody can look for keys that give the same one beforehand.
String syncCheckNumber({
  required Uint8List ownKey,
  required Uint8List ownNonce,
  required Uint8List peerKey,
  required Uint8List peerNonce,
}) {
  final sides =
      [(key: ownKey, nonce: ownNonce), (key: peerKey, nonce: peerNonce)]
        ..sort((x, y) {
          for (var i = 0; i < x.key.length && i < y.key.length; i++) {
            if (x.key[i] != y.key[i]) return x.key[i].compareTo(y.key[i]);
          }
          return x.key.length.compareTo(y.key.length);
        });
  final digest = sha256.convert([
    ...ascii.encode('raindrop/device-sync/check-number/v1\n'),
    for (final side in sides) ...side.key,
    for (final side in sides) ...side.nonce,
  ]).bytes;
  // Five bytes are far more than five digits need, so each group is even.
  return [
    for (var group = 0; group < 4; group++)
      (digest
                  .skip(group * 5)
                  .take(5)
                  .fold<int>(0, (value, byte) => (value << 8) | byte) %
              100000)
          .toString()
          .padLeft(5, '0'),
  ].join(' ');
}
