// This is a generated file - do not edit.
//
// Generated from raindrop/v1/devices.proto.

// @dart = 3.3

// ignore_for_file: annotate_overrides, camel_case_types, comment_references
// ignore_for_file: constant_identifier_names
// ignore_for_file: curly_braces_in_flow_control_structures
// ignore_for_file: deprecated_member_use_from_same_package, library_prefixes
// ignore_for_file: non_constant_identifier_names, prefer_relative_imports

import 'dart:core' as $core;

import 'package:protobuf/protobuf.dart' as $pb;
import 'package:protobuf/well_known_types/google/protobuf/timestamp.pb.dart'
    as $1;

import 'devices.pbenum.dart';

export 'package:protobuf/protobuf.dart' show GeneratedMessageGenericExtensions;

export 'devices.pbenum.dart';

/// One device.
class Device extends $pb.GeneratedMessage {
  factory Device({
    $core.String? deviceId,
    $core.List<$core.int>? certificate,
    $1.Timestamp? createdAt,
  }) {
    final result = Device._();
    if (deviceId != null) result.deviceId = deviceId;
    if (certificate != null) result.certificate = certificate;
    if (createdAt != null) result.createdAt = createdAt;
    return result;
  }

  Device._();

  factory Device.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Device()..mergeFromBuffer(data, registry);
  factory Device.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Device()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'Device',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: Device.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'deviceId')
    ..a<$core.List<$core.int>>(
        2, _omitFieldNames ? '' : 'certificate', $pb.PbFieldType.OY)
    ..aOM<$1.Timestamp>(3, _omitFieldNames ? '' : 'createdAt',
        subBuilder: $1.Timestamp.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Device clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Device copyWith(void Function(Device) updates) =>
      super.copyWith((message) => updates(message as Device)) as Device;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use Device() / Device.new instead')
  static Device create() => Device._();
  static $pb.GeneratedMessage $_createMessage() => Device._();
  @$core.override
  Device createEmptyInstance() => Device._();
  @$core.pragma('dart2js:noInline')
  static Device getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<Device>(Device.$_createMessage);
  static Device? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get deviceId => $_getSZ(0);
  @$pb.TagNumber(1)
  set deviceId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasDeviceId() => $_has(0);
  @$pb.TagNumber(1)
  void clearDeviceId() => $_clearField(1);

  /// Exactly as uploaded; clients verify it themselves.
  @$pb.TagNumber(2)
  $core.List<$core.int> get certificate => $_getN(1);
  @$pb.TagNumber(2)
  set certificate($core.List<$core.int> value) => $_setBytes(1, value);
  @$pb.TagNumber(2)
  $core.bool hasCertificate() => $_has(1);
  @$pb.TagNumber(2)
  void clearCertificate() => $_clearField(2);

  @$pb.TagNumber(3)
  $1.Timestamp get createdAt => $_getN(2);
  @$pb.TagNumber(3)
  set createdAt($1.Timestamp value) => $_setField(3, value);
  @$pb.TagNumber(3)
  $core.bool hasCreatedAt() => $_has(2);
  @$pb.TagNumber(3)
  void clearCreatedAt() => $_clearField(3);
  @$pb.TagNumber(3)
  $1.Timestamp ensureCreatedAt() => $_ensure(2);
}

/// One user's identity key and active devices.
class UserDevices extends $pb.GeneratedMessage {
  factory UserDevices({
    $core.String? userId,
    $core.List<$core.int>? identityKey,
    $core.Iterable<Device>? devices,
    $1.Timestamp? identityResetAt,
    IdentityResetReason? identityResetReason,
  }) {
    final result = UserDevices._();
    if (userId != null) result.userId = userId;
    if (identityKey != null) result.identityKey = identityKey;
    if (devices != null) result.devices.addAll(devices);
    if (identityResetAt != null) result.identityResetAt = identityResetAt;
    if (identityResetReason != null)
      result.identityResetReason = identityResetReason;
    return result;
  }

  UserDevices._();

  factory UserDevices.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      UserDevices()..mergeFromBuffer(data, registry);
  factory UserDevices.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      UserDevices()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'UserDevices',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: UserDevices.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'userId')
    ..a<$core.List<$core.int>>(
        2, _omitFieldNames ? '' : 'identityKey', $pb.PbFieldType.OY)
    ..pPM<Device>(3, _omitFieldNames ? '' : 'devices',
        subBuilder: Device.$_createMessage)
    ..aOM<$1.Timestamp>(4, _omitFieldNames ? '' : 'identityResetAt',
        subBuilder: $1.Timestamp.$_createMessage)
    ..aE<IdentityResetReason>(5, _omitFieldNames ? '' : 'identityResetReason',
        enumValues: IdentityResetReason.values)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  UserDevices clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  UserDevices copyWith(void Function(UserDevices) updates) =>
      super.copyWith((message) => updates(message as UserDevices))
          as UserDevices;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use UserDevices() / UserDevices.new instead')
  static UserDevices create() => UserDevices._();
  static $pb.GeneratedMessage $_createMessage() => UserDevices._();
  @$core.override
  UserDevices createEmptyInstance() => UserDevices._();
  @$core.pragma('dart2js:noInline')
  static UserDevices getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<UserDevices>(
          UserDevices.$_createMessage);
  static UserDevices? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get userId => $_getSZ(0);
  @$pb.TagNumber(1)
  set userId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasUserId() => $_has(0);
  @$pb.TagNumber(1)
  void clearUserId() => $_clearField(1);

  /// Absent before their first device is registered.
  @$pb.TagNumber(2)
  $core.List<$core.int> get identityKey => $_getN(1);
  @$pb.TagNumber(2)
  set identityKey($core.List<$core.int> value) => $_setBytes(1, value);
  @$pb.TagNumber(2)
  $core.bool hasIdentityKey() => $_has(1);
  @$pb.TagNumber(2)
  void clearIdentityKey() => $_clearField(2);

  /// Oldest first.
  @$pb.TagNumber(3)
  $pb.PbList<Device> get devices => $_getList(2);

  /// When this key took another's place; absent for an account's first. The server's word: a reason to
  /// compare safety numbers, never proof.
  @$pb.TagNumber(4)
  $1.Timestamp get identityResetAt => $_getN(3);
  @$pb.TagNumber(4)
  set identityResetAt($1.Timestamp value) => $_setField(4, value);
  @$pb.TagNumber(4)
  $core.bool hasIdentityResetAt() => $_has(3);
  @$pb.TagNumber(4)
  void clearIdentityResetAt() => $_clearField(4);
  @$pb.TagNumber(4)
  $1.Timestamp ensureIdentityResetAt() => $_ensure(3);

  @$pb.TagNumber(5)
  IdentityResetReason get identityResetReason => $_getN(4);
  @$pb.TagNumber(5)
  set identityResetReason(IdentityResetReason value) => $_setField(5, value);
  @$pb.TagNumber(5)
  $core.bool hasIdentityResetReason() => $_has(4);
  @$pb.TagNumber(5)
  void clearIdentityResetReason() => $_clearField(5);
}

/// Confirms a device.
class RegisterDeviceRequest extends $pb.GeneratedMessage {
  factory RegisterDeviceRequest({
    $core.List<$core.int>? certificate,
  }) {
    final result = RegisterDeviceRequest._();
    if (certificate != null) result.certificate = certificate;
    return result;
  }

  RegisterDeviceRequest._();

  factory RegisterDeviceRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RegisterDeviceRequest()..mergeFromBuffer(data, registry);
  factory RegisterDeviceRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RegisterDeviceRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'RegisterDeviceRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: RegisterDeviceRequest.$_createMessage)
    ..a<$core.List<$core.int>>(
        1, _omitFieldNames ? '' : 'certificate', $pb.PbFieldType.OY)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RegisterDeviceRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RegisterDeviceRequest copyWith(
          void Function(RegisterDeviceRequest) updates) =>
      super.copyWith((message) => updates(message as RegisterDeviceRequest))
          as RegisterDeviceRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use RegisterDeviceRequest() / RegisterDeviceRequest.new instead')
  static RegisterDeviceRequest create() => RegisterDeviceRequest._();
  static $pb.GeneratedMessage $_createMessage() => RegisterDeviceRequest._();
  @$core.override
  RegisterDeviceRequest createEmptyInstance() => RegisterDeviceRequest._();
  @$core.pragma('dart2js:noInline')
  static RegisterDeviceRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<RegisterDeviceRequest>(
          RegisterDeviceRequest.$_createMessage);
  static RegisterDeviceRequest? _defaultInstance;

  /// The device certificate, signed by the user's identity key.
  @$pb.TagNumber(1)
  $core.List<$core.int> get certificate => $_getN(0);
  @$pb.TagNumber(1)
  set certificate($core.List<$core.int> value) => $_setBytes(0, value);
  @$pb.TagNumber(1)
  $core.bool hasCertificate() => $_has(0);
  @$pb.TagNumber(1)
  void clearCertificate() => $_clearField(1);
}

/// The device as registered.
class RegisterDeviceResponse extends $pb.GeneratedMessage {
  factory RegisterDeviceResponse({
    Device? device,
  }) {
    final result = RegisterDeviceResponse._();
    if (device != null) result.device = device;
    return result;
  }

  RegisterDeviceResponse._();

  factory RegisterDeviceResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RegisterDeviceResponse()..mergeFromBuffer(data, registry);
  factory RegisterDeviceResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RegisterDeviceResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'RegisterDeviceResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: RegisterDeviceResponse.$_createMessage)
    ..aOM<Device>(1, _omitFieldNames ? '' : 'device',
        subBuilder: Device.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RegisterDeviceResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RegisterDeviceResponse copyWith(
          void Function(RegisterDeviceResponse) updates) =>
      super.copyWith((message) => updates(message as RegisterDeviceResponse))
          as RegisterDeviceResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use RegisterDeviceResponse() / RegisterDeviceResponse.new instead')
  static RegisterDeviceResponse create() => RegisterDeviceResponse._();
  static $pb.GeneratedMessage $_createMessage() => RegisterDeviceResponse._();
  @$core.override
  RegisterDeviceResponse createEmptyInstance() => RegisterDeviceResponse._();
  @$core.pragma('dart2js:noInline')
  static RegisterDeviceResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<RegisterDeviceResponse>(
          RegisterDeviceResponse.$_createMessage);
  static RegisterDeviceResponse? _defaultInstance;

  @$pb.TagNumber(1)
  Device get device => $_getN(0);
  @$pb.TagNumber(1)
  set device(Device value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasDevice() => $_has(0);
  @$pb.TagNumber(1)
  void clearDevice() => $_clearField(1);
  @$pb.TagNumber(1)
  Device ensureDevice() => $_ensure(0);
}

/// Asks for users' identity keys and devices.
class ListDevicesRequest extends $pb.GeneratedMessage {
  factory ListDevicesRequest({
    $core.Iterable<$core.String>? userIds,
  }) {
    final result = ListDevicesRequest._();
    if (userIds != null) result.userIds.addAll(userIds);
    return result;
  }

  ListDevicesRequest._();

  factory ListDevicesRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ListDevicesRequest()..mergeFromBuffer(data, registry);
  factory ListDevicesRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ListDevicesRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ListDevicesRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: ListDevicesRequest.$_createMessage)
    ..pPS(1, _omitFieldNames ? '' : 'userIds')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ListDevicesRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ListDevicesRequest copyWith(void Function(ListDevicesRequest) updates) =>
      super.copyWith((message) => updates(message as ListDevicesRequest))
          as ListDevicesRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use ListDevicesRequest() / ListDevicesRequest.new instead')
  static ListDevicesRequest create() => ListDevicesRequest._();
  static $pb.GeneratedMessage $_createMessage() => ListDevicesRequest._();
  @$core.override
  ListDevicesRequest createEmptyInstance() => ListDevicesRequest._();
  @$core.pragma('dart2js:noInline')
  static ListDevicesRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<ListDevicesRequest>(
          ListDevicesRequest.$_createMessage);
  static ListDevicesRequest? _defaultInstance;

  /// At most 500.
  @$pb.TagNumber(1)
  $pb.PbList<$core.String> get userIds => $_getList(0);
}

/// One entry per user asked about.
class ListDevicesResponse extends $pb.GeneratedMessage {
  factory ListDevicesResponse({
    $core.Iterable<UserDevices>? users,
  }) {
    final result = ListDevicesResponse._();
    if (users != null) result.users.addAll(users);
    return result;
  }

  ListDevicesResponse._();

  factory ListDevicesResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ListDevicesResponse()..mergeFromBuffer(data, registry);
  factory ListDevicesResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ListDevicesResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ListDevicesResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: ListDevicesResponse.$_createMessage)
    ..pPM<UserDevices>(1, _omitFieldNames ? '' : 'users',
        subBuilder: UserDevices.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ListDevicesResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ListDevicesResponse copyWith(void Function(ListDevicesResponse) updates) =>
      super.copyWith((message) => updates(message as ListDevicesResponse))
          as ListDevicesResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core
      .Deprecated('Use ListDevicesResponse() / ListDevicesResponse.new instead')
  static ListDevicesResponse create() => ListDevicesResponse._();
  static $pb.GeneratedMessage $_createMessage() => ListDevicesResponse._();
  @$core.override
  ListDevicesResponse createEmptyInstance() => ListDevicesResponse._();
  @$core.pragma('dart2js:noInline')
  static ListDevicesResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<ListDevicesResponse>(
          ListDevicesResponse.$_createMessage);
  static ListDevicesResponse? _defaultInstance;

  @$pb.TagNumber(1)
  $pb.PbList<UserDevices> get users => $_getList(0);
}

/// Revokes a device.
class RevokeDeviceRequest extends $pb.GeneratedMessage {
  factory RevokeDeviceRequest({
    $core.String? deviceId,
  }) {
    final result = RevokeDeviceRequest._();
    if (deviceId != null) result.deviceId = deviceId;
    return result;
  }

  RevokeDeviceRequest._();

  factory RevokeDeviceRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RevokeDeviceRequest()..mergeFromBuffer(data, registry);
  factory RevokeDeviceRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RevokeDeviceRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'RevokeDeviceRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: RevokeDeviceRequest.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'deviceId')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RevokeDeviceRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RevokeDeviceRequest copyWith(void Function(RevokeDeviceRequest) updates) =>
      super.copyWith((message) => updates(message as RevokeDeviceRequest))
          as RevokeDeviceRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core
      .Deprecated('Use RevokeDeviceRequest() / RevokeDeviceRequest.new instead')
  static RevokeDeviceRequest create() => RevokeDeviceRequest._();
  static $pb.GeneratedMessage $_createMessage() => RevokeDeviceRequest._();
  @$core.override
  RevokeDeviceRequest createEmptyInstance() => RevokeDeviceRequest._();
  @$core.pragma('dart2js:noInline')
  static RevokeDeviceRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<RevokeDeviceRequest>(
          RevokeDeviceRequest.$_createMessage);
  static RevokeDeviceRequest? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get deviceId => $_getSZ(0);
  @$pb.TagNumber(1)
  set deviceId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasDeviceId() => $_has(0);
  @$pb.TagNumber(1)
  void clearDeviceId() => $_clearField(1);
}

/// A human-readable confirmation.
class RevokeDeviceResponse extends $pb.GeneratedMessage {
  factory RevokeDeviceResponse({
    $core.String? message,
  }) {
    final result = RevokeDeviceResponse._();
    if (message != null) result.message = message;
    return result;
  }

  RevokeDeviceResponse._();

  factory RevokeDeviceResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RevokeDeviceResponse()..mergeFromBuffer(data, registry);
  factory RevokeDeviceResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RevokeDeviceResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'RevokeDeviceResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: RevokeDeviceResponse.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'message')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RevokeDeviceResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RevokeDeviceResponse copyWith(void Function(RevokeDeviceResponse) updates) =>
      super.copyWith((message) => updates(message as RevokeDeviceResponse))
          as RevokeDeviceResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use RevokeDeviceResponse() / RevokeDeviceResponse.new instead')
  static RevokeDeviceResponse create() => RevokeDeviceResponse._();
  static $pb.GeneratedMessage $_createMessage() => RevokeDeviceResponse._();
  @$core.override
  RevokeDeviceResponse createEmptyInstance() => RevokeDeviceResponse._();
  @$core.pragma('dart2js:noInline')
  static RevokeDeviceResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<RevokeDeviceResponse>(
          RevokeDeviceResponse.$_createMessage);
  static RevokeDeviceResponse? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get message => $_getSZ(0);
  @$pb.TagNumber(1)
  set message($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasMessage() => $_has(0);
  @$pb.TagNumber(1)
  void clearMessage() => $_clearField(1);
}

/// Asks for a binding challenge.
class CreateSessionChallengeRequest extends $pb.GeneratedMessage {
  factory CreateSessionChallengeRequest() => CreateSessionChallengeRequest._();

  CreateSessionChallengeRequest._();

  factory CreateSessionChallengeRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      CreateSessionChallengeRequest()..mergeFromBuffer(data, registry);
  factory CreateSessionChallengeRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      CreateSessionChallengeRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'CreateSessionChallengeRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: CreateSessionChallengeRequest.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  CreateSessionChallengeRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  CreateSessionChallengeRequest copyWith(
          void Function(CreateSessionChallengeRequest) updates) =>
      super.copyWith(
              (message) => updates(message as CreateSessionChallengeRequest))
          as CreateSessionChallengeRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use CreateSessionChallengeRequest() / CreateSessionChallengeRequest.new instead')
  static CreateSessionChallengeRequest create() =>
      CreateSessionChallengeRequest._();
  static $pb.GeneratedMessage $_createMessage() =>
      CreateSessionChallengeRequest._();
  @$core.override
  CreateSessionChallengeRequest createEmptyInstance() =>
      CreateSessionChallengeRequest._();
  @$core.pragma('dart2js:noInline')
  static CreateSessionChallengeRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<CreateSessionChallengeRequest>(
          CreateSessionChallengeRequest.$_createMessage);
  static CreateSessionChallengeRequest? _defaultInstance;
}

/// The challenge to sign.
class CreateSessionChallengeResponse extends $pb.GeneratedMessage {
  factory CreateSessionChallengeResponse({
    $core.List<$core.int>? nonce,
    $1.Timestamp? expiresAt,
  }) {
    final result = CreateSessionChallengeResponse._();
    if (nonce != null) result.nonce = nonce;
    if (expiresAt != null) result.expiresAt = expiresAt;
    return result;
  }

  CreateSessionChallengeResponse._();

  factory CreateSessionChallengeResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      CreateSessionChallengeResponse()..mergeFromBuffer(data, registry);
  factory CreateSessionChallengeResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      CreateSessionChallengeResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'CreateSessionChallengeResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: CreateSessionChallengeResponse.$_createMessage)
    ..a<$core.List<$core.int>>(
        1, _omitFieldNames ? '' : 'nonce', $pb.PbFieldType.OY)
    ..aOM<$1.Timestamp>(2, _omitFieldNames ? '' : 'expiresAt',
        subBuilder: $1.Timestamp.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  CreateSessionChallengeResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  CreateSessionChallengeResponse copyWith(
          void Function(CreateSessionChallengeResponse) updates) =>
      super.copyWith(
              (message) => updates(message as CreateSessionChallengeResponse))
          as CreateSessionChallengeResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use CreateSessionChallengeResponse() / CreateSessionChallengeResponse.new instead')
  static CreateSessionChallengeResponse create() =>
      CreateSessionChallengeResponse._();
  static $pb.GeneratedMessage $_createMessage() =>
      CreateSessionChallengeResponse._();
  @$core.override
  CreateSessionChallengeResponse createEmptyInstance() =>
      CreateSessionChallengeResponse._();
  @$core.pragma('dart2js:noInline')
  static CreateSessionChallengeResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<CreateSessionChallengeResponse>(
          CreateSessionChallengeResponse.$_createMessage);
  static CreateSessionChallengeResponse? _defaultInstance;

  /// 32 random bytes, usable once.
  @$pb.TagNumber(1)
  $core.List<$core.int> get nonce => $_getN(0);
  @$pb.TagNumber(1)
  set nonce($core.List<$core.int> value) => $_setBytes(0, value);
  @$pb.TagNumber(1)
  $core.bool hasNonce() => $_has(0);
  @$pb.TagNumber(1)
  void clearNonce() => $_clearField(1);

  @$pb.TagNumber(2)
  $1.Timestamp get expiresAt => $_getN(1);
  @$pb.TagNumber(2)
  set expiresAt($1.Timestamp value) => $_setField(2, value);
  @$pb.TagNumber(2)
  $core.bool hasExpiresAt() => $_has(1);
  @$pb.TagNumber(2)
  void clearExpiresAt() => $_clearField(2);
  @$pb.TagNumber(2)
  $1.Timestamp ensureExpiresAt() => $_ensure(1);
}

/// Binds the session to a device.
class BindSessionRequest extends $pb.GeneratedMessage {
  factory BindSessionRequest({
    $core.String? deviceId,
    $core.List<$core.int>? signature,
  }) {
    final result = BindSessionRequest._();
    if (deviceId != null) result.deviceId = deviceId;
    if (signature != null) result.signature = signature;
    return result;
  }

  BindSessionRequest._();

  factory BindSessionRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      BindSessionRequest()..mergeFromBuffer(data, registry);
  factory BindSessionRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      BindSessionRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'BindSessionRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: BindSessionRequest.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'deviceId')
    ..a<$core.List<$core.int>>(
        2, _omitFieldNames ? '' : 'signature', $pb.PbFieldType.OY)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  BindSessionRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  BindSessionRequest copyWith(void Function(BindSessionRequest) updates) =>
      super.copyWith((message) => updates(message as BindSessionRequest))
          as BindSessionRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use BindSessionRequest() / BindSessionRequest.new instead')
  static BindSessionRequest create() => BindSessionRequest._();
  static $pb.GeneratedMessage $_createMessage() => BindSessionRequest._();
  @$core.override
  BindSessionRequest createEmptyInstance() => BindSessionRequest._();
  @$core.pragma('dart2js:noInline')
  static BindSessionRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<BindSessionRequest>(
          BindSessionRequest.$_createMessage);
  static BindSessionRequest? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get deviceId => $_getSZ(0);
  @$pb.TagNumber(1)
  set deviceId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasDeviceId() => $_has(0);
  @$pb.TagNumber(1)
  void clearDeviceId() => $_clearField(1);

  /// Ed25519 over "raindrop/session-binding/v1\n" ‖ nonce, by the device's signature key.
  @$pb.TagNumber(2)
  $core.List<$core.int> get signature => $_getN(1);
  @$pb.TagNumber(2)
  set signature($core.List<$core.int> value) => $_setBytes(1, value);
  @$pb.TagNumber(2)
  $core.bool hasSignature() => $_has(1);
  @$pb.TagNumber(2)
  void clearSignature() => $_clearField(2);
}

/// A human-readable confirmation.
class BindSessionResponse extends $pb.GeneratedMessage {
  factory BindSessionResponse({
    $core.String? message,
  }) {
    final result = BindSessionResponse._();
    if (message != null) result.message = message;
    return result;
  }

  BindSessionResponse._();

  factory BindSessionResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      BindSessionResponse()..mergeFromBuffer(data, registry);
  factory BindSessionResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      BindSessionResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'BindSessionResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: BindSessionResponse.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'message')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  BindSessionResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  BindSessionResponse copyWith(void Function(BindSessionResponse) updates) =>
      super.copyWith((message) => updates(message as BindSessionResponse))
          as BindSessionResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core
      .Deprecated('Use BindSessionResponse() / BindSessionResponse.new instead')
  static BindSessionResponse create() => BindSessionResponse._();
  static $pb.GeneratedMessage $_createMessage() => BindSessionResponse._();
  @$core.override
  BindSessionResponse createEmptyInstance() => BindSessionResponse._();
  @$core.pragma('dart2js:noInline')
  static BindSessionResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<BindSessionResponse>(
          BindSessionResponse.$_createMessage);
  static BindSessionResponse? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get message => $_getSZ(0);
  @$pb.TagNumber(1)
  set message($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasMessage() => $_has(0);
  @$pb.TagNumber(1)
  void clearMessage() => $_clearField(1);
}

/// Replaces the identity vault.
class PutIdentityVaultRequest extends $pb.GeneratedMessage {
  factory PutIdentityVaultRequest({
    $core.String? lookupId,
    $core.List<$core.int>? sealedRoot,
    $core.List<$core.int>? vault,
  }) {
    final result = PutIdentityVaultRequest._();
    if (lookupId != null) result.lookupId = lookupId;
    if (sealedRoot != null) result.sealedRoot = sealedRoot;
    if (vault != null) result.vault = vault;
    return result;
  }

  PutIdentityVaultRequest._();

  factory PutIdentityVaultRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      PutIdentityVaultRequest()..mergeFromBuffer(data, registry);
  factory PutIdentityVaultRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      PutIdentityVaultRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'PutIdentityVaultRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: PutIdentityVaultRequest.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'lookupId')
    ..a<$core.List<$core.int>>(
        2, _omitFieldNames ? '' : 'sealedRoot', $pb.PbFieldType.OY)
    ..a<$core.List<$core.int>>(
        3, _omitFieldNames ? '' : 'vault', $pb.PbFieldType.OY)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PutIdentityVaultRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PutIdentityVaultRequest copyWith(
          void Function(PutIdentityVaultRequest) updates) =>
      super.copyWith((message) => updates(message as PutIdentityVaultRequest))
          as PutIdentityVaultRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use PutIdentityVaultRequest() / PutIdentityVaultRequest.new instead')
  static PutIdentityVaultRequest create() => PutIdentityVaultRequest._();
  static $pb.GeneratedMessage $_createMessage() => PutIdentityVaultRequest._();
  @$core.override
  PutIdentityVaultRequest createEmptyInstance() => PutIdentityVaultRequest._();
  @$core.pragma('dart2js:noInline')
  static PutIdentityVaultRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<PutIdentityVaultRequest>(
          PutIdentityVaultRequest.$_createMessage);
  static PutIdentityVaultRequest? _defaultInstance;

  /// 32 lower-case hex characters, derived from the recovery key and this server's identity key.
  @$pb.TagNumber(1)
  $core.String get lookupId => $_getSZ(0);
  @$pb.TagNumber(1)
  set lookupId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasLookupId() => $_has(0);
  @$pb.TagNumber(1)
  void clearLookupId() => $_clearField(1);

  /// The root secret sealed under the recovery key. Opaque.
  @$pb.TagNumber(2)
  $core.List<$core.int> get sealedRoot => $_getN(1);
  @$pb.TagNumber(2)
  set sealedRoot($core.List<$core.int> value) => $_setBytes(1, value);
  @$pb.TagNumber(2)
  $core.bool hasSealedRoot() => $_has(1);
  @$pb.TagNumber(2)
  void clearSealedRoot() => $_clearField(2);

  /// The vault, sealed under the root. Opaque.
  @$pb.TagNumber(3)
  $core.List<$core.int> get vault => $_getN(2);
  @$pb.TagNumber(3)
  set vault($core.List<$core.int> value) => $_setBytes(2, value);
  @$pb.TagNumber(3)
  $core.bool hasVault() => $_has(2);
  @$pb.TagNumber(3)
  void clearVault() => $_clearField(3);
}

/// When it was stored.
class PutIdentityVaultResponse extends $pb.GeneratedMessage {
  factory PutIdentityVaultResponse({
    $1.Timestamp? updatedAt,
  }) {
    final result = PutIdentityVaultResponse._();
    if (updatedAt != null) result.updatedAt = updatedAt;
    return result;
  }

  PutIdentityVaultResponse._();

  factory PutIdentityVaultResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      PutIdentityVaultResponse()..mergeFromBuffer(data, registry);
  factory PutIdentityVaultResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      PutIdentityVaultResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'PutIdentityVaultResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: PutIdentityVaultResponse.$_createMessage)
    ..aOM<$1.Timestamp>(1, _omitFieldNames ? '' : 'updatedAt',
        subBuilder: $1.Timestamp.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PutIdentityVaultResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PutIdentityVaultResponse copyWith(
          void Function(PutIdentityVaultResponse) updates) =>
      super.copyWith((message) => updates(message as PutIdentityVaultResponse))
          as PutIdentityVaultResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use PutIdentityVaultResponse() / PutIdentityVaultResponse.new instead')
  static PutIdentityVaultResponse create() => PutIdentityVaultResponse._();
  static $pb.GeneratedMessage $_createMessage() => PutIdentityVaultResponse._();
  @$core.override
  PutIdentityVaultResponse createEmptyInstance() =>
      PutIdentityVaultResponse._();
  @$core.pragma('dart2js:noInline')
  static PutIdentityVaultResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<PutIdentityVaultResponse>(
          PutIdentityVaultResponse.$_createMessage);
  static PutIdentityVaultResponse? _defaultInstance;

  @$pb.TagNumber(1)
  $1.Timestamp get updatedAt => $_getN(0);
  @$pb.TagNumber(1)
  set updatedAt($1.Timestamp value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasUpdatedAt() => $_has(0);
  @$pb.TagNumber(1)
  void clearUpdatedAt() => $_clearField(1);
  @$pb.TagNumber(1)
  $1.Timestamp ensureUpdatedAt() => $_ensure(0);
}

/// Asks for the caller's identity vault.
class GetIdentityVaultRequest extends $pb.GeneratedMessage {
  factory GetIdentityVaultRequest() => GetIdentityVaultRequest._();

  GetIdentityVaultRequest._();

  factory GetIdentityVaultRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GetIdentityVaultRequest()..mergeFromBuffer(data, registry);
  factory GetIdentityVaultRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GetIdentityVaultRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'GetIdentityVaultRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: GetIdentityVaultRequest.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GetIdentityVaultRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GetIdentityVaultRequest copyWith(
          void Function(GetIdentityVaultRequest) updates) =>
      super.copyWith((message) => updates(message as GetIdentityVaultRequest))
          as GetIdentityVaultRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use GetIdentityVaultRequest() / GetIdentityVaultRequest.new instead')
  static GetIdentityVaultRequest create() => GetIdentityVaultRequest._();
  static $pb.GeneratedMessage $_createMessage() => GetIdentityVaultRequest._();
  @$core.override
  GetIdentityVaultRequest createEmptyInstance() => GetIdentityVaultRequest._();
  @$core.pragma('dart2js:noInline')
  static GetIdentityVaultRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<GetIdentityVaultRequest>(
          GetIdentityVaultRequest.$_createMessage);
  static GetIdentityVaultRequest? _defaultInstance;
}

/// The vault, if there is one.
class GetIdentityVaultResponse extends $pb.GeneratedMessage {
  factory GetIdentityVaultResponse({
    $core.String? lookupId,
    $core.List<$core.int>? sealedRoot,
    $core.List<$core.int>? vault,
    $1.Timestamp? updatedAt,
  }) {
    final result = GetIdentityVaultResponse._();
    if (lookupId != null) result.lookupId = lookupId;
    if (sealedRoot != null) result.sealedRoot = sealedRoot;
    if (vault != null) result.vault = vault;
    if (updatedAt != null) result.updatedAt = updatedAt;
    return result;
  }

  GetIdentityVaultResponse._();

  factory GetIdentityVaultResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GetIdentityVaultResponse()..mergeFromBuffer(data, registry);
  factory GetIdentityVaultResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GetIdentityVaultResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'GetIdentityVaultResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: GetIdentityVaultResponse.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'lookupId')
    ..a<$core.List<$core.int>>(
        2, _omitFieldNames ? '' : 'sealedRoot', $pb.PbFieldType.OY)
    ..a<$core.List<$core.int>>(
        3, _omitFieldNames ? '' : 'vault', $pb.PbFieldType.OY)
    ..aOM<$1.Timestamp>(4, _omitFieldNames ? '' : 'updatedAt',
        subBuilder: $1.Timestamp.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GetIdentityVaultResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GetIdentityVaultResponse copyWith(
          void Function(GetIdentityVaultResponse) updates) =>
      super.copyWith((message) => updates(message as GetIdentityVaultResponse))
          as GetIdentityVaultResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use GetIdentityVaultResponse() / GetIdentityVaultResponse.new instead')
  static GetIdentityVaultResponse create() => GetIdentityVaultResponse._();
  static $pb.GeneratedMessage $_createMessage() => GetIdentityVaultResponse._();
  @$core.override
  GetIdentityVaultResponse createEmptyInstance() =>
      GetIdentityVaultResponse._();
  @$core.pragma('dart2js:noInline')
  static GetIdentityVaultResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<GetIdentityVaultResponse>(
          GetIdentityVaultResponse.$_createMessage);
  static GetIdentityVaultResponse? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get lookupId => $_getSZ(0);
  @$pb.TagNumber(1)
  set lookupId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasLookupId() => $_has(0);
  @$pb.TagNumber(1)
  void clearLookupId() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.List<$core.int> get sealedRoot => $_getN(1);
  @$pb.TagNumber(2)
  set sealedRoot($core.List<$core.int> value) => $_setBytes(1, value);
  @$pb.TagNumber(2)
  $core.bool hasSealedRoot() => $_has(1);
  @$pb.TagNumber(2)
  void clearSealedRoot() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.List<$core.int> get vault => $_getN(2);
  @$pb.TagNumber(3)
  set vault($core.List<$core.int> value) => $_setBytes(2, value);
  @$pb.TagNumber(3)
  $core.bool hasVault() => $_has(2);
  @$pb.TagNumber(3)
  void clearVault() => $_clearField(3);

  @$pb.TagNumber(4)
  $1.Timestamp get updatedAt => $_getN(3);
  @$pb.TagNumber(4)
  set updatedAt($1.Timestamp value) => $_setField(4, value);
  @$pb.TagNumber(4)
  $core.bool hasUpdatedAt() => $_has(3);
  @$pb.TagNumber(4)
  void clearUpdatedAt() => $_clearField(4);
  @$pb.TagNumber(4)
  $1.Timestamp ensureUpdatedAt() => $_ensure(3);
}

/// Asks for a sealed root by its lookup id.
class GetSealedRootRequest extends $pb.GeneratedMessage {
  factory GetSealedRootRequest({
    $core.String? lookupId,
  }) {
    final result = GetSealedRootRequest._();
    if (lookupId != null) result.lookupId = lookupId;
    return result;
  }

  GetSealedRootRequest._();

  factory GetSealedRootRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GetSealedRootRequest()..mergeFromBuffer(data, registry);
  factory GetSealedRootRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GetSealedRootRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'GetSealedRootRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: GetSealedRootRequest.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'lookupId')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GetSealedRootRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GetSealedRootRequest copyWith(void Function(GetSealedRootRequest) updates) =>
      super.copyWith((message) => updates(message as GetSealedRootRequest))
          as GetSealedRootRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use GetSealedRootRequest() / GetSealedRootRequest.new instead')
  static GetSealedRootRequest create() => GetSealedRootRequest._();
  static $pb.GeneratedMessage $_createMessage() => GetSealedRootRequest._();
  @$core.override
  GetSealedRootRequest createEmptyInstance() => GetSealedRootRequest._();
  @$core.pragma('dart2js:noInline')
  static GetSealedRootRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<GetSealedRootRequest>(
          GetSealedRootRequest.$_createMessage);
  static GetSealedRootRequest? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get lookupId => $_getSZ(0);
  @$pb.TagNumber(1)
  set lookupId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasLookupId() => $_has(0);
  @$pb.TagNumber(1)
  void clearLookupId() => $_clearField(1);
}

/// The sealed root, and the vault sealed under it.
class GetSealedRootResponse extends $pb.GeneratedMessage {
  factory GetSealedRootResponse({
    $core.List<$core.int>? sealedRoot,
    $core.List<$core.int>? vault,
  }) {
    final result = GetSealedRootResponse._();
    if (sealedRoot != null) result.sealedRoot = sealedRoot;
    if (vault != null) result.vault = vault;
    return result;
  }

  GetSealedRootResponse._();

  factory GetSealedRootResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GetSealedRootResponse()..mergeFromBuffer(data, registry);
  factory GetSealedRootResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GetSealedRootResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'GetSealedRootResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: GetSealedRootResponse.$_createMessage)
    ..a<$core.List<$core.int>>(
        1, _omitFieldNames ? '' : 'sealedRoot', $pb.PbFieldType.OY)
    ..a<$core.List<$core.int>>(
        2, _omitFieldNames ? '' : 'vault', $pb.PbFieldType.OY)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GetSealedRootResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GetSealedRootResponse copyWith(
          void Function(GetSealedRootResponse) updates) =>
      super.copyWith((message) => updates(message as GetSealedRootResponse))
          as GetSealedRootResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use GetSealedRootResponse() / GetSealedRootResponse.new instead')
  static GetSealedRootResponse create() => GetSealedRootResponse._();
  static $pb.GeneratedMessage $_createMessage() => GetSealedRootResponse._();
  @$core.override
  GetSealedRootResponse createEmptyInstance() => GetSealedRootResponse._();
  @$core.pragma('dart2js:noInline')
  static GetSealedRootResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<GetSealedRootResponse>(
          GetSealedRootResponse.$_createMessage);
  static GetSealedRootResponse? _defaultInstance;

  @$pb.TagNumber(1)
  $core.List<$core.int> get sealedRoot => $_getN(0);
  @$pb.TagNumber(1)
  set sealedRoot($core.List<$core.int> value) => $_setBytes(0, value);
  @$pb.TagNumber(1)
  $core.bool hasSealedRoot() => $_has(0);
  @$pb.TagNumber(1)
  void clearSealedRoot() => $_clearField(1);

  /// The vault (its server list above all), sealed under the root: it opens only once the sealed root
  /// has. Lets a device recovering with the words reach every server at once, before signing in.
  @$pb.TagNumber(2)
  $core.List<$core.int> get vault => $_getN(1);
  @$pb.TagNumber(2)
  set vault($core.List<$core.int> value) => $_setBytes(1, value);
  @$pb.TagNumber(2)
  $core.bool hasVault() => $_has(1);
  @$pb.TagNumber(2)
  void clearVault() => $_clearField(2);
}

/// A key only the person's recovery words can open, which approves replacing their identity. Every
/// device can make one; none can use it.
class RecoveryAuthority extends $pb.GeneratedMessage {
  factory RecoveryAuthority({
    $core.String? lookupId,
    $core.List<$core.int>? publicKey,
    $core.List<$core.int>? sealedKey,
  }) {
    final result = RecoveryAuthority._();
    if (lookupId != null) result.lookupId = lookupId;
    if (publicKey != null) result.publicKey = publicKey;
    if (sealedKey != null) result.sealedKey = sealedKey;
    return result;
  }

  RecoveryAuthority._();

  factory RecoveryAuthority.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RecoveryAuthority()..mergeFromBuffer(data, registry);
  factory RecoveryAuthority.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RecoveryAuthority()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'RecoveryAuthority',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: RecoveryAuthority.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'lookupId')
    ..a<$core.List<$core.int>>(
        2, _omitFieldNames ? '' : 'publicKey', $pb.PbFieldType.OY)
    ..a<$core.List<$core.int>>(
        3, _omitFieldNames ? '' : 'sealedKey', $pb.PbFieldType.OY)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RecoveryAuthority clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RecoveryAuthority copyWith(void Function(RecoveryAuthority) updates) =>
      super.copyWith((message) => updates(message as RecoveryAuthority))
          as RecoveryAuthority;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use RecoveryAuthority() / RecoveryAuthority.new instead')
  static RecoveryAuthority create() => RecoveryAuthority._();
  static $pb.GeneratedMessage $_createMessage() => RecoveryAuthority._();
  @$core.override
  RecoveryAuthority createEmptyInstance() => RecoveryAuthority._();
  @$core.pragma('dart2js:noInline')
  static RecoveryAuthority getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<RecoveryAuthority>(
          RecoveryAuthority.$_createMessage);
  static RecoveryAuthority? _defaultInstance;

  /// 32 lower-case hex characters, derived from the recovery key and this server's identity key;
  /// unrelated to the identity vault's.
  @$pb.TagNumber(1)
  $core.String get lookupId => $_getSZ(0);
  @$pb.TagNumber(1)
  set lookupId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasLookupId() => $_has(0);
  @$pb.TagNumber(1)
  void clearLookupId() => $_clearField(1);

  /// Ed25519, 32 bytes.
  @$pb.TagNumber(2)
  $core.List<$core.int> get publicKey => $_getN(1);
  @$pb.TagNumber(2)
  set publicKey($core.List<$core.int> value) => $_setBytes(1, value);
  @$pb.TagNumber(2)
  $core.bool hasPublicKey() => $_has(1);
  @$pb.TagNumber(2)
  void clearPublicKey() => $_clearField(2);

  /// The private half, sealed for the recovery words. Opaque, at most 256 bytes.
  @$pb.TagNumber(3)
  $core.List<$core.int> get sealedKey => $_getN(2);
  @$pb.TagNumber(3)
  set sealedKey($core.List<$core.int> value) => $_setBytes(2, value);
  @$pb.TagNumber(3)
  $core.bool hasSealedKey() => $_has(2);
  @$pb.TagNumber(3)
  void clearSealedKey() => $_clearField(3);
}

/// Sets the account's recovery authority.
class PutRecoveryAuthorityRequest extends $pb.GeneratedMessage {
  factory PutRecoveryAuthorityRequest({
    RecoveryAuthority? authority,
  }) {
    final result = PutRecoveryAuthorityRequest._();
    if (authority != null) result.authority = authority;
    return result;
  }

  PutRecoveryAuthorityRequest._();

  factory PutRecoveryAuthorityRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      PutRecoveryAuthorityRequest()..mergeFromBuffer(data, registry);
  factory PutRecoveryAuthorityRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      PutRecoveryAuthorityRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'PutRecoveryAuthorityRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: PutRecoveryAuthorityRequest.$_createMessage)
    ..aOM<RecoveryAuthority>(1, _omitFieldNames ? '' : 'authority',
        subBuilder: RecoveryAuthority.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PutRecoveryAuthorityRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PutRecoveryAuthorityRequest copyWith(
          void Function(PutRecoveryAuthorityRequest) updates) =>
      super.copyWith(
              (message) => updates(message as PutRecoveryAuthorityRequest))
          as PutRecoveryAuthorityRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use PutRecoveryAuthorityRequest() / PutRecoveryAuthorityRequest.new instead')
  static PutRecoveryAuthorityRequest create() =>
      PutRecoveryAuthorityRequest._();
  static $pb.GeneratedMessage $_createMessage() =>
      PutRecoveryAuthorityRequest._();
  @$core.override
  PutRecoveryAuthorityRequest createEmptyInstance() =>
      PutRecoveryAuthorityRequest._();
  @$core.pragma('dart2js:noInline')
  static PutRecoveryAuthorityRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<PutRecoveryAuthorityRequest>(
          PutRecoveryAuthorityRequest.$_createMessage);
  static PutRecoveryAuthorityRequest? _defaultInstance;

  @$pb.TagNumber(1)
  RecoveryAuthority get authority => $_getN(0);
  @$pb.TagNumber(1)
  set authority(RecoveryAuthority value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasAuthority() => $_has(0);
  @$pb.TagNumber(1)
  void clearAuthority() => $_clearField(1);
  @$pb.TagNumber(1)
  RecoveryAuthority ensureAuthority() => $_ensure(0);
}

/// Nothing to say.
class PutRecoveryAuthorityResponse extends $pb.GeneratedMessage {
  factory PutRecoveryAuthorityResponse() => PutRecoveryAuthorityResponse._();

  PutRecoveryAuthorityResponse._();

  factory PutRecoveryAuthorityResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      PutRecoveryAuthorityResponse()..mergeFromBuffer(data, registry);
  factory PutRecoveryAuthorityResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      PutRecoveryAuthorityResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'PutRecoveryAuthorityResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: PutRecoveryAuthorityResponse.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PutRecoveryAuthorityResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PutRecoveryAuthorityResponse copyWith(
          void Function(PutRecoveryAuthorityResponse) updates) =>
      super.copyWith(
              (message) => updates(message as PutRecoveryAuthorityResponse))
          as PutRecoveryAuthorityResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use PutRecoveryAuthorityResponse() / PutRecoveryAuthorityResponse.new instead')
  static PutRecoveryAuthorityResponse create() =>
      PutRecoveryAuthorityResponse._();
  static $pb.GeneratedMessage $_createMessage() =>
      PutRecoveryAuthorityResponse._();
  @$core.override
  PutRecoveryAuthorityResponse createEmptyInstance() =>
      PutRecoveryAuthorityResponse._();
  @$core.pragma('dart2js:noInline')
  static PutRecoveryAuthorityResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<PutRecoveryAuthorityResponse>(
          PutRecoveryAuthorityResponse.$_createMessage);
  static PutRecoveryAuthorityResponse? _defaultInstance;
}

/// Changes the account's recovery authority for one sealed for new recovery words.
class RotateRecoveryAuthorityRequest extends $pb.GeneratedMessage {
  factory RotateRecoveryAuthorityRequest({
    RecoveryAuthority? next,
    $core.List<$core.int>? signature,
    $core.String? authenticatorCode,
  }) {
    final result = RotateRecoveryAuthorityRequest._();
    if (next != null) result.next = next;
    if (signature != null) result.signature = signature;
    if (authenticatorCode != null) result.authenticatorCode = authenticatorCode;
    return result;
  }

  RotateRecoveryAuthorityRequest._();

  factory RotateRecoveryAuthorityRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RotateRecoveryAuthorityRequest()..mergeFromBuffer(data, registry);
  factory RotateRecoveryAuthorityRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RotateRecoveryAuthorityRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'RotateRecoveryAuthorityRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: RotateRecoveryAuthorityRequest.$_createMessage)
    ..aOM<RecoveryAuthority>(1, _omitFieldNames ? '' : 'next',
        subBuilder: RecoveryAuthority.$_createMessage)
    ..a<$core.List<$core.int>>(
        2, _omitFieldNames ? '' : 'signature', $pb.PbFieldType.OY)
    ..aOS(3, _omitFieldNames ? '' : 'authenticatorCode')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RotateRecoveryAuthorityRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RotateRecoveryAuthorityRequest copyWith(
          void Function(RotateRecoveryAuthorityRequest) updates) =>
      super.copyWith(
              (message) => updates(message as RotateRecoveryAuthorityRequest))
          as RotateRecoveryAuthorityRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use RotateRecoveryAuthorityRequest() / RotateRecoveryAuthorityRequest.new instead')
  static RotateRecoveryAuthorityRequest create() =>
      RotateRecoveryAuthorityRequest._();
  static $pb.GeneratedMessage $_createMessage() =>
      RotateRecoveryAuthorityRequest._();
  @$core.override
  RotateRecoveryAuthorityRequest createEmptyInstance() =>
      RotateRecoveryAuthorityRequest._();
  @$core.pragma('dart2js:noInline')
  static RotateRecoveryAuthorityRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<RotateRecoveryAuthorityRequest>(
          RotateRecoveryAuthorityRequest.$_createMessage);
  static RotateRecoveryAuthorityRequest? _defaultInstance;

  @$pb.TagNumber(1)
  RecoveryAuthority get next => $_getN(0);
  @$pb.TagNumber(1)
  set next(RecoveryAuthority value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasNext() => $_has(0);
  @$pb.TagNumber(1)
  void clearNext() => $_clearField(1);
  @$pb.TagNumber(1)
  RecoveryAuthority ensureNext() => $_ensure(0);

  /// Ed25519 by the current authority over "raindrop/recovery-authority-rotation/v1\n" and these
  /// fields, each after its length as a u16 (big-endian): the server's identity key, the account id,
  /// the current authority's public key, next.lookup_id, next.public_key, SHA-256(next.sealed_key).
  /// It is good once: the authority it names is gone afterwards.
  @$pb.TagNumber(2)
  $core.List<$core.int> get signature => $_getN(1);
  @$pb.TagNumber(2)
  set signature($core.List<$core.int> value) => $_setBytes(1, value);
  @$pb.TagNumber(2)
  $core.bool hasSignature() => $_has(1);
  @$pb.TagNumber(2)
  void clearSignature() => $_clearField(2);

  /// As for replacing the identity: needed when the account has an authenticator.
  @$pb.TagNumber(3)
  $core.String get authenticatorCode => $_getSZ(2);
  @$pb.TagNumber(3)
  set authenticatorCode($core.String value) => $_setString(2, value);
  @$pb.TagNumber(3)
  $core.bool hasAuthenticatorCode() => $_has(2);
  @$pb.TagNumber(3)
  void clearAuthenticatorCode() => $_clearField(3);
}

/// Nothing to say.
class RotateRecoveryAuthorityResponse extends $pb.GeneratedMessage {
  factory RotateRecoveryAuthorityResponse() =>
      RotateRecoveryAuthorityResponse._();

  RotateRecoveryAuthorityResponse._();

  factory RotateRecoveryAuthorityResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RotateRecoveryAuthorityResponse()..mergeFromBuffer(data, registry);
  factory RotateRecoveryAuthorityResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RotateRecoveryAuthorityResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'RotateRecoveryAuthorityResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: RotateRecoveryAuthorityResponse.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RotateRecoveryAuthorityResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RotateRecoveryAuthorityResponse copyWith(
          void Function(RotateRecoveryAuthorityResponse) updates) =>
      super.copyWith(
              (message) => updates(message as RotateRecoveryAuthorityResponse))
          as RotateRecoveryAuthorityResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use RotateRecoveryAuthorityResponse() / RotateRecoveryAuthorityResponse.new instead')
  static RotateRecoveryAuthorityResponse create() =>
      RotateRecoveryAuthorityResponse._();
  static $pb.GeneratedMessage $_createMessage() =>
      RotateRecoveryAuthorityResponse._();
  @$core.override
  RotateRecoveryAuthorityResponse createEmptyInstance() =>
      RotateRecoveryAuthorityResponse._();
  @$core.pragma('dart2js:noInline')
  static RotateRecoveryAuthorityResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<RotateRecoveryAuthorityResponse>(
          RotateRecoveryAuthorityResponse.$_createMessage);
  static RotateRecoveryAuthorityResponse? _defaultInstance;
}

/// Asks about the account's recovery authority.
class GetRecoveryAuthorityStatusRequest extends $pb.GeneratedMessage {
  factory GetRecoveryAuthorityStatusRequest() =>
      GetRecoveryAuthorityStatusRequest._();

  GetRecoveryAuthorityStatusRequest._();

  factory GetRecoveryAuthorityStatusRequest.fromBuffer(
          $core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GetRecoveryAuthorityStatusRequest()..mergeFromBuffer(data, registry);
  factory GetRecoveryAuthorityStatusRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GetRecoveryAuthorityStatusRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'GetRecoveryAuthorityStatusRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: GetRecoveryAuthorityStatusRequest.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GetRecoveryAuthorityStatusRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GetRecoveryAuthorityStatusRequest copyWith(
          void Function(GetRecoveryAuthorityStatusRequest) updates) =>
      super.copyWith((message) =>
              updates(message as GetRecoveryAuthorityStatusRequest))
          as GetRecoveryAuthorityStatusRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use GetRecoveryAuthorityStatusRequest() / GetRecoveryAuthorityStatusRequest.new instead')
  static GetRecoveryAuthorityStatusRequest create() =>
      GetRecoveryAuthorityStatusRequest._();
  static $pb.GeneratedMessage $_createMessage() =>
      GetRecoveryAuthorityStatusRequest._();
  @$core.override
  GetRecoveryAuthorityStatusRequest createEmptyInstance() =>
      GetRecoveryAuthorityStatusRequest._();
  @$core.pragma('dart2js:noInline')
  static GetRecoveryAuthorityStatusRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<GetRecoveryAuthorityStatusRequest>(
          GetRecoveryAuthorityStatusRequest.$_createMessage);
  static GetRecoveryAuthorityStatusRequest? _defaultInstance;
}

/// The lookup id it is stored under; absent when there is none.
class GetRecoveryAuthorityStatusResponse extends $pb.GeneratedMessage {
  factory GetRecoveryAuthorityStatusResponse({
    $core.String? lookupId,
  }) {
    final result = GetRecoveryAuthorityStatusResponse._();
    if (lookupId != null) result.lookupId = lookupId;
    return result;
  }

  GetRecoveryAuthorityStatusResponse._();

  factory GetRecoveryAuthorityStatusResponse.fromBuffer(
          $core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GetRecoveryAuthorityStatusResponse()..mergeFromBuffer(data, registry);
  factory GetRecoveryAuthorityStatusResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GetRecoveryAuthorityStatusResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'GetRecoveryAuthorityStatusResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: GetRecoveryAuthorityStatusResponse.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'lookupId')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GetRecoveryAuthorityStatusResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GetRecoveryAuthorityStatusResponse copyWith(
          void Function(GetRecoveryAuthorityStatusResponse) updates) =>
      super.copyWith((message) =>
              updates(message as GetRecoveryAuthorityStatusResponse))
          as GetRecoveryAuthorityStatusResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use GetRecoveryAuthorityStatusResponse() / GetRecoveryAuthorityStatusResponse.new instead')
  static GetRecoveryAuthorityStatusResponse create() =>
      GetRecoveryAuthorityStatusResponse._();
  static $pb.GeneratedMessage $_createMessage() =>
      GetRecoveryAuthorityStatusResponse._();
  @$core.override
  GetRecoveryAuthorityStatusResponse createEmptyInstance() =>
      GetRecoveryAuthorityStatusResponse._();
  @$core.pragma('dart2js:noInline')
  static GetRecoveryAuthorityStatusResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<GetRecoveryAuthorityStatusResponse>(
          GetRecoveryAuthorityStatusResponse.$_createMessage);
  static GetRecoveryAuthorityStatusResponse? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get lookupId => $_getSZ(0);
  @$pb.TagNumber(1)
  set lookupId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasLookupId() => $_has(0);
  @$pb.TagNumber(1)
  void clearLookupId() => $_clearField(1);
}

/// Asks for a recovery authority by its lookup id.
class GetRecoveryAuthorityRequest extends $pb.GeneratedMessage {
  factory GetRecoveryAuthorityRequest({
    $core.String? lookupId,
  }) {
    final result = GetRecoveryAuthorityRequest._();
    if (lookupId != null) result.lookupId = lookupId;
    return result;
  }

  GetRecoveryAuthorityRequest._();

  factory GetRecoveryAuthorityRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GetRecoveryAuthorityRequest()..mergeFromBuffer(data, registry);
  factory GetRecoveryAuthorityRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GetRecoveryAuthorityRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'GetRecoveryAuthorityRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: GetRecoveryAuthorityRequest.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'lookupId')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GetRecoveryAuthorityRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GetRecoveryAuthorityRequest copyWith(
          void Function(GetRecoveryAuthorityRequest) updates) =>
      super.copyWith(
              (message) => updates(message as GetRecoveryAuthorityRequest))
          as GetRecoveryAuthorityRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use GetRecoveryAuthorityRequest() / GetRecoveryAuthorityRequest.new instead')
  static GetRecoveryAuthorityRequest create() =>
      GetRecoveryAuthorityRequest._();
  static $pb.GeneratedMessage $_createMessage() =>
      GetRecoveryAuthorityRequest._();
  @$core.override
  GetRecoveryAuthorityRequest createEmptyInstance() =>
      GetRecoveryAuthorityRequest._();
  @$core.pragma('dart2js:noInline')
  static GetRecoveryAuthorityRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<GetRecoveryAuthorityRequest>(
          GetRecoveryAuthorityRequest.$_createMessage);
  static GetRecoveryAuthorityRequest? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get lookupId => $_getSZ(0);
  @$pb.TagNumber(1)
  set lookupId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasLookupId() => $_has(0);
  @$pb.TagNumber(1)
  void clearLookupId() => $_clearField(1);
}

/// The authority, and the account it is for.
class GetRecoveryAuthorityResponse extends $pb.GeneratedMessage {
  factory GetRecoveryAuthorityResponse({
    $core.String? userId,
    RecoveryAuthority? authority,
  }) {
    final result = GetRecoveryAuthorityResponse._();
    if (userId != null) result.userId = userId;
    if (authority != null) result.authority = authority;
    return result;
  }

  GetRecoveryAuthorityResponse._();

  factory GetRecoveryAuthorityResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GetRecoveryAuthorityResponse()..mergeFromBuffer(data, registry);
  factory GetRecoveryAuthorityResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GetRecoveryAuthorityResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'GetRecoveryAuthorityResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: GetRecoveryAuthorityResponse.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'userId')
    ..aOM<RecoveryAuthority>(2, _omitFieldNames ? '' : 'authority',
        subBuilder: RecoveryAuthority.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GetRecoveryAuthorityResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GetRecoveryAuthorityResponse copyWith(
          void Function(GetRecoveryAuthorityResponse) updates) =>
      super.copyWith(
              (message) => updates(message as GetRecoveryAuthorityResponse))
          as GetRecoveryAuthorityResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use GetRecoveryAuthorityResponse() / GetRecoveryAuthorityResponse.new instead')
  static GetRecoveryAuthorityResponse create() =>
      GetRecoveryAuthorityResponse._();
  static $pb.GeneratedMessage $_createMessage() =>
      GetRecoveryAuthorityResponse._();
  @$core.override
  GetRecoveryAuthorityResponse createEmptyInstance() =>
      GetRecoveryAuthorityResponse._();
  @$core.pragma('dart2js:noInline')
  static GetRecoveryAuthorityResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<GetRecoveryAuthorityResponse>(
          GetRecoveryAuthorityResponse.$_createMessage);
  static GetRecoveryAuthorityResponse? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get userId => $_getSZ(0);
  @$pb.TagNumber(1)
  set userId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasUserId() => $_has(0);
  @$pb.TagNumber(1)
  void clearUserId() => $_clearField(1);

  @$pb.TagNumber(2)
  RecoveryAuthority get authority => $_getN(1);
  @$pb.TagNumber(2)
  set authority(RecoveryAuthority value) => $_setField(2, value);
  @$pb.TagNumber(2)
  $core.bool hasAuthority() => $_has(1);
  @$pb.TagNumber(2)
  void clearAuthority() => $_clearField(2);
  @$pb.TagNumber(2)
  RecoveryAuthority ensureAuthority() => $_ensure(1);
}

/// Sets the account's authenticator.
class EnrollAuthenticatorRequest extends $pb.GeneratedMessage {
  factory EnrollAuthenticatorRequest({
    $core.List<$core.int>? secret,
    $core.String? code,
    $core.Iterable<$core.String>? backupCodes,
  }) {
    final result = EnrollAuthenticatorRequest._();
    if (secret != null) result.secret = secret;
    if (code != null) result.code = code;
    if (backupCodes != null) result.backupCodes.addAll(backupCodes);
    return result;
  }

  EnrollAuthenticatorRequest._();

  factory EnrollAuthenticatorRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      EnrollAuthenticatorRequest()..mergeFromBuffer(data, registry);
  factory EnrollAuthenticatorRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      EnrollAuthenticatorRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'EnrollAuthenticatorRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: EnrollAuthenticatorRequest.$_createMessage)
    ..a<$core.List<$core.int>>(
        1, _omitFieldNames ? '' : 'secret', $pb.PbFieldType.OY)
    ..aOS(2, _omitFieldNames ? '' : 'code')
    ..pPS(3, _omitFieldNames ? '' : 'backupCodes')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  EnrollAuthenticatorRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  EnrollAuthenticatorRequest copyWith(
          void Function(EnrollAuthenticatorRequest) updates) =>
      super.copyWith(
              (message) => updates(message as EnrollAuthenticatorRequest))
          as EnrollAuthenticatorRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use EnrollAuthenticatorRequest() / EnrollAuthenticatorRequest.new instead')
  static EnrollAuthenticatorRequest create() => EnrollAuthenticatorRequest._();
  static $pb.GeneratedMessage $_createMessage() =>
      EnrollAuthenticatorRequest._();
  @$core.override
  EnrollAuthenticatorRequest createEmptyInstance() =>
      EnrollAuthenticatorRequest._();
  @$core.pragma('dart2js:noInline')
  static EnrollAuthenticatorRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<EnrollAuthenticatorRequest>(
          EnrollAuthenticatorRequest.$_createMessage);
  static EnrollAuthenticatorRequest? _defaultInstance;

  /// The TOTP secret (RFC 6238: SHA-1, 30 seconds, 6 digits), 20 to 64 bytes.
  @$pb.TagNumber(1)
  $core.List<$core.int> get secret => $_getN(0);
  @$pb.TagNumber(1)
  set secret($core.List<$core.int> value) => $_setBytes(0, value);
  @$pb.TagNumber(1)
  $core.bool hasSecret() => $_has(0);
  @$pb.TagNumber(1)
  void clearSecret() => $_clearField(1);

  /// A current code from that secret, proving the authenticator app holds it.
  @$pb.TagNumber(2)
  $core.String get code => $_getSZ(1);
  @$pb.TagNumber(2)
  set code($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasCode() => $_has(1);
  @$pb.TagNumber(2)
  void clearCode() => $_clearField(2);

  /// One-time backup codes, at most 10, each 8 to 32 characters. Stored hashed.
  @$pb.TagNumber(3)
  $pb.PbList<$core.String> get backupCodes => $_getList(2);
}

/// A human-readable confirmation.
class EnrollAuthenticatorResponse extends $pb.GeneratedMessage {
  factory EnrollAuthenticatorResponse({
    $core.String? message,
  }) {
    final result = EnrollAuthenticatorResponse._();
    if (message != null) result.message = message;
    return result;
  }

  EnrollAuthenticatorResponse._();

  factory EnrollAuthenticatorResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      EnrollAuthenticatorResponse()..mergeFromBuffer(data, registry);
  factory EnrollAuthenticatorResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      EnrollAuthenticatorResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'EnrollAuthenticatorResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: EnrollAuthenticatorResponse.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'message')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  EnrollAuthenticatorResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  EnrollAuthenticatorResponse copyWith(
          void Function(EnrollAuthenticatorResponse) updates) =>
      super.copyWith(
              (message) => updates(message as EnrollAuthenticatorResponse))
          as EnrollAuthenticatorResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use EnrollAuthenticatorResponse() / EnrollAuthenticatorResponse.new instead')
  static EnrollAuthenticatorResponse create() =>
      EnrollAuthenticatorResponse._();
  static $pb.GeneratedMessage $_createMessage() =>
      EnrollAuthenticatorResponse._();
  @$core.override
  EnrollAuthenticatorResponse createEmptyInstance() =>
      EnrollAuthenticatorResponse._();
  @$core.pragma('dart2js:noInline')
  static EnrollAuthenticatorResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<EnrollAuthenticatorResponse>(
          EnrollAuthenticatorResponse.$_createMessage);
  static EnrollAuthenticatorResponse? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get message => $_getSZ(0);
  @$pb.TagNumber(1)
  set message($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasMessage() => $_has(0);
  @$pb.TagNumber(1)
  void clearMessage() => $_clearField(1);
}

/// Removes the account's authenticator.
class DisableAuthenticatorRequest extends $pb.GeneratedMessage {
  factory DisableAuthenticatorRequest() => DisableAuthenticatorRequest._();

  DisableAuthenticatorRequest._();

  factory DisableAuthenticatorRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      DisableAuthenticatorRequest()..mergeFromBuffer(data, registry);
  factory DisableAuthenticatorRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      DisableAuthenticatorRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'DisableAuthenticatorRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: DisableAuthenticatorRequest.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  DisableAuthenticatorRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  DisableAuthenticatorRequest copyWith(
          void Function(DisableAuthenticatorRequest) updates) =>
      super.copyWith(
              (message) => updates(message as DisableAuthenticatorRequest))
          as DisableAuthenticatorRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use DisableAuthenticatorRequest() / DisableAuthenticatorRequest.new instead')
  static DisableAuthenticatorRequest create() =>
      DisableAuthenticatorRequest._();
  static $pb.GeneratedMessage $_createMessage() =>
      DisableAuthenticatorRequest._();
  @$core.override
  DisableAuthenticatorRequest createEmptyInstance() =>
      DisableAuthenticatorRequest._();
  @$core.pragma('dart2js:noInline')
  static DisableAuthenticatorRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<DisableAuthenticatorRequest>(
          DisableAuthenticatorRequest.$_createMessage);
  static DisableAuthenticatorRequest? _defaultInstance;
}

/// A human-readable confirmation.
class DisableAuthenticatorResponse extends $pb.GeneratedMessage {
  factory DisableAuthenticatorResponse({
    $core.String? message,
  }) {
    final result = DisableAuthenticatorResponse._();
    if (message != null) result.message = message;
    return result;
  }

  DisableAuthenticatorResponse._();

  factory DisableAuthenticatorResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      DisableAuthenticatorResponse()..mergeFromBuffer(data, registry);
  factory DisableAuthenticatorResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      DisableAuthenticatorResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'DisableAuthenticatorResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: DisableAuthenticatorResponse.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'message')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  DisableAuthenticatorResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  DisableAuthenticatorResponse copyWith(
          void Function(DisableAuthenticatorResponse) updates) =>
      super.copyWith(
              (message) => updates(message as DisableAuthenticatorResponse))
          as DisableAuthenticatorResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use DisableAuthenticatorResponse() / DisableAuthenticatorResponse.new instead')
  static DisableAuthenticatorResponse create() =>
      DisableAuthenticatorResponse._();
  static $pb.GeneratedMessage $_createMessage() =>
      DisableAuthenticatorResponse._();
  @$core.override
  DisableAuthenticatorResponse createEmptyInstance() =>
      DisableAuthenticatorResponse._();
  @$core.pragma('dart2js:noInline')
  static DisableAuthenticatorResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<DisableAuthenticatorResponse>(
          DisableAuthenticatorResponse.$_createMessage);
  static DisableAuthenticatorResponse? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get message => $_getSZ(0);
  @$pb.TagNumber(1)
  set message($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasMessage() => $_has(0);
  @$pb.TagNumber(1)
  void clearMessage() => $_clearField(1);
}

/// Asks about the account's authenticator.
class GetAuthenticatorStatusRequest extends $pb.GeneratedMessage {
  factory GetAuthenticatorStatusRequest() => GetAuthenticatorStatusRequest._();

  GetAuthenticatorStatusRequest._();

  factory GetAuthenticatorStatusRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GetAuthenticatorStatusRequest()..mergeFromBuffer(data, registry);
  factory GetAuthenticatorStatusRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GetAuthenticatorStatusRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'GetAuthenticatorStatusRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: GetAuthenticatorStatusRequest.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GetAuthenticatorStatusRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GetAuthenticatorStatusRequest copyWith(
          void Function(GetAuthenticatorStatusRequest) updates) =>
      super.copyWith(
              (message) => updates(message as GetAuthenticatorStatusRequest))
          as GetAuthenticatorStatusRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use GetAuthenticatorStatusRequest() / GetAuthenticatorStatusRequest.new instead')
  static GetAuthenticatorStatusRequest create() =>
      GetAuthenticatorStatusRequest._();
  static $pb.GeneratedMessage $_createMessage() =>
      GetAuthenticatorStatusRequest._();
  @$core.override
  GetAuthenticatorStatusRequest createEmptyInstance() =>
      GetAuthenticatorStatusRequest._();
  @$core.pragma('dart2js:noInline')
  static GetAuthenticatorStatusRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<GetAuthenticatorStatusRequest>(
          GetAuthenticatorStatusRequest.$_createMessage);
  static GetAuthenticatorStatusRequest? _defaultInstance;
}

/// Whether there is one.
class GetAuthenticatorStatusResponse extends $pb.GeneratedMessage {
  factory GetAuthenticatorStatusResponse({
    $core.bool? enabled,
    $core.int? backupCodesLeft,
  }) {
    final result = GetAuthenticatorStatusResponse._();
    if (enabled != null) result.enabled = enabled;
    if (backupCodesLeft != null) result.backupCodesLeft = backupCodesLeft;
    return result;
  }

  GetAuthenticatorStatusResponse._();

  factory GetAuthenticatorStatusResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GetAuthenticatorStatusResponse()..mergeFromBuffer(data, registry);
  factory GetAuthenticatorStatusResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GetAuthenticatorStatusResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'GetAuthenticatorStatusResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: GetAuthenticatorStatusResponse.$_createMessage)
    ..aOB(1, _omitFieldNames ? '' : 'enabled')
    ..aI(2, _omitFieldNames ? '' : 'backupCodesLeft')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GetAuthenticatorStatusResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GetAuthenticatorStatusResponse copyWith(
          void Function(GetAuthenticatorStatusResponse) updates) =>
      super.copyWith(
              (message) => updates(message as GetAuthenticatorStatusResponse))
          as GetAuthenticatorStatusResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use GetAuthenticatorStatusResponse() / GetAuthenticatorStatusResponse.new instead')
  static GetAuthenticatorStatusResponse create() =>
      GetAuthenticatorStatusResponse._();
  static $pb.GeneratedMessage $_createMessage() =>
      GetAuthenticatorStatusResponse._();
  @$core.override
  GetAuthenticatorStatusResponse createEmptyInstance() =>
      GetAuthenticatorStatusResponse._();
  @$core.pragma('dart2js:noInline')
  static GetAuthenticatorStatusResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<GetAuthenticatorStatusResponse>(
          GetAuthenticatorStatusResponse.$_createMessage);
  static GetAuthenticatorStatusResponse? _defaultInstance;

  @$pb.TagNumber(1)
  $core.bool get enabled => $_getBF(0);
  @$pb.TagNumber(1)
  set enabled($core.bool value) => $_setBool(0, value);
  @$pb.TagNumber(1)
  $core.bool hasEnabled() => $_has(0);
  @$pb.TagNumber(1)
  void clearEnabled() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.int get backupCodesLeft => $_getIZ(1);
  @$pb.TagNumber(2)
  set backupCodesLeft($core.int value) => $_setSignedInt32(1, value);
  @$pb.TagNumber(2)
  $core.bool hasBackupCodesLeft() => $_has(1);
  @$pb.TagNumber(2)
  void clearBackupCodesLeft() => $_clearField(2);
}

/// A device waiting to be added to the account without an authenticator code.
class PendingRecovery extends $pb.GeneratedMessage {
  factory PendingRecovery({
    $core.String? deviceId,
    $1.Timestamp? requestedAt,
    $1.Timestamp? eligibleAt,
  }) {
    final result = PendingRecovery._();
    if (deviceId != null) result.deviceId = deviceId;
    if (requestedAt != null) result.requestedAt = requestedAt;
    if (eligibleAt != null) result.eligibleAt = eligibleAt;
    return result;
  }

  PendingRecovery._();

  factory PendingRecovery.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      PendingRecovery()..mergeFromBuffer(data, registry);
  factory PendingRecovery.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      PendingRecovery()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'PendingRecovery',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: PendingRecovery.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'deviceId')
    ..aOM<$1.Timestamp>(2, _omitFieldNames ? '' : 'requestedAt',
        subBuilder: $1.Timestamp.$_createMessage)
    ..aOM<$1.Timestamp>(3, _omitFieldNames ? '' : 'eligibleAt',
        subBuilder: $1.Timestamp.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PendingRecovery clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PendingRecovery copyWith(void Function(PendingRecovery) updates) =>
      super.copyWith((message) => updates(message as PendingRecovery))
          as PendingRecovery;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use PendingRecovery() / PendingRecovery.new instead')
  static PendingRecovery create() => PendingRecovery._();
  static $pb.GeneratedMessage $_createMessage() => PendingRecovery._();
  @$core.override
  PendingRecovery createEmptyInstance() => PendingRecovery._();
  @$core.pragma('dart2js:noInline')
  static PendingRecovery getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<PendingRecovery>(
          PendingRecovery.$_createMessage);
  static PendingRecovery? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get deviceId => $_getSZ(0);
  @$pb.TagNumber(1)
  set deviceId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasDeviceId() => $_has(0);
  @$pb.TagNumber(1)
  void clearDeviceId() => $_clearField(1);

  @$pb.TagNumber(2)
  $1.Timestamp get requestedAt => $_getN(1);
  @$pb.TagNumber(2)
  set requestedAt($1.Timestamp value) => $_setField(2, value);
  @$pb.TagNumber(2)
  $core.bool hasRequestedAt() => $_has(1);
  @$pb.TagNumber(2)
  void clearRequestedAt() => $_clearField(2);
  @$pb.TagNumber(2)
  $1.Timestamp ensureRequestedAt() => $_ensure(1);

  /// When it gets in, unless cancelled before then.
  @$pb.TagNumber(3)
  $1.Timestamp get eligibleAt => $_getN(2);
  @$pb.TagNumber(3)
  set eligibleAt($1.Timestamp value) => $_setField(3, value);
  @$pb.TagNumber(3)
  $core.bool hasEligibleAt() => $_has(2);
  @$pb.TagNumber(3)
  void clearEligibleAt() => $_clearField(3);
  @$pb.TagNumber(3)
  $1.Timestamp ensureEligibleAt() => $_ensure(2);
}

/// Asks for the running recovery waits.
class GetRecoveryStatusRequest extends $pb.GeneratedMessage {
  factory GetRecoveryStatusRequest() => GetRecoveryStatusRequest._();

  GetRecoveryStatusRequest._();

  factory GetRecoveryStatusRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GetRecoveryStatusRequest()..mergeFromBuffer(data, registry);
  factory GetRecoveryStatusRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GetRecoveryStatusRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'GetRecoveryStatusRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: GetRecoveryStatusRequest.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GetRecoveryStatusRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GetRecoveryStatusRequest copyWith(
          void Function(GetRecoveryStatusRequest) updates) =>
      super.copyWith((message) => updates(message as GetRecoveryStatusRequest))
          as GetRecoveryStatusRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use GetRecoveryStatusRequest() / GetRecoveryStatusRequest.new instead')
  static GetRecoveryStatusRequest create() => GetRecoveryStatusRequest._();
  static $pb.GeneratedMessage $_createMessage() => GetRecoveryStatusRequest._();
  @$core.override
  GetRecoveryStatusRequest createEmptyInstance() =>
      GetRecoveryStatusRequest._();
  @$core.pragma('dart2js:noInline')
  static GetRecoveryStatusRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<GetRecoveryStatusRequest>(
          GetRecoveryStatusRequest.$_createMessage);
  static GetRecoveryStatusRequest? _defaultInstance;
}

/// The running waits, oldest first; empty when there are none.
class GetRecoveryStatusResponse extends $pb.GeneratedMessage {
  factory GetRecoveryStatusResponse({
    $core.Iterable<PendingRecovery>? recoveries,
  }) {
    final result = GetRecoveryStatusResponse._();
    if (recoveries != null) result.recoveries.addAll(recoveries);
    return result;
  }

  GetRecoveryStatusResponse._();

  factory GetRecoveryStatusResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GetRecoveryStatusResponse()..mergeFromBuffer(data, registry);
  factory GetRecoveryStatusResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GetRecoveryStatusResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'GetRecoveryStatusResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: GetRecoveryStatusResponse.$_createMessage)
    ..pPM<PendingRecovery>(1, _omitFieldNames ? '' : 'recoveries',
        subBuilder: PendingRecovery.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GetRecoveryStatusResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GetRecoveryStatusResponse copyWith(
          void Function(GetRecoveryStatusResponse) updates) =>
      super.copyWith((message) => updates(message as GetRecoveryStatusResponse))
          as GetRecoveryStatusResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use GetRecoveryStatusResponse() / GetRecoveryStatusResponse.new instead')
  static GetRecoveryStatusResponse create() => GetRecoveryStatusResponse._();
  static $pb.GeneratedMessage $_createMessage() =>
      GetRecoveryStatusResponse._();
  @$core.override
  GetRecoveryStatusResponse createEmptyInstance() =>
      GetRecoveryStatusResponse._();
  @$core.pragma('dart2js:noInline')
  static GetRecoveryStatusResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<GetRecoveryStatusResponse>(
          GetRecoveryStatusResponse.$_createMessage);
  static GetRecoveryStatusResponse? _defaultInstance;

  @$pb.TagNumber(1)
  $pb.PbList<PendingRecovery> get recoveries => $_getList(0);
}

/// Cancels every running recovery wait.
class CancelRecoveryRequest extends $pb.GeneratedMessage {
  factory CancelRecoveryRequest() => CancelRecoveryRequest._();

  CancelRecoveryRequest._();

  factory CancelRecoveryRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      CancelRecoveryRequest()..mergeFromBuffer(data, registry);
  factory CancelRecoveryRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      CancelRecoveryRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'CancelRecoveryRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: CancelRecoveryRequest.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  CancelRecoveryRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  CancelRecoveryRequest copyWith(
          void Function(CancelRecoveryRequest) updates) =>
      super.copyWith((message) => updates(message as CancelRecoveryRequest))
          as CancelRecoveryRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use CancelRecoveryRequest() / CancelRecoveryRequest.new instead')
  static CancelRecoveryRequest create() => CancelRecoveryRequest._();
  static $pb.GeneratedMessage $_createMessage() => CancelRecoveryRequest._();
  @$core.override
  CancelRecoveryRequest createEmptyInstance() => CancelRecoveryRequest._();
  @$core.pragma('dart2js:noInline')
  static CancelRecoveryRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<CancelRecoveryRequest>(
          CancelRecoveryRequest.$_createMessage);
  static CancelRecoveryRequest? _defaultInstance;
}

/// How many were running.
class CancelRecoveryResponse extends $pb.GeneratedMessage {
  factory CancelRecoveryResponse({
    $core.int? cancelled,
  }) {
    final result = CancelRecoveryResponse._();
    if (cancelled != null) result.cancelled = cancelled;
    return result;
  }

  CancelRecoveryResponse._();

  factory CancelRecoveryResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      CancelRecoveryResponse()..mergeFromBuffer(data, registry);
  factory CancelRecoveryResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      CancelRecoveryResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'CancelRecoveryResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: CancelRecoveryResponse.$_createMessage)
    ..aI(1, _omitFieldNames ? '' : 'cancelled')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  CancelRecoveryResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  CancelRecoveryResponse copyWith(
          void Function(CancelRecoveryResponse) updates) =>
      super.copyWith((message) => updates(message as CancelRecoveryResponse))
          as CancelRecoveryResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use CancelRecoveryResponse() / CancelRecoveryResponse.new instead')
  static CancelRecoveryResponse create() => CancelRecoveryResponse._();
  static $pb.GeneratedMessage $_createMessage() => CancelRecoveryResponse._();
  @$core.override
  CancelRecoveryResponse createEmptyInstance() => CancelRecoveryResponse._();
  @$core.pragma('dart2js:noInline')
  static CancelRecoveryResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<CancelRecoveryResponse>(
          CancelRecoveryResponse.$_createMessage);
  static CancelRecoveryResponse? _defaultInstance;

  @$pb.TagNumber(1)
  $core.int get cancelled => $_getIZ(0);
  @$pb.TagNumber(1)
  set cancelled($core.int value) => $_setSignedInt32(0, value);
  @$pb.TagNumber(1)
  $core.bool hasCancelled() => $_has(0);
  @$pb.TagNumber(1)
  void clearCancelled() => $_clearField(1);
}

/// Starts a pairing.
class StartPairingRequest extends $pb.GeneratedMessage {
  factory StartPairingRequest({
    $core.List<$core.int>? offer,
  }) {
    final result = StartPairingRequest._();
    if (offer != null) result.offer = offer;
    return result;
  }

  StartPairingRequest._();

  factory StartPairingRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      StartPairingRequest()..mergeFromBuffer(data, registry);
  factory StartPairingRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      StartPairingRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'StartPairingRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: StartPairingRequest.$_createMessage)
    ..a<$core.List<$core.int>>(
        1, _omitFieldNames ? '' : 'offer', $pb.PbFieldType.OY)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  StartPairingRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  StartPairingRequest copyWith(void Function(StartPairingRequest) updates) =>
      super.copyWith((message) => updates(message as StartPairingRequest))
          as StartPairingRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core
      .Deprecated('Use StartPairingRequest() / StartPairingRequest.new instead')
  static StartPairingRequest create() => StartPairingRequest._();
  static $pb.GeneratedMessage $_createMessage() => StartPairingRequest._();
  @$core.override
  StartPairingRequest createEmptyInstance() => StartPairingRequest._();
  @$core.pragma('dart2js:noInline')
  static StartPairingRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<StartPairingRequest>(
          StartPairingRequest.$_createMessage);
  static StartPairingRequest? _defaultInstance;

  /// The new device's pairing offer: opaque, at most 1 KiB.
  @$pb.TagNumber(1)
  $core.List<$core.int> get offer => $_getN(0);
  @$pb.TagNumber(1)
  set offer($core.List<$core.int> value) => $_setBytes(0, value);
  @$pb.TagNumber(1)
  $core.bool hasOffer() => $_has(0);
  @$pb.TagNumber(1)
  void clearOffer() => $_clearField(1);
}

/// The pairing to show in the pairing code.
class StartPairingResponse extends $pb.GeneratedMessage {
  factory StartPairingResponse({
    $core.String? pairingId,
    $core.String? takeToken,
    $1.Timestamp? expiresAt,
  }) {
    final result = StartPairingResponse._();
    if (pairingId != null) result.pairingId = pairingId;
    if (takeToken != null) result.takeToken = takeToken;
    if (expiresAt != null) result.expiresAt = expiresAt;
    return result;
  }

  StartPairingResponse._();

  factory StartPairingResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      StartPairingResponse()..mergeFromBuffer(data, registry);
  factory StartPairingResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      StartPairingResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'StartPairingResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: StartPairingResponse.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'pairingId')
    ..aOS(2, _omitFieldNames ? '' : 'takeToken')
    ..aOM<$1.Timestamp>(3, _omitFieldNames ? '' : 'expiresAt',
        subBuilder: $1.Timestamp.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  StartPairingResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  StartPairingResponse copyWith(void Function(StartPairingResponse) updates) =>
      super.copyWith((message) => updates(message as StartPairingResponse))
          as StartPairingResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use StartPairingResponse() / StartPairingResponse.new instead')
  static StartPairingResponse create() => StartPairingResponse._();
  static $pb.GeneratedMessage $_createMessage() => StartPairingResponse._();
  @$core.override
  StartPairingResponse createEmptyInstance() => StartPairingResponse._();
  @$core.pragma('dart2js:noInline')
  static StartPairingResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<StartPairingResponse>(
          StartPairingResponse.$_createMessage);
  static StartPairingResponse? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get pairingId => $_getSZ(0);
  @$pb.TagNumber(1)
  set pairingId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasPairingId() => $_has(0);
  @$pb.TagNumber(1)
  void clearPairingId() => $_clearField(1);

  /// Kept by the new device and sent back to collect the approval.
  @$pb.TagNumber(2)
  $core.String get takeToken => $_getSZ(1);
  @$pb.TagNumber(2)
  set takeToken($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasTakeToken() => $_has(1);
  @$pb.TagNumber(2)
  void clearTakeToken() => $_clearField(2);

  @$pb.TagNumber(3)
  $1.Timestamp get expiresAt => $_getN(2);
  @$pb.TagNumber(3)
  set expiresAt($1.Timestamp value) => $_setField(3, value);
  @$pb.TagNumber(3)
  $core.bool hasExpiresAt() => $_has(2);
  @$pb.TagNumber(3)
  void clearExpiresAt() => $_clearField(3);
  @$pb.TagNumber(3)
  $1.Timestamp ensureExpiresAt() => $_ensure(2);
}

/// Fetches a pairing's offer.
class GetPairingOfferRequest extends $pb.GeneratedMessage {
  factory GetPairingOfferRequest({
    $core.String? pairingId,
  }) {
    final result = GetPairingOfferRequest._();
    if (pairingId != null) result.pairingId = pairingId;
    return result;
  }

  GetPairingOfferRequest._();

  factory GetPairingOfferRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GetPairingOfferRequest()..mergeFromBuffer(data, registry);
  factory GetPairingOfferRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GetPairingOfferRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'GetPairingOfferRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: GetPairingOfferRequest.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'pairingId')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GetPairingOfferRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GetPairingOfferRequest copyWith(
          void Function(GetPairingOfferRequest) updates) =>
      super.copyWith((message) => updates(message as GetPairingOfferRequest))
          as GetPairingOfferRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use GetPairingOfferRequest() / GetPairingOfferRequest.new instead')
  static GetPairingOfferRequest create() => GetPairingOfferRequest._();
  static $pb.GeneratedMessage $_createMessage() => GetPairingOfferRequest._();
  @$core.override
  GetPairingOfferRequest createEmptyInstance() => GetPairingOfferRequest._();
  @$core.pragma('dart2js:noInline')
  static GetPairingOfferRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<GetPairingOfferRequest>(
          GetPairingOfferRequest.$_createMessage);
  static GetPairingOfferRequest? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get pairingId => $_getSZ(0);
  @$pb.TagNumber(1)
  set pairingId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasPairingId() => $_has(0);
  @$pb.TagNumber(1)
  void clearPairingId() => $_clearField(1);
}

/// The offer, for checking against the pairing code's commitment.
class GetPairingOfferResponse extends $pb.GeneratedMessage {
  factory GetPairingOfferResponse({
    $core.List<$core.int>? offer,
  }) {
    final result = GetPairingOfferResponse._();
    if (offer != null) result.offer = offer;
    return result;
  }

  GetPairingOfferResponse._();

  factory GetPairingOfferResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GetPairingOfferResponse()..mergeFromBuffer(data, registry);
  factory GetPairingOfferResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GetPairingOfferResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'GetPairingOfferResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: GetPairingOfferResponse.$_createMessage)
    ..a<$core.List<$core.int>>(
        1, _omitFieldNames ? '' : 'offer', $pb.PbFieldType.OY)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GetPairingOfferResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GetPairingOfferResponse copyWith(
          void Function(GetPairingOfferResponse) updates) =>
      super.copyWith((message) => updates(message as GetPairingOfferResponse))
          as GetPairingOfferResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use GetPairingOfferResponse() / GetPairingOfferResponse.new instead')
  static GetPairingOfferResponse create() => GetPairingOfferResponse._();
  static $pb.GeneratedMessage $_createMessage() => GetPairingOfferResponse._();
  @$core.override
  GetPairingOfferResponse createEmptyInstance() => GetPairingOfferResponse._();
  @$core.pragma('dart2js:noInline')
  static GetPairingOfferResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<GetPairingOfferResponse>(
          GetPairingOfferResponse.$_createMessage);
  static GetPairingOfferResponse? _defaultInstance;

  @$pb.TagNumber(1)
  $core.List<$core.int> get offer => $_getN(0);
  @$pb.TagNumber(1)
  set offer($core.List<$core.int> value) => $_setBytes(0, value);
  @$pb.TagNumber(1)
  $core.bool hasOffer() => $_has(0);
  @$pb.TagNumber(1)
  void clearOffer() => $_clearField(1);
}

/// Approves a pairing.
class ApprovePairingRequest extends $pb.GeneratedMessage {
  factory ApprovePairingRequest({
    $core.String? pairingId,
    $core.List<$core.int>? approval,
  }) {
    final result = ApprovePairingRequest._();
    if (pairingId != null) result.pairingId = pairingId;
    if (approval != null) result.approval = approval;
    return result;
  }

  ApprovePairingRequest._();

  factory ApprovePairingRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ApprovePairingRequest()..mergeFromBuffer(data, registry);
  factory ApprovePairingRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ApprovePairingRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ApprovePairingRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: ApprovePairingRequest.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'pairingId')
    ..a<$core.List<$core.int>>(
        2, _omitFieldNames ? '' : 'approval', $pb.PbFieldType.OY)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ApprovePairingRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ApprovePairingRequest copyWith(
          void Function(ApprovePairingRequest) updates) =>
      super.copyWith((message) => updates(message as ApprovePairingRequest))
          as ApprovePairingRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use ApprovePairingRequest() / ApprovePairingRequest.new instead')
  static ApprovePairingRequest create() => ApprovePairingRequest._();
  static $pb.GeneratedMessage $_createMessage() => ApprovePairingRequest._();
  @$core.override
  ApprovePairingRequest createEmptyInstance() => ApprovePairingRequest._();
  @$core.pragma('dart2js:noInline')
  static ApprovePairingRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<ApprovePairingRequest>(
          ApprovePairingRequest.$_createMessage);
  static ApprovePairingRequest? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get pairingId => $_getSZ(0);
  @$pb.TagNumber(1)
  set pairingId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasPairingId() => $_has(0);
  @$pb.TagNumber(1)
  void clearPairingId() => $_clearField(1);

  /// Sealed to the new device; at most 512 KiB.
  @$pb.TagNumber(2)
  $core.List<$core.int> get approval => $_getN(1);
  @$pb.TagNumber(2)
  set approval($core.List<$core.int> value) => $_setBytes(1, value);
  @$pb.TagNumber(2)
  $core.bool hasApproval() => $_has(1);
  @$pb.TagNumber(2)
  void clearApproval() => $_clearField(2);
}

/// A human-readable confirmation.
class ApprovePairingResponse extends $pb.GeneratedMessage {
  factory ApprovePairingResponse({
    $core.String? message,
  }) {
    final result = ApprovePairingResponse._();
    if (message != null) result.message = message;
    return result;
  }

  ApprovePairingResponse._();

  factory ApprovePairingResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ApprovePairingResponse()..mergeFromBuffer(data, registry);
  factory ApprovePairingResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ApprovePairingResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ApprovePairingResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: ApprovePairingResponse.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'message')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ApprovePairingResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ApprovePairingResponse copyWith(
          void Function(ApprovePairingResponse) updates) =>
      super.copyWith((message) => updates(message as ApprovePairingResponse))
          as ApprovePairingResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use ApprovePairingResponse() / ApprovePairingResponse.new instead')
  static ApprovePairingResponse create() => ApprovePairingResponse._();
  static $pb.GeneratedMessage $_createMessage() => ApprovePairingResponse._();
  @$core.override
  ApprovePairingResponse createEmptyInstance() => ApprovePairingResponse._();
  @$core.pragma('dart2js:noInline')
  static ApprovePairingResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<ApprovePairingResponse>(
          ApprovePairingResponse.$_createMessage);
  static ApprovePairingResponse? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get message => $_getSZ(0);
  @$pb.TagNumber(1)
  set message($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasMessage() => $_has(0);
  @$pb.TagNumber(1)
  void clearMessage() => $_clearField(1);
}

/// Collects a pairing's approval.
class TakePairingApprovalRequest extends $pb.GeneratedMessage {
  factory TakePairingApprovalRequest({
    $core.String? pairingId,
    $core.String? takeToken,
  }) {
    final result = TakePairingApprovalRequest._();
    if (pairingId != null) result.pairingId = pairingId;
    if (takeToken != null) result.takeToken = takeToken;
    return result;
  }

  TakePairingApprovalRequest._();

  factory TakePairingApprovalRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      TakePairingApprovalRequest()..mergeFromBuffer(data, registry);
  factory TakePairingApprovalRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      TakePairingApprovalRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'TakePairingApprovalRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: TakePairingApprovalRequest.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'pairingId')
    ..aOS(2, _omitFieldNames ? '' : 'takeToken')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  TakePairingApprovalRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  TakePairingApprovalRequest copyWith(
          void Function(TakePairingApprovalRequest) updates) =>
      super.copyWith(
              (message) => updates(message as TakePairingApprovalRequest))
          as TakePairingApprovalRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use TakePairingApprovalRequest() / TakePairingApprovalRequest.new instead')
  static TakePairingApprovalRequest create() => TakePairingApprovalRequest._();
  static $pb.GeneratedMessage $_createMessage() =>
      TakePairingApprovalRequest._();
  @$core.override
  TakePairingApprovalRequest createEmptyInstance() =>
      TakePairingApprovalRequest._();
  @$core.pragma('dart2js:noInline')
  static TakePairingApprovalRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<TakePairingApprovalRequest>(
          TakePairingApprovalRequest.$_createMessage);
  static TakePairingApprovalRequest? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get pairingId => $_getSZ(0);
  @$pb.TagNumber(1)
  set pairingId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasPairingId() => $_has(0);
  @$pb.TagNumber(1)
  void clearPairingId() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.String get takeToken => $_getSZ(1);
  @$pb.TagNumber(2)
  set takeToken($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasTakeToken() => $_has(1);
  @$pb.TagNumber(2)
  void clearTakeToken() => $_clearField(2);
}

/// The approval, once a paired device has given it.
class TakePairingApprovalResponse extends $pb.GeneratedMessage {
  factory TakePairingApprovalResponse({
    $core.List<$core.int>? approval,
  }) {
    final result = TakePairingApprovalResponse._();
    if (approval != null) result.approval = approval;
    return result;
  }

  TakePairingApprovalResponse._();

  factory TakePairingApprovalResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      TakePairingApprovalResponse()..mergeFromBuffer(data, registry);
  factory TakePairingApprovalResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      TakePairingApprovalResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'TakePairingApprovalResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: TakePairingApprovalResponse.$_createMessage)
    ..a<$core.List<$core.int>>(
        1, _omitFieldNames ? '' : 'approval', $pb.PbFieldType.OY)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  TakePairingApprovalResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  TakePairingApprovalResponse copyWith(
          void Function(TakePairingApprovalResponse) updates) =>
      super.copyWith(
              (message) => updates(message as TakePairingApprovalResponse))
          as TakePairingApprovalResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use TakePairingApprovalResponse() / TakePairingApprovalResponse.new instead')
  static TakePairingApprovalResponse create() =>
      TakePairingApprovalResponse._();
  static $pb.GeneratedMessage $_createMessage() =>
      TakePairingApprovalResponse._();
  @$core.override
  TakePairingApprovalResponse createEmptyInstance() =>
      TakePairingApprovalResponse._();
  @$core.pragma('dart2js:noInline')
  static TakePairingApprovalResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<TakePairingApprovalResponse>(
          TakePairingApprovalResponse.$_createMessage);
  static TakePairingApprovalResponse? _defaultInstance;

  @$pb.TagNumber(1)
  $core.List<$core.int> get approval => $_getN(0);
  @$pb.TagNumber(1)
  set approval($core.List<$core.int> value) => $_setBytes(0, value);
  @$pb.TagNumber(1)
  $core.bool hasApproval() => $_has(0);
  @$pb.TagNumber(1)
  void clearApproval() => $_clearField(1);
}

const $core.bool _omitFieldNames =
    $core.bool.fromEnvironment('protobuf.omit_field_names');
const $core.bool _omitMessageNames =
    $core.bool.fromEnvironment('protobuf.omit_message_names');
