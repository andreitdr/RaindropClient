import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/core/sync/local_network.dart';

void main() {
  InternetAddress ip(String text) => InternetAddress(text);

  test('says which addresses are on the local network', () {
    final own = [ip('203.0.113.7'), ip('2001:db8:1:2::5')];
    const local = [
      '127.0.0.1',
      '127.9.9.9',
      '::1',
      '10.0.0.1',
      '172.16.0.1',
      '172.31.255.255',
      '192.168.1.20',
      '169.254.3.4',
      'fe80::1',
      'febf::1',
      'fc00::1',
      'fd12:3456::9',
      '::ffff:192.168.1.5',
      '::ffff:127.0.0.1',
      // The same network as one of the device's own addresses.
      '203.0.113.200',
      '2001:db8:1:2::ffff',
      '::ffff:203.0.113.9',
    ];
    const elsewhere = [
      '8.8.8.8',
      '172.15.0.1',
      '172.32.0.1',
      '192.169.0.1',
      '169.253.0.1',
      '11.0.0.1',
      // Carrier-grade NAT is shared with strangers.
      '100.64.0.1',
      '100.127.255.254',
      '::ffff:100.64.0.1',
      'fec0::1',
      'fe00::1',
      '2001:db8:9::1',
      '2001:db8:1:3::5',
      '203.0.114.7',
      '::ffff:8.8.8.8',
      '::',
    ];
    for (final address in local) {
      expect(isOnLocalNetwork(ip(address), own), isTrue, reason: address);
    }
    for (final address in elsewhere) {
      expect(isOnLocalNetwork(ip(address), own), isFalse, reason: address);
    }
  });

  test('without its own addresses, goes by the fixed ranges alone', () {
    expect(isOnLocalNetwork(ip('192.168.0.9'), const []), isTrue);
    expect(isOnLocalNetwork(ip('203.0.113.200'), const []), isFalse);
    expect(isOnLocalNetwork(ip('2001:db8:1:2::ffff'), const []), isFalse);
  });

  test('an IPv4 network is not matched by an IPv6 address', () {
    final own = [ip('203.0.113.7')];
    expect(isOnLocalNetwork(ip('2001:db8::1'), own), isFalse);
    expect(isOnLocalNetwork(ip('cb00:7100::1'), own), isFalse);
  });

  test('a carrier-grade NAT address is not local even beside its own', () {
    expect(isOnLocalNetwork(ip('100.64.0.2'), [ip('100.64.0.1')]), isFalse);
  });
}
