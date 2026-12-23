// This is a generated file - do not edit.
//
// Generated from raindrop/v1/device_sync.proto.

// @dart = 3.3

// ignore_for_file: annotate_overrides, camel_case_types, comment_references
// ignore_for_file: constant_identifier_names
// ignore_for_file: curly_braces_in_flow_control_structures
// ignore_for_file: deprecated_member_use_from_same_package, library_prefixes
// ignore_for_file: non_constant_identifier_names, prefer_relative_imports

import 'dart:core' as $core;

import 'package:fixnum/fixnum.dart' as $fixnum;
import 'package:protobuf/protobuf.dart' as $pb;

export 'package:protobuf/protobuf.dart' show GeneratedMessageGenericExtensions;

enum DeviceSyncFrame_Frame {
  hello,
  refused,
  peers,
  vault,
  stores,
  pull,
  offer,
  want,
  records,
  reveal,
  notSet
}

/// What two paired devices of one person say to each other over the direct connection between them, so that
/// both hold the same messages, servers and settings. No server ever sees any of it: the connection is
/// encrypted from device to device (RaindropCrypto/docs/device-sync.md) and passes through nothing but the
/// network the two share.
///
/// Each frame of that connection is one of these, encoded. Both sides send hello first, once, and reveal once
/// they have the other's. A side says nothing more until it has approved the other's key, which it does on its
/// own: refused is all else a device hears from one that has not.
class DeviceSyncFrame extends $pb.GeneratedMessage {
  factory DeviceSyncFrame({
    SyncHello? hello,
    SyncRefused? refused,
    SyncPeers? peers,
    SyncVault? vault,
    SyncStores? stores,
    SyncPull? pull,
    SyncOffer? offer,
    SyncWant? want,
    SyncRecords? records,
    SyncReveal? reveal,
  }) {
    final result = DeviceSyncFrame._();
    if (hello != null) result.hello = hello;
    if (refused != null) result.refused = refused;
    if (peers != null) result.peers = peers;
    if (vault != null) result.vault = vault;
    if (stores != null) result.stores = stores;
    if (pull != null) result.pull = pull;
    if (offer != null) result.offer = offer;
    if (want != null) result.want = want;
    if (records != null) result.records = records;
    if (reveal != null) result.reveal = reveal;
    return result;
  }

  DeviceSyncFrame._();

  factory DeviceSyncFrame.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      DeviceSyncFrame()..mergeFromBuffer(data, registry);
  factory DeviceSyncFrame.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      DeviceSyncFrame()..mergeFromJson(json, registry);

  static const $core.Map<$core.int, DeviceSyncFrame_Frame>
      _DeviceSyncFrame_FrameByTag = {
    1: DeviceSyncFrame_Frame.hello,
    2: DeviceSyncFrame_Frame.refused,
    3: DeviceSyncFrame_Frame.peers,
    4: DeviceSyncFrame_Frame.vault,
    5: DeviceSyncFrame_Frame.stores,
    6: DeviceSyncFrame_Frame.pull,
    7: DeviceSyncFrame_Frame.offer,
    8: DeviceSyncFrame_Frame.want,
    9: DeviceSyncFrame_Frame.records,
    10: DeviceSyncFrame_Frame.reveal,
    0: DeviceSyncFrame_Frame.notSet
  };
  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'DeviceSyncFrame',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: DeviceSyncFrame.$_createMessage)
    ..oo(0, [1, 2, 3, 4, 5, 6, 7, 8, 9, 10])
    ..aOM<SyncHello>(1, _omitFieldNames ? '' : 'hello',
        subBuilder: SyncHello.$_createMessage)
    ..aOM<SyncRefused>(2, _omitFieldNames ? '' : 'refused',
        subBuilder: SyncRefused.$_createMessage)
    ..aOM<SyncPeers>(3, _omitFieldNames ? '' : 'peers',
        subBuilder: SyncPeers.$_createMessage)
    ..aOM<SyncVault>(4, _omitFieldNames ? '' : 'vault',
        subBuilder: SyncVault.$_createMessage)
    ..aOM<SyncStores>(5, _omitFieldNames ? '' : 'stores',
        subBuilder: SyncStores.$_createMessage)
    ..aOM<SyncPull>(6, _omitFieldNames ? '' : 'pull',
        subBuilder: SyncPull.$_createMessage)
    ..aOM<SyncOffer>(7, _omitFieldNames ? '' : 'offer',
        subBuilder: SyncOffer.$_createMessage)
    ..aOM<SyncWant>(8, _omitFieldNames ? '' : 'want',
        subBuilder: SyncWant.$_createMessage)
    ..aOM<SyncRecords>(9, _omitFieldNames ? '' : 'records',
        subBuilder: SyncRecords.$_createMessage)
    ..aOM<SyncReveal>(10, _omitFieldNames ? '' : 'reveal',
        subBuilder: SyncReveal.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  DeviceSyncFrame clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  DeviceSyncFrame copyWith(void Function(DeviceSyncFrame) updates) =>
      super.copyWith((message) => updates(message as DeviceSyncFrame))
          as DeviceSyncFrame;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use DeviceSyncFrame() / DeviceSyncFrame.new instead')
  static DeviceSyncFrame create() => DeviceSyncFrame._();
  static $pb.GeneratedMessage $_createMessage() => DeviceSyncFrame._();
  @$core.override
  DeviceSyncFrame createEmptyInstance() => DeviceSyncFrame._();
  @$core.pragma('dart2js:noInline')
  static DeviceSyncFrame getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<DeviceSyncFrame>(
          DeviceSyncFrame.$_createMessage);
  static DeviceSyncFrame? _defaultInstance;

  @$pb.TagNumber(1)
  @$pb.TagNumber(2)
  @$pb.TagNumber(3)
  @$pb.TagNumber(4)
  @$pb.TagNumber(5)
  @$pb.TagNumber(6)
  @$pb.TagNumber(7)
  @$pb.TagNumber(8)
  @$pb.TagNumber(9)
  @$pb.TagNumber(10)
  DeviceSyncFrame_Frame whichFrame() =>
      _DeviceSyncFrame_FrameByTag[$_whichOneof(0)]!;
  @$pb.TagNumber(1)
  @$pb.TagNumber(2)
  @$pb.TagNumber(3)
  @$pb.TagNumber(4)
  @$pb.TagNumber(5)
  @$pb.TagNumber(6)
  @$pb.TagNumber(7)
  @$pb.TagNumber(8)
  @$pb.TagNumber(9)
  @$pb.TagNumber(10)
  void clearFrame() => $_clearField($_whichOneof(0));

  @$pb.TagNumber(1)
  SyncHello get hello => $_getN(0);
  @$pb.TagNumber(1)
  set hello(SyncHello value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasHello() => $_has(0);
  @$pb.TagNumber(1)
  void clearHello() => $_clearField(1);
  @$pb.TagNumber(1)
  SyncHello ensureHello() => $_ensure(0);

  @$pb.TagNumber(2)
  SyncRefused get refused => $_getN(1);
  @$pb.TagNumber(2)
  set refused(SyncRefused value) => $_setField(2, value);
  @$pb.TagNumber(2)
  $core.bool hasRefused() => $_has(1);
  @$pb.TagNumber(2)
  void clearRefused() => $_clearField(2);
  @$pb.TagNumber(2)
  SyncRefused ensureRefused() => $_ensure(1);

  @$pb.TagNumber(3)
  SyncPeers get peers => $_getN(2);
  @$pb.TagNumber(3)
  set peers(SyncPeers value) => $_setField(3, value);
  @$pb.TagNumber(3)
  $core.bool hasPeers() => $_has(2);
  @$pb.TagNumber(3)
  void clearPeers() => $_clearField(3);
  @$pb.TagNumber(3)
  SyncPeers ensurePeers() => $_ensure(2);

  @$pb.TagNumber(4)
  SyncVault get vault => $_getN(3);
  @$pb.TagNumber(4)
  set vault(SyncVault value) => $_setField(4, value);
  @$pb.TagNumber(4)
  $core.bool hasVault() => $_has(3);
  @$pb.TagNumber(4)
  void clearVault() => $_clearField(4);
  @$pb.TagNumber(4)
  SyncVault ensureVault() => $_ensure(3);

  @$pb.TagNumber(5)
  SyncStores get stores => $_getN(4);
  @$pb.TagNumber(5)
  set stores(SyncStores value) => $_setField(5, value);
  @$pb.TagNumber(5)
  $core.bool hasStores() => $_has(4);
  @$pb.TagNumber(5)
  void clearStores() => $_clearField(5);
  @$pb.TagNumber(5)
  SyncStores ensureStores() => $_ensure(4);

  @$pb.TagNumber(6)
  SyncPull get pull => $_getN(5);
  @$pb.TagNumber(6)
  set pull(SyncPull value) => $_setField(6, value);
  @$pb.TagNumber(6)
  $core.bool hasPull() => $_has(5);
  @$pb.TagNumber(6)
  void clearPull() => $_clearField(6);
  @$pb.TagNumber(6)
  SyncPull ensurePull() => $_ensure(5);

  @$pb.TagNumber(7)
  SyncOffer get offer => $_getN(6);
  @$pb.TagNumber(7)
  set offer(SyncOffer value) => $_setField(7, value);
  @$pb.TagNumber(7)
  $core.bool hasOffer() => $_has(6);
  @$pb.TagNumber(7)
  void clearOffer() => $_clearField(7);
  @$pb.TagNumber(7)
  SyncOffer ensureOffer() => $_ensure(6);

  @$pb.TagNumber(8)
  SyncWant get want => $_getN(7);
  @$pb.TagNumber(8)
  set want(SyncWant value) => $_setField(8, value);
  @$pb.TagNumber(8)
  $core.bool hasWant() => $_has(7);
  @$pb.TagNumber(8)
  void clearWant() => $_clearField(8);
  @$pb.TagNumber(8)
  SyncWant ensureWant() => $_ensure(7);

  @$pb.TagNumber(9)
  SyncRecords get records => $_getN(8);
  @$pb.TagNumber(9)
  set records(SyncRecords value) => $_setField(9, value);
  @$pb.TagNumber(9)
  $core.bool hasRecords() => $_has(8);
  @$pb.TagNumber(9)
  void clearRecords() => $_clearField(9);
  @$pb.TagNumber(9)
  SyncRecords ensureRecords() => $_ensure(8);

  @$pb.TagNumber(10)
  SyncReveal get reveal => $_getN(9);
  @$pb.TagNumber(10)
  set reveal(SyncReveal value) => $_setField(10, value);
  @$pb.TagNumber(10)
  $core.bool hasReveal() => $_has(9);
  @$pb.TagNumber(10)
  void clearReveal() => $_clearField(10);
  @$pb.TagNumber(10)
  SyncReveal ensureReveal() => $_ensure(9);
}

/// Who is speaking. A second one ends the connection.
class SyncHello extends $pb.GeneratedMessage {
  factory SyncHello({
    $core.int? version,
    $core.String? installId,
    $core.String? deviceName,
    $core.List<$core.int>? ticket,
    $core.List<$core.int>? checkCommitment,
  }) {
    final result = SyncHello._();
    if (version != null) result.version = version;
    if (installId != null) result.installId = installId;
    if (deviceName != null) result.deviceName = deviceName;
    if (ticket != null) result.ticket = ticket;
    if (checkCommitment != null) result.checkCommitment = checkCommitment;
    return result;
  }

  SyncHello._();

  factory SyncHello.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SyncHello()..mergeFromBuffer(data, registry);
  factory SyncHello.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SyncHello()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SyncHello',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: SyncHello.$_createMessage)
    ..aI(1, _omitFieldNames ? '' : 'version', fieldType: $pb.PbFieldType.OU3)
    ..aOS(2, _omitFieldNames ? '' : 'installId')
    ..aOS(3, _omitFieldNames ? '' : 'deviceName')
    ..a<$core.List<$core.int>>(
        4, _omitFieldNames ? '' : 'ticket', $pb.PbFieldType.OY)
    ..a<$core.List<$core.int>>(
        5, _omitFieldNames ? '' : 'checkCommitment', $pb.PbFieldType.OY)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SyncHello clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SyncHello copyWith(void Function(SyncHello) updates) =>
      super.copyWith((message) => updates(message as SyncHello)) as SyncHello;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use SyncHello() / SyncHello.new instead')
  static SyncHello create() => SyncHello._();
  static $pb.GeneratedMessage $_createMessage() => SyncHello._();
  @$core.override
  SyncHello createEmptyInstance() => SyncHello._();
  @$core.pragma('dart2js:noInline')
  static SyncHello getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<SyncHello>(SyncHello.$_createMessage);
  static SyncHello? _defaultInstance;

  /// 1.
  @$pb.TagNumber(1)
  $core.int get version => $_getIZ(0);
  @$pb.TagNumber(1)
  set version($core.int value) => $_setUnsignedInt32(0, value);
  @$pb.TagNumber(1)
  $core.bool hasVersion() => $_has(0);
  @$pb.TagNumber(1)
  void clearVersion() => $_clearField(1);

  /// The install's id in the person's vault, and what the device calls itself.
  @$pb.TagNumber(2)
  $core.String get installId => $_getSZ(1);
  @$pb.TagNumber(2)
  set installId($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasInstallId() => $_has(1);
  @$pb.TagNumber(2)
  void clearInstallId() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.String get deviceName => $_getSZ(2);
  @$pb.TagNumber(3)
  set deviceName($core.String value) => $_setString(2, value);
  @$pb.TagNumber(3)
  $core.bool hasDeviceName() => $_has(2);
  @$pb.TagNumber(3)
  void clearDeviceName() => $_clearField(3);

  /// From the pairing approval, by a device that was just paired with the other: approves its key, once.
  @$pb.TagNumber(4)
  $core.List<$core.int> get ticket => $_getN(3);
  @$pb.TagNumber(4)
  set ticket($core.List<$core.int> value) => $_setBytes(3, value);
  @$pb.TagNumber(4)
  $core.bool hasTicket() => $_has(3);
  @$pb.TagNumber(4)
  void clearTicket() => $_clearField(4);

  /// Binds the sender to the nonce it will reveal, before it has seen the receiver's: SHA-256 of, one after the
  /// other and with nothing in between,
  ///
  ///   "raindrop/device-sync/check-commitment/v1\n" in ASCII
  ///   the sender's public sync key, 32 bytes
  ///   the receiver's public sync key, 32 bytes
  ///   the sender's nonce, 32 random bytes, made anew for each connection
  ///
  /// The keys are the ones the connection proved. Anything but 32 bytes ends the connection.
  @$pb.TagNumber(5)
  $core.List<$core.int> get checkCommitment => $_getN(4);
  @$pb.TagNumber(5)
  set checkCommitment($core.List<$core.int> value) => $_setBytes(4, value);
  @$pb.TagNumber(5)
  $core.bool hasCheckCommitment() => $_has(4);
  @$pb.TagNumber(5)
  void clearCheckCommitment() => $_clearField(5);
}

/// Opens the sender's check_commitment, so that both sides can show the number a person compares before they
/// approve a device. It is sent once, after the receiver's hello has come with a commitment, whether the sender
/// has approved the receiver or not. One that comes before the hello or a second time, or that does not match
/// the commitment, ends the connection.
///
/// Neither side can choose anything once it has seen the other's nonce, so a device in the middle cannot look
/// for keys or nonces that give the same number on both sides. The number is the first 20 bytes of SHA-256 of
///
///   "raindrop/device-sync/check-number/v1\n" in ASCII
///   the two public sync keys, 32 bytes each, the one that sorts first (as unsigned bytes) in front
///   the two nonces, 32 bytes each, in the order of their keys
///
/// as four groups of five bytes, each a big-endian number modulo 100000, written with five digits.
class SyncReveal extends $pb.GeneratedMessage {
  factory SyncReveal({
    $core.List<$core.int>? nonce,
  }) {
    final result = SyncReveal._();
    if (nonce != null) result.nonce = nonce;
    return result;
  }

  SyncReveal._();

  factory SyncReveal.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SyncReveal()..mergeFromBuffer(data, registry);
  factory SyncReveal.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SyncReveal()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SyncReveal',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: SyncReveal.$_createMessage)
    ..a<$core.List<$core.int>>(
        1, _omitFieldNames ? '' : 'nonce', $pb.PbFieldType.OY)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SyncReveal clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SyncReveal copyWith(void Function(SyncReveal) updates) =>
      super.copyWith((message) => updates(message as SyncReveal)) as SyncReveal;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use SyncReveal() / SyncReveal.new instead')
  static SyncReveal create() => SyncReveal._();
  static $pb.GeneratedMessage $_createMessage() => SyncReveal._();
  @$core.override
  SyncReveal createEmptyInstance() => SyncReveal._();
  @$core.pragma('dart2js:noInline')
  static SyncReveal getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<SyncReveal>(SyncReveal.$_createMessage);
  static SyncReveal? _defaultInstance;

  /// 32 bytes.
  @$pb.TagNumber(1)
  $core.List<$core.int> get nonce => $_getN(0);
  @$pb.TagNumber(1)
  set nonce($core.List<$core.int> value) => $_setBytes(0, value);
  @$pb.TagNumber(1)
  $core.bool hasNonce() => $_has(0);
  @$pb.TagNumber(1)
  void clearNonce() => $_clearField(1);
}

/// The other device's key is not one the person has approved here. Said again every 30 seconds for as long as
/// that is so, since a connection nothing is heard over is given up, and the number goes with it.
class SyncRefused extends $pb.GeneratedMessage {
  factory SyncRefused() => SyncRefused._();

  SyncRefused._();

  factory SyncRefused.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SyncRefused()..mergeFromBuffer(data, registry);
  factory SyncRefused.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SyncRefused()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SyncRefused',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: SyncRefused.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SyncRefused clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SyncRefused copyWith(void Function(SyncRefused) updates) =>
      super.copyWith((message) => updates(message as SyncRefused))
          as SyncRefused;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use SyncRefused() / SyncRefused.new instead')
  static SyncRefused create() => SyncRefused._();
  static $pb.GeneratedMessage $_createMessage() => SyncRefused._();
  @$core.override
  SyncRefused createEmptyInstance() => SyncRefused._();
  @$core.pragma('dart2js:noInline')
  static SyncRefused getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<SyncRefused>(
          SyncRefused.$_createMessage);
  static SyncRefused? _defaultInstance;
}

/// The devices the person has approved on the sender, so that approving a device once is enough for all. The
/// first from a device that had refused the receiver says that it has approved it since: what the receiver sent
/// before went unheard, so it tells everything again.
class SyncPeers extends $pb.GeneratedMessage {
  factory SyncPeers({
    $core.Iterable<SyncPeer>? peers,
    $core.Iterable<$core.List<$core.int>>? removedKeys,
    $core.Iterable<SyncRemovedDevice>? removedDevices,
  }) {
    final result = SyncPeers._();
    if (peers != null) result.peers.addAll(peers);
    if (removedKeys != null) result.removedKeys.addAll(removedKeys);
    if (removedDevices != null) result.removedDevices.addAll(removedDevices);
    return result;
  }

  SyncPeers._();

  factory SyncPeers.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SyncPeers()..mergeFromBuffer(data, registry);
  factory SyncPeers.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SyncPeers()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SyncPeers',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: SyncPeers.$_createMessage)
    ..pPM<SyncPeer>(1, _omitFieldNames ? '' : 'peers',
        subBuilder: SyncPeer.$_createMessage)
    ..p<$core.List<$core.int>>(
        2, _omitFieldNames ? '' : 'removedKeys', $pb.PbFieldType.PY)
    ..pPM<SyncRemovedDevice>(3, _omitFieldNames ? '' : 'removedDevices',
        subBuilder: SyncRemovedDevice.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SyncPeers clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SyncPeers copyWith(void Function(SyncPeers) updates) =>
      super.copyWith((message) => updates(message as SyncPeers)) as SyncPeers;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use SyncPeers() / SyncPeers.new instead')
  static SyncPeers create() => SyncPeers._();
  static $pb.GeneratedMessage $_createMessage() => SyncPeers._();
  @$core.override
  SyncPeers createEmptyInstance() => SyncPeers._();
  @$core.pragma('dart2js:noInline')
  static SyncPeers getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<SyncPeers>(SyncPeers.$_createMessage);
  static SyncPeers? _defaultInstance;

  @$pb.TagNumber(1)
  $pb.PbList<SyncPeer> get peers => $_getList(0);

  /// Keys of devices the person took off their accounts, and of those that were only approved through one of
  /// them. They are never approved again.
  @$pb.TagNumber(2)
  $pb.PbList<$core.List<$core.int>> get removedKeys => $_getList(1);

  /// Devices taken off the person's accounts, as far as the sender has heard: also those whose key it does not
  /// know, and those that only the vault calls removed, which whoever holds the root can write. Such a device
  /// is let in again once the person approves it later than that.
  @$pb.TagNumber(3)
  $pb.PbList<SyncRemovedDevice> get removedDevices => $_getList(2);
}

/// One device that was taken off.
class SyncRemovedDevice extends $pb.GeneratedMessage {
  factory SyncRemovedDevice({
    $core.String? installId,
    $fixnum.Int64? removedAtMs,
  }) {
    final result = SyncRemovedDevice._();
    if (installId != null) result.installId = installId;
    if (removedAtMs != null) result.removedAtMs = removedAtMs;
    return result;
  }

  SyncRemovedDevice._();

  factory SyncRemovedDevice.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SyncRemovedDevice()..mergeFromBuffer(data, registry);
  factory SyncRemovedDevice.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SyncRemovedDevice()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SyncRemovedDevice',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: SyncRemovedDevice.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'installId')
    ..aInt64(2, _omitFieldNames ? '' : 'removedAtMs')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SyncRemovedDevice clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SyncRemovedDevice copyWith(void Function(SyncRemovedDevice) updates) =>
      super.copyWith((message) => updates(message as SyncRemovedDevice))
          as SyncRemovedDevice;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use SyncRemovedDevice() / SyncRemovedDevice.new instead')
  static SyncRemovedDevice create() => SyncRemovedDevice._();
  static $pb.GeneratedMessage $_createMessage() => SyncRemovedDevice._();
  @$core.override
  SyncRemovedDevice createEmptyInstance() => SyncRemovedDevice._();
  @$core.pragma('dart2js:noInline')
  static SyncRemovedDevice getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<SyncRemovedDevice>(
          SyncRemovedDevice.$_createMessage);
  static SyncRemovedDevice? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get installId => $_getSZ(0);
  @$pb.TagNumber(1)
  set installId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasInstallId() => $_has(0);
  @$pb.TagNumber(1)
  void clearInstallId() => $_clearField(1);

  /// When, in milliseconds since 1970. One more than a day ahead of the receiver's clock is passed over.
  @$pb.TagNumber(2)
  $fixnum.Int64 get removedAtMs => $_getI64(1);
  @$pb.TagNumber(2)
  set removedAtMs($fixnum.Int64 value) => $_setInt64(1, value);
  @$pb.TagNumber(2)
  $core.bool hasRemovedAtMs() => $_has(1);
  @$pb.TagNumber(2)
  void clearRemovedAtMs() => $_clearField(2);
}

/// One approved device.
class SyncPeer extends $pb.GeneratedMessage {
  factory SyncPeer({
    $core.String? installId,
    $core.List<$core.int>? publicKey,
    $core.String? deviceName,
    $core.Iterable<$core.List<$core.int>>? introducedBy,
    $core.Iterable<$core.List<$core.int>>? earlierKeys,
    $fixnum.Int64? approvedAtMs,
  }) {
    final result = SyncPeer._();
    if (installId != null) result.installId = installId;
    if (publicKey != null) result.publicKey = publicKey;
    if (deviceName != null) result.deviceName = deviceName;
    if (introducedBy != null) result.introducedBy.addAll(introducedBy);
    if (earlierKeys != null) result.earlierKeys.addAll(earlierKeys);
    if (approvedAtMs != null) result.approvedAtMs = approvedAtMs;
    return result;
  }

  SyncPeer._();

  factory SyncPeer.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SyncPeer()..mergeFromBuffer(data, registry);
  factory SyncPeer.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SyncPeer()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SyncPeer',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: SyncPeer.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'installId')
    ..a<$core.List<$core.int>>(
        2, _omitFieldNames ? '' : 'publicKey', $pb.PbFieldType.OY)
    ..aOS(3, _omitFieldNames ? '' : 'deviceName')
    ..p<$core.List<$core.int>>(
        4, _omitFieldNames ? '' : 'introducedBy', $pb.PbFieldType.PY)
    ..p<$core.List<$core.int>>(
        5, _omitFieldNames ? '' : 'earlierKeys', $pb.PbFieldType.PY)
    ..aInt64(6, _omitFieldNames ? '' : 'approvedAtMs')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SyncPeer clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SyncPeer copyWith(void Function(SyncPeer) updates) =>
      super.copyWith((message) => updates(message as SyncPeer)) as SyncPeer;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use SyncPeer() / SyncPeer.new instead')
  static SyncPeer create() => SyncPeer._();
  static $pb.GeneratedMessage $_createMessage() => SyncPeer._();
  @$core.override
  SyncPeer createEmptyInstance() => SyncPeer._();
  @$core.pragma('dart2js:noInline')
  static SyncPeer getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<SyncPeer>(SyncPeer.$_createMessage);
  static SyncPeer? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get installId => $_getSZ(0);
  @$pb.TagNumber(1)
  set installId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasInstallId() => $_has(0);
  @$pb.TagNumber(1)
  void clearInstallId() => $_clearField(1);

  /// The device's public sync key, 32 bytes.
  @$pb.TagNumber(2)
  $core.List<$core.int> get publicKey => $_getN(1);
  @$pb.TagNumber(2)
  set publicKey($core.List<$core.int> value) => $_setBytes(1, value);
  @$pb.TagNumber(2)
  $core.bool hasPublicKey() => $_has(1);
  @$pb.TagNumber(2)
  void clearPublicKey() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.String get deviceName => $_getSZ(2);
  @$pb.TagNumber(3)
  set deviceName($core.String value) => $_setString(2, value);
  @$pb.TagNumber(3)
  $core.bool hasDeviceName() => $_has(2);
  @$pb.TagNumber(3)
  void clearDeviceName() => $_clearField(3);

  /// The keys of the devices this approval came through, nearest first. Empty when the person approved the
  /// device on the sender. The receiver puts the sender's own key, which the connection proved, in front. When
  /// one of them is removed, this device goes with it. At most 8, with the sender's.
  @$pb.TagNumber(4)
  $pb.PbList<$core.List<$core.int>> get introducedBy => $_getList(3);

  /// The keys this device had before it was paired again, newest first, at most 8. They are not let in any more,
  /// but what they introduced stands. A key in removed_keys is never one of them: that device was taken off.
  @$pb.TagNumber(5)
  $pb.PbList<$core.List<$core.int>> get earlierKeys => $_getList(4);

  /// When the person approved it, on whichever device that was, in milliseconds since 1970: a device that was
  /// removed is let in only if this is later. Absent, or more than a day ahead of the receiver's clock, it is
  /// earlier than any removal.
  @$pb.TagNumber(6)
  $fixnum.Int64 get approvedAtMs => $_getI64(5);
  @$pb.TagNumber(6)
  set approvedAtMs($fixnum.Int64 value) => $_setInt64(5, value);
  @$pb.TagNumber(6)
  $core.bool hasApprovedAtMs() => $_has(5);
  @$pb.TagNumber(6)
  void clearApprovedAtMs() => $_clearField(6);
}

/// The sender's vault: servers, devices and settings, in the encoding each server holds sealed.
class SyncVault extends $pb.GeneratedMessage {
  factory SyncVault({
    $core.List<$core.int>? vault,
  }) {
    final result = SyncVault._();
    if (vault != null) result.vault = vault;
    return result;
  }

  SyncVault._();

  factory SyncVault.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SyncVault()..mergeFromBuffer(data, registry);
  factory SyncVault.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SyncVault()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SyncVault',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: SyncVault.$_createMessage)
    ..a<$core.List<$core.int>>(
        1, _omitFieldNames ? '' : 'vault', $pb.PbFieldType.OY)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SyncVault clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SyncVault copyWith(void Function(SyncVault) updates) =>
      super.copyWith((message) => updates(message as SyncVault)) as SyncVault;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use SyncVault() / SyncVault.new instead')
  static SyncVault create() => SyncVault._();
  static $pb.GeneratedMessage $_createMessage() => SyncVault._();
  @$core.override
  SyncVault createEmptyInstance() => SyncVault._();
  @$core.pragma('dart2js:noInline')
  static SyncVault getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<SyncVault>(SyncVault.$_createMessage);
  static SyncVault? _defaultInstance;

  @$pb.TagNumber(1)
  $core.List<$core.int> get vault => $_getN(0);
  @$pb.TagNumber(1)
  set vault($core.List<$core.int> value) => $_setBytes(0, value);
  @$pb.TagNumber(1)
  $core.bool hasVault() => $_has(0);
  @$pb.TagNumber(1)
  void clearVault() => $_clearField(1);
}

/// The message stores on the sender, one per server. Sent again whenever one has something new, and now and
/// then when none has, so that the other side knows the sender is still there.
class SyncStores extends $pb.GeneratedMessage {
  factory SyncStores({
    $core.Iterable<SyncStore>? stores,
    $core.bool? caughtUp,
  }) {
    final result = SyncStores._();
    if (stores != null) result.stores.addAll(stores);
    if (caughtUp != null) result.caughtUp = caughtUp;
    return result;
  }

  SyncStores._();

  factory SyncStores.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SyncStores()..mergeFromBuffer(data, registry);
  factory SyncStores.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SyncStores()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SyncStores',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: SyncStores.$_createMessage)
    ..pPM<SyncStore>(1, _omitFieldNames ? '' : 'stores',
        subBuilder: SyncStore.$_createMessage)
    ..aOB(2, _omitFieldNames ? '' : 'caughtUp')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SyncStores clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SyncStores copyWith(void Function(SyncStores) updates) =>
      super.copyWith((message) => updates(message as SyncStores)) as SyncStores;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use SyncStores() / SyncStores.new instead')
  static SyncStores create() => SyncStores._();
  static $pb.GeneratedMessage $_createMessage() => SyncStores._();
  @$core.override
  SyncStores createEmptyInstance() => SyncStores._();
  @$core.pragma('dart2js:noInline')
  static SyncStores getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<SyncStores>(SyncStores.$_createMessage);
  static SyncStores? _defaultInstance;

  @$pb.TagNumber(1)
  $pb.PbList<SyncStore> get stores => $_getList(0);

  /// The sender has taken in everything the receiver told it of.
  @$pb.TagNumber(2)
  $core.bool get caughtUp => $_getBF(1);
  @$pb.TagNumber(2)
  set caughtUp($core.bool value) => $_setBool(1, value);
  @$pb.TagNumber(2)
  $core.bool hasCaughtUp() => $_has(1);
  @$pb.TagNumber(2)
  void clearCaughtUp() => $_clearField(2);
}

/// One server's store. The blobs in pull, offer, want and records are RaindropCrypto's.
class SyncStore extends $pb.GeneratedMessage {
  factory SyncStore({
    $core.String? accountId,
    $core.List<$core.int>? storeId,
    $fixnum.Int64? head,
  }) {
    final result = SyncStore._();
    if (accountId != null) result.accountId = accountId;
    if (storeId != null) result.storeId = storeId;
    if (head != null) result.head = head;
    return result;
  }

  SyncStore._();

  factory SyncStore.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SyncStore()..mergeFromBuffer(data, registry);
  factory SyncStore.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SyncStore()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SyncStore',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: SyncStore.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'accountId')
    ..a<$core.List<$core.int>>(
        2, _omitFieldNames ? '' : 'storeId', $pb.PbFieldType.OY)
    ..aInt64(3, _omitFieldNames ? '' : 'head')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SyncStore clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SyncStore copyWith(void Function(SyncStore) updates) =>
      super.copyWith((message) => updates(message as SyncStore)) as SyncStore;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use SyncStore() / SyncStore.new instead')
  static SyncStore create() => SyncStore._();
  static $pb.GeneratedMessage $_createMessage() => SyncStore._();
  @$core.override
  SyncStore createEmptyInstance() => SyncStore._();
  @$core.pragma('dart2js:noInline')
  static SyncStore getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<SyncStore>(SyncStore.$_createMessage);
  static SyncStore? _defaultInstance;

  /// The person's account id there, the same on all their devices.
  @$pb.TagNumber(1)
  $core.String get accountId => $_getSZ(0);
  @$pb.TagNumber(1)
  set accountId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasAccountId() => $_has(0);
  @$pb.TagNumber(1)
  void clearAccountId() => $_clearField(1);

  /// Random, made with the store.
  @$pb.TagNumber(2)
  $core.List<$core.int> get storeId => $_getN(1);
  @$pb.TagNumber(2)
  set storeId($core.List<$core.int> value) => $_setBytes(1, value);
  @$pb.TagNumber(2)
  $core.bool hasStoreId() => $_has(1);
  @$pb.TagNumber(2)
  void clearStoreId() => $_clearField(2);

  /// The newest position in its log.
  @$pb.TagNumber(3)
  $fixnum.Int64 get head => $_getI64(2);
  @$pb.TagNumber(3)
  set head($fixnum.Int64 value) => $_setInt64(2, value);
  @$pb.TagNumber(3)
  $core.bool hasHead() => $_has(2);
  @$pb.TagNumber(3)
  void clearHead() => $_clearField(3);
}

/// Asks what a store's log has after a position.
class SyncPull extends $pb.GeneratedMessage {
  factory SyncPull({
    $core.int? requestId,
    $core.String? accountId,
    $fixnum.Int64? after,
  }) {
    final result = SyncPull._();
    if (requestId != null) result.requestId = requestId;
    if (accountId != null) result.accountId = accountId;
    if (after != null) result.after = after;
    return result;
  }

  SyncPull._();

  factory SyncPull.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SyncPull()..mergeFromBuffer(data, registry);
  factory SyncPull.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SyncPull()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SyncPull',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: SyncPull.$_createMessage)
    ..aI(1, _omitFieldNames ? '' : 'requestId', fieldType: $pb.PbFieldType.OU3)
    ..aOS(2, _omitFieldNames ? '' : 'accountId')
    ..aInt64(3, _omitFieldNames ? '' : 'after')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SyncPull clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SyncPull copyWith(void Function(SyncPull) updates) =>
      super.copyWith((message) => updates(message as SyncPull)) as SyncPull;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use SyncPull() / SyncPull.new instead')
  static SyncPull create() => SyncPull._();
  static $pb.GeneratedMessage $_createMessage() => SyncPull._();
  @$core.override
  SyncPull createEmptyInstance() => SyncPull._();
  @$core.pragma('dart2js:noInline')
  static SyncPull getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<SyncPull>(SyncPull.$_createMessage);
  static SyncPull? _defaultInstance;

  /// Chosen by the sender, repeated in the answer.
  @$pb.TagNumber(1)
  $core.int get requestId => $_getIZ(0);
  @$pb.TagNumber(1)
  set requestId($core.int value) => $_setUnsignedInt32(0, value);
  @$pb.TagNumber(1)
  $core.bool hasRequestId() => $_has(0);
  @$pb.TagNumber(1)
  void clearRequestId() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.String get accountId => $_getSZ(1);
  @$pb.TagNumber(2)
  set accountId($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasAccountId() => $_has(1);
  @$pb.TagNumber(2)
  void clearAccountId() => $_clearField(2);

  @$pb.TagNumber(3)
  $fixnum.Int64 get after => $_getI64(2);
  @$pb.TagNumber(3)
  set after($fixnum.Int64 value) => $_setInt64(2, value);
  @$pb.TagNumber(3)
  $core.bool hasAfter() => $_has(2);
  @$pb.TagNumber(3)
  void clearAfter() => $_clearField(3);
}

/// The answer to pull. Empty when the store is no longer there.
class SyncOffer extends $pb.GeneratedMessage {
  factory SyncOffer({
    $core.int? requestId,
    $core.List<$core.int>? offer,
  }) {
    final result = SyncOffer._();
    if (requestId != null) result.requestId = requestId;
    if (offer != null) result.offer = offer;
    return result;
  }

  SyncOffer._();

  factory SyncOffer.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SyncOffer()..mergeFromBuffer(data, registry);
  factory SyncOffer.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SyncOffer()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SyncOffer',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: SyncOffer.$_createMessage)
    ..aI(1, _omitFieldNames ? '' : 'requestId', fieldType: $pb.PbFieldType.OU3)
    ..a<$core.List<$core.int>>(
        2, _omitFieldNames ? '' : 'offer', $pb.PbFieldType.OY)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SyncOffer clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SyncOffer copyWith(void Function(SyncOffer) updates) =>
      super.copyWith((message) => updates(message as SyncOffer)) as SyncOffer;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use SyncOffer() / SyncOffer.new instead')
  static SyncOffer create() => SyncOffer._();
  static $pb.GeneratedMessage $_createMessage() => SyncOffer._();
  @$core.override
  SyncOffer createEmptyInstance() => SyncOffer._();
  @$core.pragma('dart2js:noInline')
  static SyncOffer getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<SyncOffer>(SyncOffer.$_createMessage);
  static SyncOffer? _defaultInstance;

  @$pb.TagNumber(1)
  $core.int get requestId => $_getIZ(0);
  @$pb.TagNumber(1)
  set requestId($core.int value) => $_setUnsignedInt32(0, value);
  @$pb.TagNumber(1)
  $core.bool hasRequestId() => $_has(0);
  @$pb.TagNumber(1)
  void clearRequestId() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.List<$core.int> get offer => $_getN(1);
  @$pb.TagNumber(2)
  set offer($core.List<$core.int> value) => $_setBytes(1, value);
  @$pb.TagNumber(2)
  $core.bool hasOffer() => $_has(1);
  @$pb.TagNumber(2)
  void clearOffer() => $_clearField(2);
}

/// Asks for the content of what was offered.
class SyncWant extends $pb.GeneratedMessage {
  factory SyncWant({
    $core.int? requestId,
    $core.String? accountId,
    $core.List<$core.int>? want,
  }) {
    final result = SyncWant._();
    if (requestId != null) result.requestId = requestId;
    if (accountId != null) result.accountId = accountId;
    if (want != null) result.want = want;
    return result;
  }

  SyncWant._();

  factory SyncWant.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SyncWant()..mergeFromBuffer(data, registry);
  factory SyncWant.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SyncWant()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SyncWant',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: SyncWant.$_createMessage)
    ..aI(1, _omitFieldNames ? '' : 'requestId', fieldType: $pb.PbFieldType.OU3)
    ..aOS(2, _omitFieldNames ? '' : 'accountId')
    ..a<$core.List<$core.int>>(
        3, _omitFieldNames ? '' : 'want', $pb.PbFieldType.OY)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SyncWant clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SyncWant copyWith(void Function(SyncWant) updates) =>
      super.copyWith((message) => updates(message as SyncWant)) as SyncWant;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use SyncWant() / SyncWant.new instead')
  static SyncWant create() => SyncWant._();
  static $pb.GeneratedMessage $_createMessage() => SyncWant._();
  @$core.override
  SyncWant createEmptyInstance() => SyncWant._();
  @$core.pragma('dart2js:noInline')
  static SyncWant getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<SyncWant>(SyncWant.$_createMessage);
  static SyncWant? _defaultInstance;

  @$pb.TagNumber(1)
  $core.int get requestId => $_getIZ(0);
  @$pb.TagNumber(1)
  set requestId($core.int value) => $_setUnsignedInt32(0, value);
  @$pb.TagNumber(1)
  $core.bool hasRequestId() => $_has(0);
  @$pb.TagNumber(1)
  void clearRequestId() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.String get accountId => $_getSZ(1);
  @$pb.TagNumber(2)
  set accountId($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasAccountId() => $_has(1);
  @$pb.TagNumber(2)
  void clearAccountId() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.List<$core.int> get want => $_getN(2);
  @$pb.TagNumber(3)
  set want($core.List<$core.int> value) => $_setBytes(2, value);
  @$pb.TagNumber(3)
  $core.bool hasWant() => $_has(2);
  @$pb.TagNumber(3)
  void clearWant() => $_clearField(3);
}

/// The answer to want. Empty when the store is no longer there.
class SyncRecords extends $pb.GeneratedMessage {
  factory SyncRecords({
    $core.int? requestId,
    $core.List<$core.int>? records,
  }) {
    final result = SyncRecords._();
    if (requestId != null) result.requestId = requestId;
    if (records != null) result.records = records;
    return result;
  }

  SyncRecords._();

  factory SyncRecords.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SyncRecords()..mergeFromBuffer(data, registry);
  factory SyncRecords.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SyncRecords()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SyncRecords',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: SyncRecords.$_createMessage)
    ..aI(1, _omitFieldNames ? '' : 'requestId', fieldType: $pb.PbFieldType.OU3)
    ..a<$core.List<$core.int>>(
        2, _omitFieldNames ? '' : 'records', $pb.PbFieldType.OY)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SyncRecords clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SyncRecords copyWith(void Function(SyncRecords) updates) =>
      super.copyWith((message) => updates(message as SyncRecords))
          as SyncRecords;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use SyncRecords() / SyncRecords.new instead')
  static SyncRecords create() => SyncRecords._();
  static $pb.GeneratedMessage $_createMessage() => SyncRecords._();
  @$core.override
  SyncRecords createEmptyInstance() => SyncRecords._();
  @$core.pragma('dart2js:noInline')
  static SyncRecords getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<SyncRecords>(
          SyncRecords.$_createMessage);
  static SyncRecords? _defaultInstance;

  @$pb.TagNumber(1)
  $core.int get requestId => $_getIZ(0);
  @$pb.TagNumber(1)
  set requestId($core.int value) => $_setUnsignedInt32(0, value);
  @$pb.TagNumber(1)
  $core.bool hasRequestId() => $_has(0);
  @$pb.TagNumber(1)
  void clearRequestId() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.List<$core.int> get records => $_getN(1);
  @$pb.TagNumber(2)
  set records($core.List<$core.int> value) => $_setBytes(1, value);
  @$pb.TagNumber(2)
  $core.bool hasRecords() => $_has(1);
  @$pb.TagNumber(2)
  void clearRecords() => $_clearField(2);
}

const $core.bool _omitFieldNames =
    $core.bool.fromEnvironment('protobuf.omit_field_names');
const $core.bool _omitMessageNames =
    $core.bool.fromEnvironment('protobuf.omit_message_names');
