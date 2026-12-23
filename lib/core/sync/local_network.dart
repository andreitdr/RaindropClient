import 'dart:io';

import 'package:flutter/foundation.dart';

/// Whether [address] is on the local network, given this device's own
/// addresses [own]. Pure, so that it can be tested.
///
/// Sync is only meant between devices in one place, so a connection from
/// anywhere else (the internet, when the device has a public address) is not
/// one of the person's. The fixed ranges are local: loopback, the private
/// IPv4 ranges, IPv4 link-local, IPv6 link-local (fe80::/10) and unique local
/// (fc00::/7). Carrier-grade NAT (100.64.0.0/10) is not: it is shared with
/// strangers. Any other address counts only when it shares a network with one
/// of [own]: the same first 64 bits for IPv6, the same first 24 bits for IPv4.
/// Dart does not give the netmask, so those are the usual sizes, not known
/// ones.
bool isOnLocalNetwork(InternetAddress address, Iterable<InternetAddress> own) {
  final bytes = _plain(address);
  if (bytes == null) return false;
  if (bytes.length == 4) {
    final [a, b, ...] = bytes;
    if (a == 127) return true;
    if (a == 100 && b >= 64 && b <= 127) return false;
    if (a == 10 || (a == 172 && b >= 16 && b <= 31)) return true;
    if (a == 192 && b == 168) return true;
    if (a == 169 && b == 254) return true;
  } else {
    if (_isLoopback6(bytes)) return true;
    if (bytes[0] == 0xfe && (bytes[1] & 0xc0) == 0x80) return true;
    if ((bytes[0] & 0xfe) == 0xfc) return true;
  }
  final prefix = bytes.length == 4 ? 3 : 8;
  for (final mine in own) {
    final other = _plain(mine);
    if (other == null || other.length != bytes.length) continue;
    var same = true;
    for (var i = 0; i < prefix && same; i++) {
      same = bytes[i] == other[i];
    }
    if (same) return true;
  }
  return false;
}

bool _isLoopback6(Uint8List bytes) {
  for (var i = 0; i < 15; i++) {
    if (bytes[i] != 0) return false;
  }
  return bytes[15] == 1;
}

/// The address's bytes, with an IPv4 address written as IPv6
/// (`::ffff:a.b.c.d`) given as the IPv4 one it is.
Uint8List? _plain(InternetAddress address) {
  final bytes = address.rawAddress;
  if (bytes.length == 4) return bytes;
  if (bytes.length != 16) return null;
  for (var i = 0; i < 10; i++) {
    if (bytes[i] != 0) return bytes;
  }
  if (bytes[10] == 0xff && bytes[11] == 0xff) {
    return Uint8List.sublistView(bytes, 12);
  }
  return bytes;
}

/// How long this device's own addresses are kept: networks change, but not
/// with every connection.
const ownAddressesLife = Duration(seconds: 30);

List<InternetAddress>? _ownAddresses;
Stopwatch? _readAt;

/// This device's own addresses, read when needed and kept for
/// [ownAddressesLife]. Empty when they cannot be read, and then not kept, so
/// that callers fall back on the fixed ranges alone.
Future<List<InternetAddress>> ownAddresses() async {
  final kept = _ownAddresses;
  if (kept != null && _readAt!.elapsed < ownAddressesLife) return kept;
  try {
    final interfaces = await NetworkInterface.list(includeLinkLocal: false);
    final read = [
      for (final interface in interfaces)
        for (final address in interface.addresses)
          if (!address.isLoopback) address,
    ];
    _ownAddresses = read;
    _readAt = Stopwatch()..start();
    return read;
  } on Object catch (e) {
    debugPrint('device sync: own addresses: $e');
    return const [];
  }
}
