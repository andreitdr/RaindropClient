import 'dart:convert';
import 'dart:typed_data';

import '../../../core/crypto/secret_id.dart';

export '../../../core/crypto/secret_id.dart';

/// One server the person is on, as every device of theirs needs to know it:
/// where it is, the keys to trust it by, and the account there. Each device
/// derives the account from the root — except one the person took over with
/// a claim code, which kept its old id; [accountId] says which.
class VaultServer {
  const VaultServer({
    required this.host,
    required this.port,
    required this.displayName,
    required this.fingerprint,
    required this.identityKey,
    required this.updatedAtMs,
    this.accountId,
  });

  final String host;
  final int port;
  final String displayName;

  /// The server's pinned TLS fingerprint and identity key. A device that
  /// learns of a server from the vault trusts these rather than whatever the
  /// address answers with — the same pins the first device made.
  final String fingerprint;
  final Uint8List identityKey;
  final int updatedAtMs;

  /// The account on this server. Null in a vault written before this was
  /// carried: the root's derivation, as it then always was.
  final String? accountId;

  String get key => '$host:$port';

  Map<String, dynamic> toJson() => {
    'host': host,
    'port': port,
    'name': displayName,
    'fingerprint': fingerprint,
    'identityKey': base64.encode(identityKey),
    'updatedAt': updatedAtMs,
    'accountId': ?accountId,
  };

  factory VaultServer.fromJson(Map<String, dynamic> j) => VaultServer(
    host: j['host'] as String,
    port: j['port'] as int,
    displayName: j['name'] as String,
    fingerprint: j['fingerprint'] as String,
    identityKey: base64.decode(j['identityKey'] as String),
    updatedAtMs: j['updatedAt'] as int,
    accountId: j['accountId'] as String?,
  );
}

/// One of the person's paired devices, for the device list. Names live here
/// and nowhere else: no server is told what a device is called.
class VaultDevice {
  const VaultDevice({
    required this.installId,
    required this.name,
    required this.platform,
    required this.updatedAtMs,
    this.deviceIds = const {},
    this.removed = false,
  });

  final String installId;
  final String name;
  final String platform;
  final int updatedAtMs;

  /// This device's id on each server it has signed in to, by `host:port`:
  /// the only thing that links its name here to the nameless device a server
  /// lists, and so what removing a lost device goes by. Empty in an entry
  /// written before this was carried.
  final Map<String, String> deviceIds;

  /// The person took this device off their accounts. The entry stays,
  /// because merging never drops one; it is only no longer shown.
  final bool removed;

  VaultDevice copyWith({
    String? name,
    int? updatedAtMs,
    Map<String, String>? deviceIds,
    bool? removed,
  }) => VaultDevice(
    installId: installId,
    name: name ?? this.name,
    platform: platform,
    updatedAtMs: updatedAtMs ?? this.updatedAtMs,
    deviceIds: deviceIds ?? this.deviceIds,
    removed: removed ?? this.removed,
  );

  Map<String, dynamic> toJson() => {
    'id': installId,
    'name': name,
    'platform': platform,
    'updatedAt': updatedAtMs,
    if (deviceIds.isNotEmpty)
      'deviceIds': {
        for (final key in deviceIds.keys.toList()..sort()) key: deviceIds[key],
      },
    if (removed) 'removed': true,
  };

  factory VaultDevice.fromJson(Map<String, dynamic> j) => VaultDevice(
    installId: j['id'] as String,
    name: j['name'] as String,
    platform: j['platform'] as String,
    updatedAtMs: j['updatedAt'] as int,
    deviceIds: ((j['deviceIds'] as Map?) ?? const {}).cast<String, String>(),
    removed: j['removed'] as bool? ?? false,
  );
}

/// What follows a person from device to device: the servers they are on and
/// the devices they have paired. Every server they are on holds a copy,
/// sealed under their root, so a device that reaches any one of them learns
/// of all the others.
///
/// It only grows: merging keeps the newer of two entries and never drops
/// one, because two devices editing apart must not lose each other's
/// additions. Removing a server from one device is that device's business
/// (`AppPrefs.hiddenServers`); it is not recorded here.
class Vault {
  const Vault({
    this.servers = const {},
    this.devices = const {},
    this.authenticatorId = '',
    this.authenticatorUpdatedAtMs = 0,
    this.recoveryId = '',
    this.recoveryUpdatedAtMs = 0,
    this.recoverySeed,
  });

  /// By `host:port`.
  final Map<String, VaultServer> servers;

  /// By install id.
  final Map<String, VaultDevice> devices;

  /// Which authenticator the person has, as a short fingerprint of its
  /// secret ([authenticatorIdOf]) — never the secret, which must not be
  /// anywhere the recovery words can reach. Empty when they have none. It is
  /// how a device learns that the authenticator was replaced or removed on
  /// another one, and so that the secret it holds is no longer the one.
  final String authenticatorId;
  final int authenticatorUpdatedAtMs;

  /// Which recovery words the person has, as a short fingerprint of their
  /// seed ([recoveryIdOf]), since they last made new ones. Zero for the time
  /// when they never have.
  final String recoveryId;
  final int recoveryUpdatedAtMs;

  /// That seed, so the person's other devices stop sealing the root for the
  /// old words. Only in the sealed copies ([toBytes]), never in [toJson].
  /// The copy this device keeps says nothing of the words at all: what it
  /// knows of them is in its identity. Whoever opens a vault
  /// holds the root already, which is all the seed leads to: the words, and
  /// the key that makes recovery authorities, do not follow from it.
  final Uint8List? recoverySeed;

  /// The devices the person still has, by name.
  List<VaultDevice> get activeDevices =>
      devices.values.where((d) => !d.removed).toList()
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

  bool get isEmpty => servers.isEmpty && devices.isEmpty;

  Vault withAuthenticator(String id, int updatedAtMs) => Vault(
    servers: servers,
    devices: devices,
    authenticatorId: id,
    authenticatorUpdatedAtMs: updatedAtMs,
    recoveryId: recoveryId,
    recoveryUpdatedAtMs: recoveryUpdatedAtMs,
    recoverySeed: recoverySeed,
  );

  /// With [seed] as the current recovery words', since [updatedAtMs]; null
  /// for a vault that says nothing about them.
  Vault withRecovery(Uint8List? seed, int updatedAtMs) => Vault(
    servers: servers,
    devices: devices,
    authenticatorId: authenticatorId,
    authenticatorUpdatedAtMs: authenticatorUpdatedAtMs,
    recoveryId: seed == null ? '' : recoveryIdOf(seed),
    recoveryUpdatedAtMs: seed == null ? 0 : updatedAtMs,
    recoverySeed: seed,
  );

  Vault merge(Vault other) {
    final mergedServers = {...servers};
    for (final entry in other.servers.entries) {
      final mine = mergedServers[entry.key];
      if (mine == null || entry.value.updatedAtMs > mine.updatedAtMs) {
        mergedServers[entry.key] = entry.value;
      }
    }
    final mergedDevices = {...devices};
    for (final entry in other.devices.entries) {
      final mine = mergedDevices[entry.key];
      if (mine == null || entry.value.updatedAtMs > mine.updatedAtMs) {
        mergedDevices[entry.key] = entry.value;
      }
    }
    final theirsIsNewer =
        other.authenticatorUpdatedAtMs > authenticatorUpdatedAtMs;
    final recovery = other.recoveryUpdatedAtMs > recoveryUpdatedAtMs
        ? other
        : this;
    return Vault(
      servers: mergedServers,
      devices: mergedDevices,
      authenticatorId: theirsIsNewer ? other.authenticatorId : authenticatorId,
      authenticatorUpdatedAtMs: theirsIsNewer
          ? other.authenticatorUpdatedAtMs
          : authenticatorUpdatedAtMs,
      recoveryId: recovery.recoveryId,
      recoveryUpdatedAtMs: recovery.recoveryUpdatedAtMs,
      recoverySeed: recovery.recoverySeed,
    );
  }

  Vault _with({
    Map<String, VaultServer>? servers,
    Map<String, VaultDevice>? devices,
  }) => Vault(
    servers: servers ?? this.servers,
    devices: devices ?? this.devices,
    authenticatorId: authenticatorId,
    authenticatorUpdatedAtMs: authenticatorUpdatedAtMs,
    recoveryId: recoveryId,
    recoveryUpdatedAtMs: recoveryUpdatedAtMs,
    recoverySeed: recoverySeed,
  );

  Vault withServer(VaultServer server) =>
      _with(servers: {...servers, server.key: server});

  Vault withDevice(VaultDevice device) =>
      _with(devices: {...devices, device.installId: device});

  Map<String, dynamic> toJson() => {
    'v': 1,
    'servers': [
      for (final key in servers.keys.toList()..sort()) servers[key]!.toJson(),
    ],
    'devices': [
      for (final key in devices.keys.toList()..sort()) devices[key]!.toJson(),
    ],
    'authenticator': {
      'id': authenticatorId,
      'updatedAt': authenticatorUpdatedAtMs,
    },
    if (recoveryUpdatedAtMs > 0)
      'recovery': {'id': recoveryId, 'updatedAt': recoveryUpdatedAtMs},
  };

  /// [now] is the clock the times are held to ([_time]); tests pass their own.
  factory Vault.fromJson(Map<String, dynamic> j, {DateTime? now}) {
    final latest =
        (now ?? DateTime.now()).millisecondsSinceEpoch +
        maxClockAhead.inMilliseconds;
    final servers = [
      for (final s in (j['servers'] as List? ?? const []))
        VaultServer.fromJson((s as Map).cast<String, dynamic>()),
    ];
    final devices = [
      for (final d in (j['devices'] as List? ?? const []))
        VaultDevice.fromJson((d as Map).cast<String, dynamic>()),
    ];
    final authenticator = (j['authenticator'] as Map?) ?? const {};
    final recovery = (j['recovery'] as Map?) ?? const {};
    final recoveryTime = _time(recovery['updatedAt'], latest);
    // Without a time there is no recovery entry, whatever else it says.
    final seed = recoveryTime > 0 ? recovery['seed'] as String? : null;
    return Vault(
      servers: {for (final s in servers) s.key: s},
      devices: {for (final d in devices) d.installId: d},
      authenticatorId: authenticator['id'] as String? ?? '',
      authenticatorUpdatedAtMs: _time(authenticator['updatedAt'], latest),
      recoveryId: recoveryTime > 0 ? recovery['id'] as String? ?? '' : '',
      recoveryUpdatedAtMs: recoveryTime,
      recoverySeed: seed == null ? null : base64.decode(seed),
    );
  }

  /// How far ahead of this device's clock a time may be, to allow for other
  /// devices' clocks being wrong.
  static const maxClockAhead = Duration(hours: 24);

  /// A time later than [latest] is nobody's: a thief could write one, and it
  /// would win every merge, with no later change ever newer.
  static int _time(Object? value, int latest) =>
      value is int && value > 0 && value <= latest && value < 4503599627370496
      ? value
      : 0;

  /// The bytes that are sealed, with the recovery seed. Entries are written
  /// in key order, so two vaults holding the same things encode the same.
  Uint8List toBytes() {
    final json = toJson();
    if (recoveryUpdatedAtMs > 0 && recoverySeed != null) {
      (json['recovery'] as Map)['seed'] = base64.encode(recoverySeed!);
    }
    return Uint8List.fromList(utf8.encode(jsonEncode(json)));
  }

  /// Null for bytes that are not a vault this build understands.
  static Vault? tryFromBytes(Uint8List bytes, {DateTime? now}) {
    try {
      final json = jsonDecode(utf8.decode(bytes));
      if (json is! Map || json['v'] != 1) return null;
      final vault = Vault.fromJson(json.cast<String, dynamic>(), now: now);
      final seed = vault.recoverySeed;
      // What it says about the words is of use only with the seed it names.
      return seed != null &&
              seed.length == 32 &&
              recoveryIdOf(seed) == vault.recoveryId
          ? vault
          : vault.withRecovery(null, 0);
    } on Object {
      return null;
    }
  }

  bool sameAs(Vault other) =>
      jsonEncode(toJson()) == jsonEncode(other.toJson());
}
