import 'dart:io';

import 'package:bonsoir/bonsoir.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/core/sync/peer_discovery.dart';

void main() {
  const tag = 'tag';
  late BonsoirPeerDiscovery discovery;
  late List<List<FoundPeer>> shown;

  BonsoirService service(
    String name, {
    List<String> addresses = const ['192.168.1.5'],
    String? tagged = tag,
    int port = 5000,
  }) => BonsoirService(
    name: name,
    type: BonsoirPeerDiscovery.serviceType,
    port: port,
    hostAddresses: addresses,
    attributes: {'t': ?tagged},
  );

  void resolved(BonsoirService s) => discovery.apply(
    BonsoirDiscoveryServiceResolvedEvent(service: s),
    recognised: {tag},
  );

  List<FoundPeer> now() => shown.last;

  setUp(() {
    discovery = BonsoirPeerDiscovery();
    shown = [];
    discovery.peers.listen(shown.add);
  });

  test('keeps 16 devices, the first ones', () async {
    for (var i = 0; i < 200; i++) {
      resolved(service('n$i'));
    }
    await Future<void>.delayed(Duration.zero);
    expect(now(), hasLength(maxFoundPeers));
    expect(now().map((p) => p.name), [for (var i = 0; i < 16; i++) 'n$i']);
  });

  test('a device found first is still there after a flood', () async {
    resolved(service('real'));
    for (var i = 0; i < 1000; i++) {
      resolved(service('n$i'));
    }
    await Future<void>.delayed(Duration.zero);
    expect(now().first.name, 'real');
    expect(now(), hasLength(maxFoundPeers));
  });

  test('devices dialled for nothing make room, one for each new one', () async {
    for (var i = 0; i < 16; i++) {
      resolved(service('dead$i'));
    }
    // Two failures are not enough.
    for (var i = 0; i < deadAfterFailures - 1; i++) {
      discovery.dialled('dead0', reached: false);
    }
    resolved(service('real'));
    await Future<void>.delayed(Duration.zero);
    expect(now().map((p) => p.name), isNot(contains('real')));

    discovery.dialled('dead0', reached: false);
    discovery.dialled('dead5', reached: false);
    discovery.dialled('dead5', reached: false);
    discovery.dialled('dead5', reached: false);
    resolved(service('real'));
    resolved(service('real2'));
    resolved(service('real3'));
    await Future<void>.delayed(Duration.zero);
    final names = now().map((p) => p.name).toList();
    expect(names, containsAll(['real', 'real2']));
    expect(names, isNot(contains('dead0')));
    expect(names, isNot(contains('dead5')));
    expect(names, isNot(contains('real3')), reason: 'no dead one left');
    expect(names, hasLength(maxFoundPeers));
  });

  test('one that answered is not counted as dead', () async {
    for (var i = 0; i < 16; i++) {
      resolved(service('d$i'));
    }
    for (var i = 0; i < 5; i++) {
      discovery
        ..dialled('d0', reached: false)
        ..dialled('d0', reached: true);
    }
    resolved(service('new'));
    await Future<void>.delayed(Duration.zero);
    expect(now().map((p) => p.name), isNot(contains('new')));
  });

  test('keeps 4 addresses, private and link-local before the rest', () {
    // Without an interface: which names are accepted depends on the machine
    // (Linux refuses one it does not have, macOS does not).
    final best = bestAddresses(
      [
        '8.8.8.8',
        '1.1.1.1',
        '2001:db8::1',
        'fe80::1',
        '10.0.0.7',
        '203.0.113.9',
        '192.168.1.9',
        'fe80::2',
      ].map(InternetAddress.new),
    );
    expect(best.map((a) => a.address), [
      'fe80::1',
      '10.0.0.7',
      '192.168.1.9',
      'fe80::2',
    ]);
  });

  test('keeps 4 addresses of a device, private ones before the rest', () async {
    resolved(
      service(
        'many',
        addresses: [
          '8.8.8.8',
          '1.1.1.1',
          '2001:db8::1',
          '10.0.0.7',
          '203.0.113.9',
          '192.168.1.9',
        ],
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(now().single.addresses.map((a) => a.address), [
      '10.0.0.7',
      '192.168.1.9',
      '8.8.8.8',
      '1.1.1.1',
    ]);
  });

  test('a link-local address that names its interface is kept', () async {
    final interfaces = await NetworkInterface.list(includeLoopback: true);
    final address = [
      for (final interface in interfaces) 'fe80::1%${interface.name}',
    ].where((a) => InternetAddress.tryParse(a) != null).firstOrNull;
    if (address == null) {
      markTestSkipped('this machine has no interface with IPv6');
      return;
    }
    resolved(service('a', addresses: ['8.8.8.8', address]));
    await Future<void>.delayed(Duration.zero);
    expect(now().single.addresses.map((a) => a.address), [address, '8.8.8.8']);
  });

  test('a link-local address without its interface is dropped', () async {
    resolved(service('a', addresses: ['fe80::1', '10.0.0.2']));
    await Future<void>.delayed(Duration.zero);
    expect(now().single.addresses.single, InternetAddress('10.0.0.2'));
  });

  test('forgets a device that is lost, and what was said of it', () async {
    for (var i = 0; i < 16; i++) {
      resolved(service('d$i'));
    }
    for (var i = 0; i < 3; i++) {
      discovery.dialled('d0', reached: false);
    }
    discovery.apply(BonsoirDiscoveryServiceLostEvent(service: service('d0')));
    resolved(service('d0'));
    resolved(service('late'));
    await Future<void>.delayed(Duration.zero);
    expect(now(), hasLength(maxFoundPeers));
    expect(now().map((p) => p.name), contains('d0'));
    expect(
      now().map((p) => p.name),
      isNot(contains('late')),
      reason: 'it came back without the failures',
    );
  });

  test('ignores another tag and an announcement without a port', () async {
    resolved(service('a', tagged: 'other'));
    resolved(service('b', port: 0));
    await Future<void>.delayed(Duration.zero);
    expect(shown, isEmpty);
  });
}
