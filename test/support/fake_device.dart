import 'package:flutter/foundation.dart';
import 'package:raindrop_client/core/crypto/device_channel.dart';
import 'package:raindrop_client/core/crypto/mls_crypto_engine.dart';
import 'package:raindrop_client/core/crypto/synced_store.dart';
import 'package:raindrop_client/core/network/grpc/protocol.dart' as pb;
import 'package:raindrop_client/features/identity/controllers/device_sync_session.dart';

/// One device: its key, its stores by account id, and whom it approves.
class FakeDevice implements DeviceSyncHost {
  FakeDevice(this.name, this.key);

  final String name;
  final SyncKey key;
  final open = <String, MlsCryptoEngine>{};

  /// Stores that stand in for an open one of the same account id.
  final instead = <String, SyncedStore>{};
  final approved = <String>{};
  final tickets = <String, Uint8List>{};
  Uint8List? ticketToShow;
  DateTime? keepSince;
  Set<String> vaultItems = {};
  final learned = <String>[];

  /// Who said so, each time.
  final learnedFrom = <Uint8List>[];

  String _hex(List<int> key) => key.join(',');

  void approves(SyncKey key) => approved.add(_hex(key.publicKey));

  @override
  Uint8List get ownKey => key.publicKey;

  @override
  Future<pb.SyncHello> hello(Uint8List peerKey) async => pb.SyncHello(
    version: 1,
    installId: name,
    deviceName: 'the $name',
    ticket: ticketToShow,
  );

  /// How many times it was asked, and whether it says yes.
  int revealAsked = 0;
  bool reveals = true;

  @override
  bool mayReveal(Uint8List peerKey) {
    revealAsked++;
    return reveals;
  }

  @override
  Future<bool> admit(Uint8List peerKey, pb.SyncHello hello) async {
    if (hello.hasTicket() &&
        tickets.values.any((t) => listEquals(t, hello.ticket))) {
      tickets.clear();
      approved.add(_hex(peerKey));
    }
    return approved.contains(_hex(peerKey));
  }

  @override
  Future<pb.SyncPeers> peers() async =>
      pb.SyncPeers(peers: [pb.SyncPeer(installId: '$name knows')]);

  @override
  Future<void> learnPeers(Uint8List peerKey, pb.SyncPeers peers) async {
    learnedFrom.add(peerKey);
    learned.addAll(peers.peers.map((p) => p.installId));
  }

  // A vault that only grows, as the real one.
  @override
  Future<Uint8List> vault() async =>
      Uint8List.fromList((vaultItems.toList()..sort()).join(',').codeUnits);

  @override
  Future<bool> takeVault(Uint8List vault) async {
    vaultItems = {
      ...vaultItems,
      ...String.fromCharCodes(vault).split(',').where((s) => s.isNotEmpty),
    };
    return !listEquals(await this.vault(), vault);
  }

  @override
  Future<Map<String, SyncedStore>> stores() async => {...open, ...instead};

  @override
  SyncLimits limits() => SyncLimits(now: DateTime.now(), keepSince: keepSince);
}
