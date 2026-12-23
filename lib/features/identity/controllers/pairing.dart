import 'dart:convert';
import 'dart:typed_data';

import '../../../core/storage/identity_store.dart';
import '../models/sync_peers.dart';
import '../models/vault.dart';

/// What a new device shows for one of the person's paired devices to scan or
/// type: the relay's id for the pairing, a commitment to the offer the new
/// device made, so a relay that swapped in an offer of its own is caught, and
/// a code secret the approval is sealed to, so a relay that sealed a payload
/// of its own is caught too. The code secret never goes to the relay.
///
/// Written `RDP2-<pairing id>-<commitment in base32>-<code secret in base32>`;
/// parsing forgives case, spaces and line breaks, because half the time it is
/// typed by hand.
class PairingCode {
  const PairingCode({
    required this.pairingId,
    required this.commitment,
    required this.codeSecret,
  });

  final String pairingId;
  final Uint8List commitment;
  final Uint8List codeSecret;

  static const _prefix = 'RDP2';
  static const _alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';

  @override
  String toString() =>
      '$_prefix-$pairingId-${_base32(commitment)}-${_base32(codeSecret)}';

  static PairingCode? tryParse(String text) {
    final parts = text.toUpperCase().replaceAll(RegExp(r'\s'), '').split('-');
    if (parts.length != 4 || parts[0] != _prefix || parts[1].isEmpty) {
      return null;
    }
    final commitment = _unbase32(parts[2]);
    if (commitment == null || commitment.length != 16) return null;
    final codeSecret = _unbase32(parts[3]);
    if (codeSecret == null || codeSecret.length != 16) return null;
    return PairingCode(
      pairingId: parts[1],
      commitment: commitment,
      codeSecret: codeSecret,
    );
  }

  static String _base32(Uint8List bytes) {
    final out = StringBuffer();
    var buffer = 0, bits = 0;
    for (final byte in bytes) {
      buffer = (buffer << 8) | byte;
      bits += 8;
      while (bits >= 5) {
        out.write(_alphabet[(buffer >> (bits - 5)) & 31]);
        bits -= 5;
      }
    }
    if (bits > 0) out.write(_alphabet[(buffer << (5 - bits)) & 31]);
    return out.toString();
  }

  static Uint8List? _unbase32(String text) {
    final out = <int>[];
    var buffer = 0, bits = 0;
    for (final unit in text.codeUnits) {
      final value = _alphabet.indexOf(String.fromCharCode(unit));
      if (value < 0) return null;
      buffer = ((buffer << 5) | value) & 0xffffffff;
      bits += 5;
      if (bits >= 8) {
        out.add((buffer >> (bits - 8)) & 0xff);
        bits -= 8;
      }
    }
    return Uint8List.fromList(out);
  }
}

/// How a device being paired gets the person's message history, and stays in
/// step afterwards: straight from the device that paired it, over the network
/// they share. It travels sealed, inside the [PairingPayload].
class SyncInvitation {
  const SyncInvitation({
    required this.from,
    required this.ticket,
    required this.addresses,
    required this.port,
    this.peers = const [],
  });

  /// The device that paired it, for the new one to approve.
  final SyncPeer from;

  /// What the new device shows it, so that it is approved there in turn.
  final Uint8List ticket;

  /// Where it was listening just now. Later the two find each other.
  final List<String> addresses;
  final int port;

  /// The person's other devices that are approved already.
  final List<SyncPeer> peers;

  Map<String, dynamic> toJson() => {
    'from': from.toJson(),
    'ticket': base64.encode(ticket),
    'addresses': addresses,
    'port': port,
    'peers': [for (final peer in peers) peer.toJson()],
  };

  factory SyncInvitation.fromJson(Map<String, dynamic> j) => SyncInvitation(
    from: SyncPeer.fromJson((j['from'] as Map).cast<String, dynamic>()),
    ticket: base64.decode(j['ticket'] as String),
    addresses: (j['addresses'] as List).cast<String>(),
    port: j['port'] as int,
    peers: [
      for (final p in j['peers'] as List)
        SyncPeer.fromJson((p as Map).cast<String, dynamic>()),
    ],
  );
}

/// What a paired device hands a new one, sealed to it: the person's whole
/// identity and the vault as that device knows it. This is the only thing
/// that ever carries the authenticator's secret between devices.
class PairingPayload {
  const PairingPayload({
    required this.identity,
    required this.vault,
    this.sync,
  });

  final ClientIdentity identity;
  final Vault vault;

  /// Null when the person chose not to copy their messages, or from a build
  /// that could not.
  final SyncInvitation? sync;

  Uint8List toBytes() => Uint8List.fromList(
    utf8.encode(
      jsonEncode({
        'v': 1,
        'root': base64.encode(identity.root),
        'recoverySeed': base64.encode(identity.recoverySeed),
        if (identity.recoveryUpdatedAtMs > 0)
          'recoveryUpdatedAt': identity.recoveryUpdatedAtMs,
        if (identity.recoveryRecipient != null)
          'recoveryRecipient': base64.encode(identity.recoveryRecipient!),
        if (identity.authenticatorSecret != null)
          'authenticator': base64.encode(identity.authenticatorSecret!),
        'vault': vault.toJson(),
        'sync': ?sync?.toJson(),
      }),
    ),
  );

  /// Null for bytes that are not a payload this build understands.
  static PairingPayload? tryFromBytes(Uint8List bytes) {
    try {
      final json = jsonDecode(utf8.decode(bytes));
      if (json is! Map || json['v'] != 1) return null;
      final authenticator = json['authenticator'] as String?;
      final recipient = json['recoveryRecipient'] as String?;
      return PairingPayload(
        identity: ClientIdentity(
          root: base64.decode(json['root'] as String),
          recoverySeed: base64.decode(json['recoverySeed'] as String),
          recoveryUpdatedAtMs: json['recoveryUpdatedAt'] as int? ?? 0,
          recoveryRecipient: recipient == null
              ? null
              : base64.decode(recipient),
          authenticatorSecret: authenticator == null
              ? null
              : base64.decode(authenticator),
        ),
        vault: Vault.fromJson((json['vault'] as Map).cast<String, dynamic>()),
        sync: _invitation(json['sync']),
      );
    } on Object {
      return null;
    }
  }

  /// The identity is worth having without it.
  static SyncInvitation? _invitation(Object? json) {
    if (json is! Map) return null;
    try {
      return SyncInvitation.fromJson(json.cast<String, dynamic>());
    } on Object {
      return null;
    }
  }
}
