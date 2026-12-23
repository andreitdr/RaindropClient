import 'dart:convert';
import 'dart:typed_data';

import '../../../core/crypto/secret_id.dart';

export '../../../core/crypto/secret_id.dart';

/// How far ahead of this device's clock a time may be, to allow for other
/// devices' clocks being wrong.
const maxClockAhead = Duration(hours: 24);

/// [value] as a time that another device wrote, or 0 when it cannot be one.
/// Later than [maxClockAhead] it is nobody's: a thief could write one, and it
/// would win every merge, with no later change ever newer. [now] is this
/// device's clock; tests pass their own.
int timeFrom(Object? value, {DateTime? now}) {
  final latest = (now ?? DateTime.now()).add(maxClockAhead);
  return value is int && value > 0 && value <= latest.millisecondsSinceEpoch
      ? value
      : 0;
}

/// Now, or just after [earlier] when the device that wrote it had a clock
/// ahead of this one's. Other devices take it too: [timeFrom] let [earlier]
/// through here before, and what it lets through moves on with the clock, by
/// more than the millisecond added here before anybody can read this. One whose
/// clock is behind takes it that much later, as it does [earlier].
int timeAfter(int earlier, {DateTime? now}) {
  final at = (now ?? DateTime.now()).millisecondsSinceEpoch;
  return at > earlier ? at : earlier + 1;
}

/// What a server and a device have in common when two vaults are merged.
abstract class _Entry {
  const _Entry();

  int get updatedAtMs;
  bool get removed;
  Map<String, dynamic> toJson();

  /// Whether this one stands over [other]. At the same time, a removal does (an
  /// older build passes one on without saying it is one), then the one that says
  /// more (it leaves out other things too), then whichever is written larger, so
  /// that every device settles on the same.
  bool isNewerThan(_Entry other) {
    if (updatedAtMs != other.updatedAtMs) {
      return updatedAtMs > other.updatedAtMs;
    }
    if (removed != other.removed) return removed;
    final mine = canonicalJson(toJson()),
        theirs = canonicalJson(other.toJson());
    return mine.length != theirs.length
        ? mine.length > theirs.length
        : mine.compareTo(theirs) > 0;
  }
}

/// One server the person is on, as every device of theirs needs to know it:
/// where it is, the keys to trust it by, and the account there. Each device
/// derives the account from the root — except one the person took over with
/// a claim code, which kept its old id; [accountId] says which.
class VaultServer extends _Entry {
  const VaultServer({
    required this.host,
    required this.port,
    required this.displayName,
    required this.fingerprint,
    required this.identityKey,
    required this.updatedAtMs,
    this.accountId,
    this.removed = false,
  });

  final String host;
  final int port;
  final String displayName;

  /// The server's pinned TLS fingerprint and identity key. A device that
  /// learns of a server from the vault trusts these rather than whatever the
  /// address answers with — the same pins the first device made.
  final String fingerprint;
  final Uint8List identityKey;
  @override
  final int updatedAtMs;

  /// The account on this server. Null in a vault written before this was
  /// carried: the root's derivation, as it then always was.
  final String? accountId;

  /// The person took this server off all their devices. The entry stays, so
  /// that each of them learns of it and asks them; adding the server again
  /// clears it.
  @override
  final bool removed;

  String get key => '$host:$port';

  VaultServer copyWith({
    String? accountId,
    bool? removed,
    required int updatedAtMs,
  }) => VaultServer(
    host: host,
    port: port,
    displayName: displayName,
    fingerprint: fingerprint,
    identityKey: identityKey,
    updatedAtMs: updatedAtMs,
    accountId: accountId ?? this.accountId,
    removed: removed ?? this.removed,
  );

  @override
  Map<String, dynamic> toJson() => {
    'host': host,
    'port': port,
    'name': displayName,
    'fingerprint': fingerprint,
    'identityKey': base64.encode(identityKey),
    'updatedAt': updatedAtMs,
    'accountId': ?accountId,
    if (removed) 'removed': true,
  };

  /// An entry whose time is nobody's ([timeFrom]) counts as the oldest, so that
  /// anything real takes its place, and its removal does not count.
  factory VaultServer.fromJson(Map<String, dynamic> j, {DateTime? now}) {
    final at = timeFrom(j['updatedAt'], now: now);
    return VaultServer(
      host: j['host'] as String,
      port: j['port'] as int,
      displayName: j['name'] as String,
      fingerprint: j['fingerprint'] as String,
      identityKey: base64.decode(j['identityKey'] as String),
      updatedAtMs: at,
      accountId: j['accountId'] as String?,
      removed: at > 0 && (j['removed'] as bool? ?? false),
    );
  }
}

/// One of the person's settings that is the same on all their devices, and
/// when they last changed it. [value] is plain JSON; null for what it is when
/// nobody chose anything.
class VaultSetting {
  const VaultSetting(this.value, this.updatedAtMs);

  final Object? value;
  final int updatedAtMs;

  /// The time of a setting from before they were carried: later than never, and
  /// earlier than any real change.
  static const unknownTime = 1;

  /// Whether this one stands over [other]. At the same time, whichever is
  /// written larger, so that every device settles on the same.
  bool isNewerThan(VaultSetting other) => updatedAtMs != other.updatedAtMs
      ? updatedAtMs > other.updatedAtMs
      : canonicalJson(value).compareTo(canonicalJson(other.value)) > 0;
}

/// [value] as JSON with the keys of every object in order, so that the same
/// thing is always written the same.
String canonicalJson(Object? value) => jsonEncode(_ordered(value));

Object? _ordered(Object? value) => switch (value) {
  final Map<dynamic, dynamic> map => {
    for (final key in map.keys.cast<String>().toList()..sort())
      key: _ordered(map[key]),
  },
  final List<dynamic> list => [for (final item in list) _ordered(item)],
  _ => value,
};

/// One of the person's paired devices, for the device list. Names live here
/// and nowhere else: no server is told what a device is called.
class VaultDevice extends _Entry {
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
  @override
  final int updatedAtMs;

  /// This device's id on each server it has signed in to, by `host:port`:
  /// the only thing that links its name here to the nameless device a server
  /// lists, and so what removing a lost device goes by. Empty in an entry
  /// written before this was carried.
  final Map<String, String> deviceIds;

  /// The person took this device off their accounts. The entry stays,
  /// because merging never drops one; it is only no longer shown.
  @override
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

  @override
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

  /// As [VaultServer.fromJson] when the time is nobody's.
  factory VaultDevice.fromJson(Map<String, dynamic> j, {DateTime? now}) {
    final at = timeFrom(j['updatedAt'], now: now);
    return VaultDevice(
      installId: j['id'] as String,
      name: j['name'] as String,
      platform: j['platform'] as String,
      updatedAtMs: at,
      deviceIds: ((j['deviceIds'] as Map?) ?? const {}).cast<String, String>(),
      removed: at > 0 && (j['removed'] as bool? ?? false),
    );
  }
}

/// What follows a person from device to device: the servers they are on and
/// the devices they have paired. Every server they are on holds a copy,
/// sealed under their root, so a device that reaches any one of them learns
/// of all the others.
///
/// It only grows: merging keeps the newer of two entries and never drops
/// one, because two devices editing apart must not lose each other's
/// additions. Removing a server from one device is that device's business
/// (`AppPrefs.hiddenServers`) and not recorded here; removing it from all of
/// them is ([VaultServer.removed]).
class Vault {
  const Vault({
    this.servers = const {},
    this.devices = const {},
    this.settings = const {},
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

  /// By name (`VaultFollower` says which there are). Ones this build does not
  /// know are kept for the devices that do.
  final Map<String, VaultSetting> settings;

  /// The most the settings may come to, in bytes: a server keeps 256 KiB for a
  /// vault, and the servers and devices come first.
  static const maxSettingsBytes = 64 * 1024;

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

  /// The servers the person is on.
  Iterable<VaultServer> get activeServers =>
      servers.values.where((s) => !s.removed);

  bool get isEmpty => servers.isEmpty && devices.isEmpty;

  Vault withAuthenticator(String id, int updatedAtMs) => Vault(
    servers: servers,
    devices: devices,
    settings: settings,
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
    settings: settings,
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
      if (mine == null || entry.value.isNewerThan(mine)) {
        mergedServers[entry.key] = entry.value;
      }
    }
    final mergedDevices = {...devices};
    for (final entry in other.devices.entries) {
      final mine = mergedDevices[entry.key];
      if (mine == null || entry.value.isNewerThan(mine)) {
        mergedDevices[entry.key] = entry.value;
      }
    }
    final mergedSettings = {...settings};
    for (final entry in other.settings.entries) {
      final mine = mergedSettings[entry.key];
      if (mine == null || entry.value.isNewerThan(mine)) {
        mergedSettings[entry.key] = entry.value;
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
      settings: _within(mergedSettings),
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
    Map<String, VaultSetting>? settings,
  }) => Vault(
    servers: servers ?? this.servers,
    devices: devices ?? this.devices,
    settings: settings ?? this.settings,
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

  Vault withSetting(String name, VaultSetting setting) =>
      _with(settings: _within({...settings, name: setting}));

  /// [settings] with the ones changed longest ago left out until the rest fit.
  /// Every device leaves out the same, so none brings them back.
  static Map<String, VaultSetting> _within(Map<String, VaultSetting> settings) {
    int size(MapEntry<String, VaultSetting> entry) =>
        utf8.encode(jsonEncode(entry.key)).length +
        utf8.encode(canonicalJson(entry.value.value)).length +
        32;
    final entries = settings.entries.toList()
      ..sort((a, b) {
        final byTime = b.value.updatedAtMs.compareTo(a.value.updatedAtMs);
        return byTime != 0 ? byTime : a.key.compareTo(b.key);
      });
    var total = 0;
    return {
      for (final entry in entries)
        if ((total += size(entry)) <= maxSettingsBytes) entry.key: entry.value,
    };
  }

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
    if (settings.isNotEmpty)
      'settings': {
        for (final name in settings.keys.toList()..sort())
          name: {
            'value': _ordered(settings[name]!.value),
            'updatedAt': settings[name]!.updatedAtMs,
          },
      },
  };

  /// [now] is the clock every time is held to ([timeFrom]); tests pass their
  /// own.
  factory Vault.fromJson(Map<String, dynamic> j, {DateTime? now}) {
    final clock = now ?? DateTime.now();
    final servers = [
      for (final s in (j['servers'] as List? ?? const []))
        VaultServer.fromJson((s as Map).cast<String, dynamic>(), now: clock),
    ];
    final devices = [
      for (final d in (j['devices'] as List? ?? const []))
        VaultDevice.fromJson((d as Map).cast<String, dynamic>(), now: clock),
    ];
    final authenticator = (j['authenticator'] as Map?) ?? const {};
    final recovery = (j['recovery'] as Map?) ?? const {};
    final recoveryTime = timeFrom(recovery['updatedAt'], now: clock);
    // Without a time there is no recovery entry, whatever else it says.
    final seed = recoveryTime > 0 ? recovery['seed'] as String? : null;
    return Vault(
      servers: {for (final s in servers) s.key: s},
      devices: {for (final d in devices) d.installId: d},
      settings: _within({
        for (final entry in ((j['settings'] as Map?) ?? const {}).entries)
          if (entry.value case final Map<dynamic, dynamic> setting)
            if (timeFrom(setting['updatedAt'], now: clock) case final at
                when at > 0)
              entry.key as String: VaultSetting(setting['value'], at),
      }),
      authenticatorId: authenticator['id'] as String? ?? '',
      authenticatorUpdatedAtMs: timeFrom(
        authenticator['updatedAt'],
        now: clock,
      ),
      recoveryId: recoveryTime > 0 ? recovery['id'] as String? ?? '' : '',
      recoveryUpdatedAtMs: recoveryTime,
      recoverySeed: seed == null ? null : base64.decode(seed),
    );
  }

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
