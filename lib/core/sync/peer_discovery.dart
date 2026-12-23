import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:bonsoir/bonsoir.dart';
import 'package:flutter/foundation.dart';

/// Another of the person's devices, found on the network.
@immutable
class FoundPeer {
  const FoundPeer({
    required this.name,
    required this.addresses,
    required this.port,
  });

  /// What it is announced as: random, and new each time it starts looking.
  final String name;
  final List<InternetAddress> addresses;
  final int port;
}

/// How many devices are kept at once. The announcements can be made by
/// anybody on the network, so what is kept has a limit.
const maxFoundPeers = 16;

/// How many addresses of one device are kept.
const maxPeerAddresses = 4;

/// How many times a device may have been dialled for nothing before a new one
/// may take its place.
const deadAfterFailures = 3;

/// At most [maxPeerAddresses] of [addresses], those most likely to be on the
/// same network first: private IPv4 and link-local (what a device on a home
/// network has), then loopback and unique-local, then anything else (a public
/// address is only dialled if it turns out to share this device's network).
/// The order inside each kind is kept.
List<InternetAddress> bestAddresses(Iterable<InternetAddress> addresses) {
  int rank(InternetAddress a) {
    if (a.isLinkLocal) return 0;
    final b = a.rawAddress;
    if (b.length == 4) {
      final private =
          b[0] == 10 ||
          (b[0] == 172 && b[1] >= 16 && b[1] <= 31) ||
          (b[0] == 192 && b[1] == 168);
      return private ? 0 : (a.isLoopback ? 1 : 2);
    }
    return a.isLoopback || (b[0] & 0xfe) == 0xfc ? 1 : 2;
  }

  final ranked = addresses.toList();
  // Dart's sort is not stable, so the position breaks ties.
  final position = {for (var i = 0; i < ranked.length; i++) ranked[i]: i};
  ranked.sort((a, b) {
    final byRank = rank(a).compareTo(rank(b));
    return byRank != 0 ? byRank : position[a]!.compareTo(position[b]!);
  });
  return ranked.take(maxPeerAddresses).toList();
}

/// Finds the person's other devices on the networks this one is on, and lets
/// them find it. What it finds is only worth trying: who a device is, the
/// connection proves.
abstract interface class PeerDiscovery {
  /// The devices on the network now, after every change.
  Stream<List<FoundPeer>> get peers;

  /// Announces this device at [port] under [tag], and looks for others under
  /// any of [recognised].
  Future<void> start({
    required int port,
    required String tag,
    required Set<String> recognised,
  });

  Future<void> stop();

  /// What dialling [name] came to, so that a device that never answers can
  /// make room for another.
  void dialled(String name, {required bool reached});
}

/// Over each platform's own DNS-SD: Bonjour on Apple's, `NsdManager` on
/// Android, the DNS API on Windows, Avahi on Linux.
///
/// What anybody on the network can see is that a device runs Raindrop sync. The
/// service name is random, and the tag follows from the person's root and the
/// day, so the tag names nobody and cannot be followed from one day to the next.
/// But DNS-SD also announces the device's host name (on many systems the name
/// the person gave it, such as "Anna's iPhone") and its addresses, which the
/// system chooses, not the app. Anybody on the network can read both.
class BonsoirPeerDiscovery implements PeerDiscovery {
  /// Also in both Info.plists (`NSBonjourServices`): Apple's systems answer
  /// only for the types an app lists there.
  static const serviceType = '_raindrop-sync._tcp';

  final _peers = StreamController<List<FoundPeer>>.broadcast();

  /// In the order they were found: the first stay.
  final _found = <String, FoundPeer>{};
  final _failures = <String, int>{};
  BonsoirBroadcast? _broadcast;
  BonsoirDiscovery? _discovery;
  StreamSubscription<BonsoirDiscoveryEvent>? _events;
  String _ownName = '';
  Set<String> _recognised = const {};

  @override
  Stream<List<FoundPeer>> get peers => _peers.stream;

  @override
  Future<void> start({
    required int port,
    required String tag,
    required Set<String> recognised,
  }) async {
    await stop();
    _recognised = recognised;
    final random = Random.secure();
    _ownName = [
      for (var i = 0; i < 8; i++)
        random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ].join();

    final discovery = _discovery = BonsoirDiscovery(
      type: serviceType,
      printLogs: false,
    );
    await discovery.initialize();
    _events = discovery.eventStream?.listen(
      _apply,
      onError: (Object e) => debugPrint('device sync: looking: $e'),
    );
    await discovery.start();

    final broadcast = _broadcast = BonsoirBroadcast(
      printLogs: false,
      service: BonsoirService(
        name: _ownName,
        type: serviceType,
        port: port,
        attributes: {'v': '1', 't': tag},
      ),
    );
    await broadcast.initialize();
    await broadcast.start();
  }

  void _apply(BonsoirDiscoveryEvent event) {
    switch (event) {
      case BonsoirDiscoveryServiceFoundEvent(:final service):
        if (service.name == _ownName) return;
        final resolver = _discovery?.serviceResolver;
        if (resolver != null) unawaited(_resolve(service, resolver));
      case BonsoirDiscoveryServiceResolvedEvent(:final service) ||
          BonsoirDiscoveryServiceUpdatedEvent(:final service):
        _keep(service);
      case BonsoirDiscoveryServiceLostEvent(:final service):
        _failures.remove(service.name);
        if (_found.remove(service.name) != null) _publish();
      default:
        break;
    }
  }

  Future<void> _resolve(
    BonsoirService service,
    ServiceResolver resolver,
  ) async {
    try {
      await resolver.resolveService(service);
    } on Object catch (e) {
      debugPrint('device sync: ${service.name} could not be looked up: $e');
    }
  }

  /// For tests: what the plugin would say, without the plugin.
  @visibleForTesting
  void apply(BonsoirDiscoveryEvent event, {Set<String>? recognised}) {
    if (recognised != null) _recognised = recognised;
    _apply(event);
  }

  @override
  void dialled(String name, {required bool reached}) {
    if (!_found.containsKey(name)) return;
    if (reached) {
      _failures.remove(name);
    } else {
      _failures[name] = (_failures[name] ?? 0) + 1;
    }
  }

  void _keep(BonsoirService service) {
    if (service.name == _ownName ||
        !_recognised.contains(service.attributes['t'])) {
      return;
    }
    final addresses = bestAddresses([
      // Anybody can announce any number, so only the first are looked at.
      for (final text in service.hostAddresses.take(64))
        if (InternetAddress.tryParse(text) case final address?)
          // One only good on a certain interface, without saying which.
          if (!address.isLinkLocal || text.contains('%')) address,
    ]);
    if (addresses.isEmpty || service.port <= 0) return;
    if (!_found.containsKey(service.name) && _found.length >= maxFoundPeers) {
      // Full: the devices that were here first stay, so a flood of new
      // names cannot push a real one out. Only one that was dialled for
      // nothing several times makes room, so that whoever came first cannot
      // keep a real device out for ever either.
      final dead = _found.keys.firstWhere(
        (name) => (_failures[name] ?? 0) >= deadAfterFailures,
        orElse: () => '',
      );
      if (dead.isEmpty) return;
      _found.remove(dead);
      _failures.remove(dead);
    }
    _found[service.name] = FoundPeer(
      name: service.name,
      addresses: addresses,
      port: service.port,
    );
    _publish();
  }

  void _publish() {
    if (!_peers.isClosed) _peers.add(_found.values.toList());
  }

  @override
  Future<void> stop() async {
    final broadcast = _broadcast;
    final discovery = _discovery;
    _broadcast = null;
    _discovery = null;
    await _events?.cancel();
    _events = null;
    _found.clear();
    _failures.clear();
    for (final stopping in [broadcast?.stop, discovery?.stop]) {
      try {
        await stopping?.call();
      } on Object catch (e) {
        debugPrint('device sync: stopping: $e');
      }
    }
  }
}
