// This is a generated file - do not edit.
//
// Generated from raindrop/v1/members.proto.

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

import 'members.pbenum.dart';

export 'package:protobuf/protobuf.dart' show GeneratedMessageGenericExtensions;

export 'members.pbenum.dart';

/// One member of this server, as the roster shows them.
class Member extends $pb.GeneratedMessage {
  factory Member({
    $core.String? userId,
    $core.String? username,
    Presence? presence,
    $1.Timestamp? profileUpdatedAt,
  }) {
    final result = Member._();
    if (userId != null) result.userId = userId;
    if (username != null) result.username = username;
    if (presence != null) result.presence = presence;
    if (profileUpdatedAt != null) result.profileUpdatedAt = profileUpdatedAt;
    return result;
  }

  Member._();

  factory Member.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Member()..mergeFromBuffer(data, registry);
  factory Member.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Member()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'Member',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: Member.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'userId')
    ..aOS(2, _omitFieldNames ? '' : 'username')
    ..aE<Presence>(3, _omitFieldNames ? '' : 'presence',
        enumValues: Presence.values)
    ..aOM<$1.Timestamp>(4, _omitFieldNames ? '' : 'profileUpdatedAt',
        subBuilder: $1.Timestamp.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Member clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Member copyWith(void Function(Member) updates) =>
      super.copyWith((message) => updates(message as Member)) as Member;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use Member() / Member.new instead')
  static Member create() => Member._();
  static $pb.GeneratedMessage $_createMessage() => Member._();
  @$core.override
  Member createEmptyInstance() => Member._();
  @$core.pragma('dart2js:noInline')
  static Member getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<Member>(Member.$_createMessage);
  static Member? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get userId => $_getSZ(0);
  @$pb.TagNumber(1)
  set userId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasUserId() => $_has(0);
  @$pb.TagNumber(1)
  void clearUserId() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.String get username => $_getSZ(1);
  @$pb.TagNumber(2)
  set username($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasUsername() => $_has(1);
  @$pb.TagNumber(2)
  void clearUsername() => $_clearField(2);

  @$pb.TagNumber(3)
  Presence get presence => $_getN(2);
  @$pb.TagNumber(3)
  set presence(Presence value) => $_setField(3, value);
  @$pb.TagNumber(3)
  $core.bool hasPresence() => $_has(2);
  @$pb.TagNumber(3)
  void clearPresence() => $_clearField(3);

  /// When they last set their profile; absent when they have none. A client fetches it (GetProfiles)
  /// when its own copy is older.
  @$pb.TagNumber(4)
  $1.Timestamp get profileUpdatedAt => $_getN(3);
  @$pb.TagNumber(4)
  set profileUpdatedAt($1.Timestamp value) => $_setField(4, value);
  @$pb.TagNumber(4)
  $core.bool hasProfileUpdatedAt() => $_has(3);
  @$pb.TagNumber(4)
  void clearProfileUpdatedAt() => $_clearField(4);
  @$pb.TagNumber(4)
  $1.Timestamp ensureProfileUpdatedAt() => $_ensure(3);
}

/// Asks for the roster.
class ListMembersRequest extends $pb.GeneratedMessage {
  factory ListMembersRequest() => ListMembersRequest._();

  ListMembersRequest._();

  factory ListMembersRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ListMembersRequest()..mergeFromBuffer(data, registry);
  factory ListMembersRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ListMembersRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ListMembersRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: ListMembersRequest.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ListMembersRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ListMembersRequest copyWith(void Function(ListMembersRequest) updates) =>
      super.copyWith((message) => updates(message as ListMembersRequest))
          as ListMembersRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use ListMembersRequest() / ListMembersRequest.new instead')
  static ListMembersRequest create() => ListMembersRequest._();
  static $pb.GeneratedMessage $_createMessage() => ListMembersRequest._();
  @$core.override
  ListMembersRequest createEmptyInstance() => ListMembersRequest._();
  @$core.pragma('dart2js:noInline')
  static ListMembersRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<ListMembersRequest>(
          ListMembersRequest.$_createMessage);
  static ListMembersRequest? _defaultInstance;
}

/// Every active member. Members who have left are not here at all.
class ListMembersResponse extends $pb.GeneratedMessage {
  factory ListMembersResponse({
    $core.Iterable<Member>? members,
  }) {
    final result = ListMembersResponse._();
    if (members != null) result.members.addAll(members);
    return result;
  }

  ListMembersResponse._();

  factory ListMembersResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ListMembersResponse()..mergeFromBuffer(data, registry);
  factory ListMembersResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ListMembersResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ListMembersResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: ListMembersResponse.$_createMessage)
    ..pPM<Member>(1, _omitFieldNames ? '' : 'members',
        subBuilder: Member.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ListMembersResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ListMembersResponse copyWith(void Function(ListMembersResponse) updates) =>
      super.copyWith((message) => updates(message as ListMembersResponse))
          as ListMembersResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core
      .Deprecated('Use ListMembersResponse() / ListMembersResponse.new instead')
  static ListMembersResponse create() => ListMembersResponse._();
  static $pb.GeneratedMessage $_createMessage() => ListMembersResponse._();
  @$core.override
  ListMembersResponse createEmptyInstance() => ListMembersResponse._();
  @$core.pragma('dart2js:noInline')
  static ListMembersResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<ListMembersResponse>(
          ListMembersResponse.$_createMessage);
  static ListMembersResponse? _defaultInstance;

  @$pb.TagNumber(1)
  $pb.PbList<Member> get members => $_getList(0);
}

/// Removes one member.
class RemoveMemberRequest extends $pb.GeneratedMessage {
  factory RemoveMemberRequest({
    $core.String? userId,
    RemovalKind? kind,
    $1.Timestamp? until,
    $core.String? reason,
  }) {
    final result = RemoveMemberRequest._();
    if (userId != null) result.userId = userId;
    if (kind != null) result.kind = kind;
    if (until != null) result.until = until;
    if (reason != null) result.reason = reason;
    return result;
  }

  RemoveMemberRequest._();

  factory RemoveMemberRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RemoveMemberRequest()..mergeFromBuffer(data, registry);
  factory RemoveMemberRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RemoveMemberRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'RemoveMemberRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: RemoveMemberRequest.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'userId')
    ..aE<RemovalKind>(2, _omitFieldNames ? '' : 'kind',
        enumValues: RemovalKind.values)
    ..aOM<$1.Timestamp>(3, _omitFieldNames ? '' : 'until',
        subBuilder: $1.Timestamp.$_createMessage)
    ..aOS(4, _omitFieldNames ? '' : 'reason')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RemoveMemberRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RemoveMemberRequest copyWith(void Function(RemoveMemberRequest) updates) =>
      super.copyWith((message) => updates(message as RemoveMemberRequest))
          as RemoveMemberRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core
      .Deprecated('Use RemoveMemberRequest() / RemoveMemberRequest.new instead')
  static RemoveMemberRequest create() => RemoveMemberRequest._();
  static $pb.GeneratedMessage $_createMessage() => RemoveMemberRequest._();
  @$core.override
  RemoveMemberRequest createEmptyInstance() => RemoveMemberRequest._();
  @$core.pragma('dart2js:noInline')
  static RemoveMemberRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<RemoveMemberRequest>(
          RemoveMemberRequest.$_createMessage);
  static RemoveMemberRequest? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get userId => $_getSZ(0);
  @$pb.TagNumber(1)
  set userId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasUserId() => $_has(0);
  @$pb.TagNumber(1)
  void clearUserId() => $_clearField(1);

  @$pb.TagNumber(2)
  RemovalKind get kind => $_getN(1);
  @$pb.TagNumber(2)
  set kind(RemovalKind value) => $_setField(2, value);
  @$pb.TagNumber(2)
  $core.bool hasKind() => $_has(1);
  @$pb.TagNumber(2)
  void clearKind() => $_clearField(2);

  /// When a kick ends: in the future, and no further ahead than the server allows (30 days unless its
  /// owner changed it). Required for a kick; must be absent for a ban.
  @$pb.TagNumber(3)
  $1.Timestamp get until => $_getN(2);
  @$pb.TagNumber(3)
  set until($1.Timestamp value) => $_setField(3, value);
  @$pb.TagNumber(3)
  $core.bool hasUntil() => $_has(2);
  @$pb.TagNumber(3)
  void clearUntil() => $_clearField(3);
  @$pb.TagNumber(3)
  $1.Timestamp ensureUntil() => $_ensure(2);

  /// Why, for the moderators who read the ban list. Never shown to the member removed.
  @$pb.TagNumber(4)
  $core.String get reason => $_getSZ(3);
  @$pb.TagNumber(4)
  set reason($core.String value) => $_setString(3, value);
  @$pb.TagNumber(4)
  $core.bool hasReason() => $_has(3);
  @$pb.TagNumber(4)
  void clearReason() => $_clearField(4);
}

/// The removal now in force.
class RemoveMemberResponse extends $pb.GeneratedMessage {
  factory RemoveMemberResponse({
    Ban? ban,
  }) {
    final result = RemoveMemberResponse._();
    if (ban != null) result.ban = ban;
    return result;
  }

  RemoveMemberResponse._();

  factory RemoveMemberResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RemoveMemberResponse()..mergeFromBuffer(data, registry);
  factory RemoveMemberResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RemoveMemberResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'RemoveMemberResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: RemoveMemberResponse.$_createMessage)
    ..aOM<Ban>(1, _omitFieldNames ? '' : 'ban', subBuilder: Ban.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RemoveMemberResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RemoveMemberResponse copyWith(void Function(RemoveMemberResponse) updates) =>
      super.copyWith((message) => updates(message as RemoveMemberResponse))
          as RemoveMemberResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use RemoveMemberResponse() / RemoveMemberResponse.new instead')
  static RemoveMemberResponse create() => RemoveMemberResponse._();
  static $pb.GeneratedMessage $_createMessage() => RemoveMemberResponse._();
  @$core.override
  RemoveMemberResponse createEmptyInstance() => RemoveMemberResponse._();
  @$core.pragma('dart2js:noInline')
  static RemoveMemberResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<RemoveMemberResponse>(
          RemoveMemberResponse.$_createMessage);
  static RemoveMemberResponse? _defaultInstance;

  @$pb.TagNumber(1)
  Ban get ban => $_getN(0);
  @$pb.TagNumber(1)
  set ban(Ban value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasBan() => $_has(0);
  @$pb.TagNumber(1)
  void clearBan() => $_clearField(1);
  @$pb.TagNumber(1)
  Ban ensureBan() => $_ensure(0);
}

/// A kick or a ban in force.
class Ban extends $pb.GeneratedMessage {
  factory Ban({
    $core.String? userId,
    $core.String? username,
    RemovalKind? kind,
    $1.Timestamp? until,
    $core.String? reason,
    $core.String? removedBy,
    $1.Timestamp? removedAt,
  }) {
    final result = Ban._();
    if (userId != null) result.userId = userId;
    if (username != null) result.username = username;
    if (kind != null) result.kind = kind;
    if (until != null) result.until = until;
    if (reason != null) result.reason = reason;
    if (removedBy != null) result.removedBy = removedBy;
    if (removedAt != null) result.removedAt = removedAt;
    return result;
  }

  Ban._();

  factory Ban.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Ban()..mergeFromBuffer(data, registry);
  factory Ban.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Ban()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'Ban',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: Ban.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'userId')
    ..aOS(2, _omitFieldNames ? '' : 'username')
    ..aE<RemovalKind>(3, _omitFieldNames ? '' : 'kind',
        enumValues: RemovalKind.values)
    ..aOM<$1.Timestamp>(4, _omitFieldNames ? '' : 'until',
        subBuilder: $1.Timestamp.$_createMessage)
    ..aOS(5, _omitFieldNames ? '' : 'reason')
    ..aOS(6, _omitFieldNames ? '' : 'removedBy')
    ..aOM<$1.Timestamp>(7, _omitFieldNames ? '' : 'removedAt',
        subBuilder: $1.Timestamp.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Ban clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Ban copyWith(void Function(Ban) updates) =>
      super.copyWith((message) => updates(message as Ban)) as Ban;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use Ban() / Ban.new instead')
  static Ban create() => Ban._();
  static $pb.GeneratedMessage $_createMessage() => Ban._();
  @$core.override
  Ban createEmptyInstance() => Ban._();
  @$core.pragma('dart2js:noInline')
  static Ban getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<Ban>(Ban.$_createMessage);
  static Ban? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get userId => $_getSZ(0);
  @$pb.TagNumber(1)
  set userId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasUserId() => $_has(0);
  @$pb.TagNumber(1)
  void clearUserId() => $_clearField(1);

  /// Their username, when the account still has one.
  @$pb.TagNumber(2)
  $core.String get username => $_getSZ(1);
  @$pb.TagNumber(2)
  set username($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasUsername() => $_has(1);
  @$pb.TagNumber(2)
  void clearUsername() => $_clearField(2);

  @$pb.TagNumber(3)
  RemovalKind get kind => $_getN(2);
  @$pb.TagNumber(3)
  set kind(RemovalKind value) => $_setField(3, value);
  @$pb.TagNumber(3)
  $core.bool hasKind() => $_has(2);
  @$pb.TagNumber(3)
  void clearKind() => $_clearField(3);

  /// When it ends; absent for a ban.
  @$pb.TagNumber(4)
  $1.Timestamp get until => $_getN(3);
  @$pb.TagNumber(4)
  set until($1.Timestamp value) => $_setField(4, value);
  @$pb.TagNumber(4)
  $core.bool hasUntil() => $_has(3);
  @$pb.TagNumber(4)
  void clearUntil() => $_clearField(4);
  @$pb.TagNumber(4)
  $1.Timestamp ensureUntil() => $_ensure(3);

  @$pb.TagNumber(5)
  $core.String get reason => $_getSZ(4);
  @$pb.TagNumber(5)
  set reason($core.String value) => $_setString(4, value);
  @$pb.TagNumber(5)
  $core.bool hasReason() => $_has(4);
  @$pb.TagNumber(5)
  void clearReason() => $_clearField(5);

  /// Who removed them; absent when it was the server's owner, from the console or the dashboard.
  @$pb.TagNumber(6)
  $core.String get removedBy => $_getSZ(5);
  @$pb.TagNumber(6)
  set removedBy($core.String value) => $_setString(5, value);
  @$pb.TagNumber(6)
  $core.bool hasRemovedBy() => $_has(5);
  @$pb.TagNumber(6)
  void clearRemovedBy() => $_clearField(6);

  @$pb.TagNumber(7)
  $1.Timestamp get removedAt => $_getN(6);
  @$pb.TagNumber(7)
  set removedAt($1.Timestamp value) => $_setField(7, value);
  @$pb.TagNumber(7)
  $core.bool hasRemovedAt() => $_has(6);
  @$pb.TagNumber(7)
  void clearRemovedAt() => $_clearField(7);
  @$pb.TagNumber(7)
  $1.Timestamp ensureRemovedAt() => $_ensure(6);
}

/// Lifts one member's kick or ban.
class UnbanMemberRequest extends $pb.GeneratedMessage {
  factory UnbanMemberRequest({
    $core.String? userId,
  }) {
    final result = UnbanMemberRequest._();
    if (userId != null) result.userId = userId;
    return result;
  }

  UnbanMemberRequest._();

  factory UnbanMemberRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      UnbanMemberRequest()..mergeFromBuffer(data, registry);
  factory UnbanMemberRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      UnbanMemberRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'UnbanMemberRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: UnbanMemberRequest.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'userId')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  UnbanMemberRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  UnbanMemberRequest copyWith(void Function(UnbanMemberRequest) updates) =>
      super.copyWith((message) => updates(message as UnbanMemberRequest))
          as UnbanMemberRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use UnbanMemberRequest() / UnbanMemberRequest.new instead')
  static UnbanMemberRequest create() => UnbanMemberRequest._();
  static $pb.GeneratedMessage $_createMessage() => UnbanMemberRequest._();
  @$core.override
  UnbanMemberRequest createEmptyInstance() => UnbanMemberRequest._();
  @$core.pragma('dart2js:noInline')
  static UnbanMemberRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<UnbanMemberRequest>(
          UnbanMemberRequest.$_createMessage);
  static UnbanMemberRequest? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get userId => $_getSZ(0);
  @$pb.TagNumber(1)
  set userId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasUserId() => $_has(0);
  @$pb.TagNumber(1)
  void clearUserId() => $_clearField(1);
}

/// changed is false when there was nothing to lift.
class UnbanMemberResponse extends $pb.GeneratedMessage {
  factory UnbanMemberResponse({
    $core.bool? changed,
  }) {
    final result = UnbanMemberResponse._();
    if (changed != null) result.changed = changed;
    return result;
  }

  UnbanMemberResponse._();

  factory UnbanMemberResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      UnbanMemberResponse()..mergeFromBuffer(data, registry);
  factory UnbanMemberResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      UnbanMemberResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'UnbanMemberResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: UnbanMemberResponse.$_createMessage)
    ..aOB(1, _omitFieldNames ? '' : 'changed')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  UnbanMemberResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  UnbanMemberResponse copyWith(void Function(UnbanMemberResponse) updates) =>
      super.copyWith((message) => updates(message as UnbanMemberResponse))
          as UnbanMemberResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core
      .Deprecated('Use UnbanMemberResponse() / UnbanMemberResponse.new instead')
  static UnbanMemberResponse create() => UnbanMemberResponse._();
  static $pb.GeneratedMessage $_createMessage() => UnbanMemberResponse._();
  @$core.override
  UnbanMemberResponse createEmptyInstance() => UnbanMemberResponse._();
  @$core.pragma('dart2js:noInline')
  static UnbanMemberResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<UnbanMemberResponse>(
          UnbanMemberResponse.$_createMessage);
  static UnbanMemberResponse? _defaultInstance;

  @$pb.TagNumber(1)
  $core.bool get changed => $_getBF(0);
  @$pb.TagNumber(1)
  set changed($core.bool value) => $_setBool(0, value);
  @$pb.TagNumber(1)
  $core.bool hasChanged() => $_has(0);
  @$pb.TagNumber(1)
  void clearChanged() => $_clearField(1);
}

/// Asks for the ban list.
class ListBansRequest extends $pb.GeneratedMessage {
  factory ListBansRequest() => ListBansRequest._();

  ListBansRequest._();

  factory ListBansRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ListBansRequest()..mergeFromBuffer(data, registry);
  factory ListBansRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ListBansRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ListBansRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: ListBansRequest.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ListBansRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ListBansRequest copyWith(void Function(ListBansRequest) updates) =>
      super.copyWith((message) => updates(message as ListBansRequest))
          as ListBansRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use ListBansRequest() / ListBansRequest.new instead')
  static ListBansRequest create() => ListBansRequest._();
  static $pb.GeneratedMessage $_createMessage() => ListBansRequest._();
  @$core.override
  ListBansRequest createEmptyInstance() => ListBansRequest._();
  @$core.pragma('dart2js:noInline')
  static ListBansRequest getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<ListBansRequest>(
          ListBansRequest.$_createMessage);
  static ListBansRequest? _defaultInstance;
}

/// Every kick and ban in force, newest first.
class ListBansResponse extends $pb.GeneratedMessage {
  factory ListBansResponse({
    $core.Iterable<Ban>? bans,
  }) {
    final result = ListBansResponse._();
    if (bans != null) result.bans.addAll(bans);
    return result;
  }

  ListBansResponse._();

  factory ListBansResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ListBansResponse()..mergeFromBuffer(data, registry);
  factory ListBansResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ListBansResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ListBansResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: ListBansResponse.$_createMessage)
    ..pPM<Ban>(1, _omitFieldNames ? '' : 'bans',
        subBuilder: Ban.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ListBansResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ListBansResponse copyWith(void Function(ListBansResponse) updates) =>
      super.copyWith((message) => updates(message as ListBansResponse))
          as ListBansResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use ListBansResponse() / ListBansResponse.new instead')
  static ListBansResponse create() => ListBansResponse._();
  static $pb.GeneratedMessage $_createMessage() => ListBansResponse._();
  @$core.override
  ListBansResponse createEmptyInstance() => ListBansResponse._();
  @$core.pragma('dart2js:noInline')
  static ListBansResponse getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<ListBansResponse>(
          ListBansResponse.$_createMessage);
  static ListBansResponse? _defaultInstance;

  @$pb.TagNumber(1)
  $pb.PbList<Ban> get bans => $_getList(0);
}

/// An invite, as the server describes it. The code itself is not here: only its creator ever saw it.
class Invite extends $pb.GeneratedMessage {
  factory Invite({
    $core.String? inviteId,
    $core.String? createdBy,
    $1.Timestamp? createdAt,
    $1.Timestamp? expiresAt,
    $core.int? maxUses,
    $core.int? uses,
  }) {
    final result = Invite._();
    if (inviteId != null) result.inviteId = inviteId;
    if (createdBy != null) result.createdBy = createdBy;
    if (createdAt != null) result.createdAt = createdAt;
    if (expiresAt != null) result.expiresAt = expiresAt;
    if (maxUses != null) result.maxUses = maxUses;
    if (uses != null) result.uses = uses;
    return result;
  }

  Invite._();

  factory Invite.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Invite()..mergeFromBuffer(data, registry);
  factory Invite.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Invite()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'Invite',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: Invite.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'inviteId')
    ..aOS(2, _omitFieldNames ? '' : 'createdBy')
    ..aOM<$1.Timestamp>(3, _omitFieldNames ? '' : 'createdAt',
        subBuilder: $1.Timestamp.$_createMessage)
    ..aOM<$1.Timestamp>(4, _omitFieldNames ? '' : 'expiresAt',
        subBuilder: $1.Timestamp.$_createMessage)
    ..aI(5, _omitFieldNames ? '' : 'maxUses')
    ..aI(6, _omitFieldNames ? '' : 'uses')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Invite clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Invite copyWith(void Function(Invite) updates) =>
      super.copyWith((message) => updates(message as Invite)) as Invite;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use Invite() / Invite.new instead')
  static Invite create() => Invite._();
  static $pb.GeneratedMessage $_createMessage() => Invite._();
  @$core.override
  Invite createEmptyInstance() => Invite._();
  @$core.pragma('dart2js:noInline')
  static Invite getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<Invite>(Invite.$_createMessage);
  static Invite? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get inviteId => $_getSZ(0);
  @$pb.TagNumber(1)
  set inviteId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasInviteId() => $_has(0);
  @$pb.TagNumber(1)
  void clearInviteId() => $_clearField(1);

  /// Who made it; absent when it was the server's owner, from the console or the dashboard.
  @$pb.TagNumber(2)
  $core.String get createdBy => $_getSZ(1);
  @$pb.TagNumber(2)
  set createdBy($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasCreatedBy() => $_has(1);
  @$pb.TagNumber(2)
  void clearCreatedBy() => $_clearField(2);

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

  /// Absent: it does not expire.
  @$pb.TagNumber(4)
  $1.Timestamp get expiresAt => $_getN(3);
  @$pb.TagNumber(4)
  set expiresAt($1.Timestamp value) => $_setField(4, value);
  @$pb.TagNumber(4)
  $core.bool hasExpiresAt() => $_has(3);
  @$pb.TagNumber(4)
  void clearExpiresAt() => $_clearField(4);
  @$pb.TagNumber(4)
  $1.Timestamp ensureExpiresAt() => $_ensure(3);

  /// Absent: any number of people may join with it.
  @$pb.TagNumber(5)
  $core.int get maxUses => $_getIZ(4);
  @$pb.TagNumber(5)
  set maxUses($core.int value) => $_setSignedInt32(4, value);
  @$pb.TagNumber(5)
  $core.bool hasMaxUses() => $_has(4);
  @$pb.TagNumber(5)
  void clearMaxUses() => $_clearField(5);

  /// How many have joined with it so far.
  @$pb.TagNumber(6)
  $core.int get uses => $_getIZ(5);
  @$pb.TagNumber(6)
  set uses($core.int value) => $_setSignedInt32(5, value);
  @$pb.TagNumber(6)
  $core.bool hasUses() => $_has(5);
  @$pb.TagNumber(6)
  void clearUses() => $_clearField(6);
}

/// Makes an invite.
class CreateInviteRequest extends $pb.GeneratedMessage {
  factory CreateInviteRequest({
    $core.int? maxUses,
    $1.Timestamp? expiresAt,
  }) {
    final result = CreateInviteRequest._();
    if (maxUses != null) result.maxUses = maxUses;
    if (expiresAt != null) result.expiresAt = expiresAt;
    return result;
  }

  CreateInviteRequest._();

  factory CreateInviteRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      CreateInviteRequest()..mergeFromBuffer(data, registry);
  factory CreateInviteRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      CreateInviteRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'CreateInviteRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: CreateInviteRequest.$_createMessage)
    ..aI(1, _omitFieldNames ? '' : 'maxUses')
    ..aOM<$1.Timestamp>(2, _omitFieldNames ? '' : 'expiresAt',
        subBuilder: $1.Timestamp.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  CreateInviteRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  CreateInviteRequest copyWith(void Function(CreateInviteRequest) updates) =>
      super.copyWith((message) => updates(message as CreateInviteRequest))
          as CreateInviteRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core
      .Deprecated('Use CreateInviteRequest() / CreateInviteRequest.new instead')
  static CreateInviteRequest create() => CreateInviteRequest._();
  static $pb.GeneratedMessage $_createMessage() => CreateInviteRequest._();
  @$core.override
  CreateInviteRequest createEmptyInstance() => CreateInviteRequest._();
  @$core.pragma('dart2js:noInline')
  static CreateInviteRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<CreateInviteRequest>(
          CreateInviteRequest.$_createMessage);
  static CreateInviteRequest? _defaultInstance;

  /// At least 1. Absent: no limit.
  @$pb.TagNumber(1)
  $core.int get maxUses => $_getIZ(0);
  @$pb.TagNumber(1)
  set maxUses($core.int value) => $_setSignedInt32(0, value);
  @$pb.TagNumber(1)
  $core.bool hasMaxUses() => $_has(0);
  @$pb.TagNumber(1)
  void clearMaxUses() => $_clearField(1);

  /// In the future. Absent: it never expires.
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

/// The code — shown to the caller now and never again — and the invite it opens.
class CreateInviteResponse extends $pb.GeneratedMessage {
  factory CreateInviteResponse({
    $core.String? code,
    Invite? invite,
  }) {
    final result = CreateInviteResponse._();
    if (code != null) result.code = code;
    if (invite != null) result.invite = invite;
    return result;
  }

  CreateInviteResponse._();

  factory CreateInviteResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      CreateInviteResponse()..mergeFromBuffer(data, registry);
  factory CreateInviteResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      CreateInviteResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'CreateInviteResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: CreateInviteResponse.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'code')
    ..aOM<Invite>(2, _omitFieldNames ? '' : 'invite',
        subBuilder: Invite.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  CreateInviteResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  CreateInviteResponse copyWith(void Function(CreateInviteResponse) updates) =>
      super.copyWith((message) => updates(message as CreateInviteResponse))
          as CreateInviteResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use CreateInviteResponse() / CreateInviteResponse.new instead')
  static CreateInviteResponse create() => CreateInviteResponse._();
  static $pb.GeneratedMessage $_createMessage() => CreateInviteResponse._();
  @$core.override
  CreateInviteResponse createEmptyInstance() => CreateInviteResponse._();
  @$core.pragma('dart2js:noInline')
  static CreateInviteResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<CreateInviteResponse>(
          CreateInviteResponse.$_createMessage);
  static CreateInviteResponse? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get code => $_getSZ(0);
  @$pb.TagNumber(1)
  set code($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasCode() => $_has(0);
  @$pb.TagNumber(1)
  void clearCode() => $_clearField(1);

  @$pb.TagNumber(2)
  Invite get invite => $_getN(1);
  @$pb.TagNumber(2)
  set invite(Invite value) => $_setField(2, value);
  @$pb.TagNumber(2)
  $core.bool hasInvite() => $_has(1);
  @$pb.TagNumber(2)
  void clearInvite() => $_clearField(2);
  @$pb.TagNumber(2)
  Invite ensureInvite() => $_ensure(1);
}

/// Asks for the invites that can still be used.
class ListInvitesRequest extends $pb.GeneratedMessage {
  factory ListInvitesRequest() => ListInvitesRequest._();

  ListInvitesRequest._();

  factory ListInvitesRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ListInvitesRequest()..mergeFromBuffer(data, registry);
  factory ListInvitesRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ListInvitesRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ListInvitesRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: ListInvitesRequest.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ListInvitesRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ListInvitesRequest copyWith(void Function(ListInvitesRequest) updates) =>
      super.copyWith((message) => updates(message as ListInvitesRequest))
          as ListInvitesRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use ListInvitesRequest() / ListInvitesRequest.new instead')
  static ListInvitesRequest create() => ListInvitesRequest._();
  static $pb.GeneratedMessage $_createMessage() => ListInvitesRequest._();
  @$core.override
  ListInvitesRequest createEmptyInstance() => ListInvitesRequest._();
  @$core.pragma('dart2js:noInline')
  static ListInvitesRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<ListInvitesRequest>(
          ListInvitesRequest.$_createMessage);
  static ListInvitesRequest? _defaultInstance;
}

/// Newest first.
class ListInvitesResponse extends $pb.GeneratedMessage {
  factory ListInvitesResponse({
    $core.Iterable<Invite>? invites,
  }) {
    final result = ListInvitesResponse._();
    if (invites != null) result.invites.addAll(invites);
    return result;
  }

  ListInvitesResponse._();

  factory ListInvitesResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ListInvitesResponse()..mergeFromBuffer(data, registry);
  factory ListInvitesResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ListInvitesResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ListInvitesResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: ListInvitesResponse.$_createMessage)
    ..pPM<Invite>(1, _omitFieldNames ? '' : 'invites',
        subBuilder: Invite.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ListInvitesResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ListInvitesResponse copyWith(void Function(ListInvitesResponse) updates) =>
      super.copyWith((message) => updates(message as ListInvitesResponse))
          as ListInvitesResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core
      .Deprecated('Use ListInvitesResponse() / ListInvitesResponse.new instead')
  static ListInvitesResponse create() => ListInvitesResponse._();
  static $pb.GeneratedMessage $_createMessage() => ListInvitesResponse._();
  @$core.override
  ListInvitesResponse createEmptyInstance() => ListInvitesResponse._();
  @$core.pragma('dart2js:noInline')
  static ListInvitesResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<ListInvitesResponse>(
          ListInvitesResponse.$_createMessage);
  static ListInvitesResponse? _defaultInstance;

  @$pb.TagNumber(1)
  $pb.PbList<Invite> get invites => $_getList(0);
}

/// Withdraws one invite.
class RevokeInviteRequest extends $pb.GeneratedMessage {
  factory RevokeInviteRequest({
    $core.String? inviteId,
  }) {
    final result = RevokeInviteRequest._();
    if (inviteId != null) result.inviteId = inviteId;
    return result;
  }

  RevokeInviteRequest._();

  factory RevokeInviteRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RevokeInviteRequest()..mergeFromBuffer(data, registry);
  factory RevokeInviteRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RevokeInviteRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'RevokeInviteRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: RevokeInviteRequest.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'inviteId')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RevokeInviteRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RevokeInviteRequest copyWith(void Function(RevokeInviteRequest) updates) =>
      super.copyWith((message) => updates(message as RevokeInviteRequest))
          as RevokeInviteRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core
      .Deprecated('Use RevokeInviteRequest() / RevokeInviteRequest.new instead')
  static RevokeInviteRequest create() => RevokeInviteRequest._();
  static $pb.GeneratedMessage $_createMessage() => RevokeInviteRequest._();
  @$core.override
  RevokeInviteRequest createEmptyInstance() => RevokeInviteRequest._();
  @$core.pragma('dart2js:noInline')
  static RevokeInviteRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<RevokeInviteRequest>(
          RevokeInviteRequest.$_createMessage);
  static RevokeInviteRequest? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get inviteId => $_getSZ(0);
  @$pb.TagNumber(1)
  set inviteId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasInviteId() => $_has(0);
  @$pb.TagNumber(1)
  void clearInviteId() => $_clearField(1);
}

/// changed is false when it was already revoked, used up or expired.
class RevokeInviteResponse extends $pb.GeneratedMessage {
  factory RevokeInviteResponse({
    $core.bool? changed,
  }) {
    final result = RevokeInviteResponse._();
    if (changed != null) result.changed = changed;
    return result;
  }

  RevokeInviteResponse._();

  factory RevokeInviteResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RevokeInviteResponse()..mergeFromBuffer(data, registry);
  factory RevokeInviteResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RevokeInviteResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'RevokeInviteResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: RevokeInviteResponse.$_createMessage)
    ..aOB(1, _omitFieldNames ? '' : 'changed')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RevokeInviteResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RevokeInviteResponse copyWith(void Function(RevokeInviteResponse) updates) =>
      super.copyWith((message) => updates(message as RevokeInviteResponse))
          as RevokeInviteResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use RevokeInviteResponse() / RevokeInviteResponse.new instead')
  static RevokeInviteResponse create() => RevokeInviteResponse._();
  static $pb.GeneratedMessage $_createMessage() => RevokeInviteResponse._();
  @$core.override
  RevokeInviteResponse createEmptyInstance() => RevokeInviteResponse._();
  @$core.pragma('dart2js:noInline')
  static RevokeInviteResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<RevokeInviteResponse>(
          RevokeInviteResponse.$_createMessage);
  static RevokeInviteResponse? _defaultInstance;

  @$pb.TagNumber(1)
  $core.bool get changed => $_getBF(0);
  @$pb.TagNumber(1)
  set changed($core.bool value) => $_setBool(0, value);
  @$pb.TagNumber(1)
  $core.bool hasChanged() => $_has(0);
  @$pb.TagNumber(1)
  void clearChanged() => $_clearField(1);
}

/// Sets or removes the caller's profile.
class SetProfileRequest extends $pb.GeneratedMessage {
  factory SetProfileRequest({
    $core.List<$core.int>? sealedProfile,
  }) {
    final result = SetProfileRequest._();
    if (sealedProfile != null) result.sealedProfile = sealedProfile;
    return result;
  }

  SetProfileRequest._();

  factory SetProfileRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SetProfileRequest()..mergeFromBuffer(data, registry);
  factory SetProfileRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SetProfileRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SetProfileRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: SetProfileRequest.$_createMessage)
    ..a<$core.List<$core.int>>(
        1, _omitFieldNames ? '' : 'sealedProfile', $pb.PbFieldType.OY)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SetProfileRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SetProfileRequest copyWith(void Function(SetProfileRequest) updates) =>
      super.copyWith((message) => updates(message as SetProfileRequest))
          as SetProfileRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use SetProfileRequest() / SetProfileRequest.new instead')
  static SetProfileRequest create() => SetProfileRequest._();
  static $pb.GeneratedMessage $_createMessage() => SetProfileRequest._();
  @$core.override
  SetProfileRequest createEmptyInstance() => SetProfileRequest._();
  @$core.pragma('dart2js:noInline')
  static SetProfileRequest getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<SetProfileRequest>(
          SetProfileRequest.$_createMessage);
  static SetProfileRequest? _defaultInstance;

  /// The profile, sealed under the caller's profile key (RaindropCrypto's "RDPF" blob): at most 64 KiB.
  /// Empty removes it.
  @$pb.TagNumber(1)
  $core.List<$core.int> get sealedProfile => $_getN(0);
  @$pb.TagNumber(1)
  set sealedProfile($core.List<$core.int> value) => $_setBytes(0, value);
  @$pb.TagNumber(1)
  $core.bool hasSealedProfile() => $_has(0);
  @$pb.TagNumber(1)
  void clearSealedProfile() => $_clearField(1);
}

/// When it was stored; absent when it was removed.
class SetProfileResponse extends $pb.GeneratedMessage {
  factory SetProfileResponse({
    $1.Timestamp? updatedAt,
  }) {
    final result = SetProfileResponse._();
    if (updatedAt != null) result.updatedAt = updatedAt;
    return result;
  }

  SetProfileResponse._();

  factory SetProfileResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SetProfileResponse()..mergeFromBuffer(data, registry);
  factory SetProfileResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SetProfileResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SetProfileResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: SetProfileResponse.$_createMessage)
    ..aOM<$1.Timestamp>(1, _omitFieldNames ? '' : 'updatedAt',
        subBuilder: $1.Timestamp.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SetProfileResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SetProfileResponse copyWith(void Function(SetProfileResponse) updates) =>
      super.copyWith((message) => updates(message as SetProfileResponse))
          as SetProfileResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use SetProfileResponse() / SetProfileResponse.new instead')
  static SetProfileResponse create() => SetProfileResponse._();
  static $pb.GeneratedMessage $_createMessage() => SetProfileResponse._();
  @$core.override
  SetProfileResponse createEmptyInstance() => SetProfileResponse._();
  @$core.pragma('dart2js:noInline')
  static SetProfileResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<SetProfileResponse>(
          SetProfileResponse.$_createMessage);
  static SetProfileResponse? _defaultInstance;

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

/// Asks for some members' profiles.
class GetProfilesRequest extends $pb.GeneratedMessage {
  factory GetProfilesRequest({
    $core.Iterable<$core.String>? userIds,
  }) {
    final result = GetProfilesRequest._();
    if (userIds != null) result.userIds.addAll(userIds);
    return result;
  }

  GetProfilesRequest._();

  factory GetProfilesRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GetProfilesRequest()..mergeFromBuffer(data, registry);
  factory GetProfilesRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GetProfilesRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'GetProfilesRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: GetProfilesRequest.$_createMessage)
    ..pPS(1, _omitFieldNames ? '' : 'userIds')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GetProfilesRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GetProfilesRequest copyWith(void Function(GetProfilesRequest) updates) =>
      super.copyWith((message) => updates(message as GetProfilesRequest))
          as GetProfilesRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use GetProfilesRequest() / GetProfilesRequest.new instead')
  static GetProfilesRequest create() => GetProfilesRequest._();
  static $pb.GeneratedMessage $_createMessage() => GetProfilesRequest._();
  @$core.override
  GetProfilesRequest createEmptyInstance() => GetProfilesRequest._();
  @$core.pragma('dart2js:noInline')
  static GetProfilesRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<GetProfilesRequest>(
          GetProfilesRequest.$_createMessage);
  static GetProfilesRequest? _defaultInstance;

  /// At most 12, so the answer stays within one gRPC message.
  @$pb.TagNumber(1)
  $pb.PbList<$core.String> get userIds => $_getList(0);
}

/// The profiles asked for that exist. A member without one, or who is not a member, is not here.
class GetProfilesResponse extends $pb.GeneratedMessage {
  factory GetProfilesResponse({
    $core.Iterable<MemberProfile>? profiles,
  }) {
    final result = GetProfilesResponse._();
    if (profiles != null) result.profiles.addAll(profiles);
    return result;
  }

  GetProfilesResponse._();

  factory GetProfilesResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GetProfilesResponse()..mergeFromBuffer(data, registry);
  factory GetProfilesResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GetProfilesResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'GetProfilesResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: GetProfilesResponse.$_createMessage)
    ..pPM<MemberProfile>(1, _omitFieldNames ? '' : 'profiles',
        subBuilder: MemberProfile.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GetProfilesResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GetProfilesResponse copyWith(void Function(GetProfilesResponse) updates) =>
      super.copyWith((message) => updates(message as GetProfilesResponse))
          as GetProfilesResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core
      .Deprecated('Use GetProfilesResponse() / GetProfilesResponse.new instead')
  static GetProfilesResponse create() => GetProfilesResponse._();
  static $pb.GeneratedMessage $_createMessage() => GetProfilesResponse._();
  @$core.override
  GetProfilesResponse createEmptyInstance() => GetProfilesResponse._();
  @$core.pragma('dart2js:noInline')
  static GetProfilesResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<GetProfilesResponse>(
          GetProfilesResponse.$_createMessage);
  static GetProfilesResponse? _defaultInstance;

  @$pb.TagNumber(1)
  $pb.PbList<MemberProfile> get profiles => $_getList(0);
}

/// One member's sealed profile.
class MemberProfile extends $pb.GeneratedMessage {
  factory MemberProfile({
    $core.String? userId,
    $core.List<$core.int>? sealedProfile,
    $1.Timestamp? updatedAt,
  }) {
    final result = MemberProfile._();
    if (userId != null) result.userId = userId;
    if (sealedProfile != null) result.sealedProfile = sealedProfile;
    if (updatedAt != null) result.updatedAt = updatedAt;
    return result;
  }

  MemberProfile._();

  factory MemberProfile.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      MemberProfile()..mergeFromBuffer(data, registry);
  factory MemberProfile.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      MemberProfile()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'MemberProfile',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: MemberProfile.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'userId')
    ..a<$core.List<$core.int>>(
        2, _omitFieldNames ? '' : 'sealedProfile', $pb.PbFieldType.OY)
    ..aOM<$1.Timestamp>(3, _omitFieldNames ? '' : 'updatedAt',
        subBuilder: $1.Timestamp.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  MemberProfile clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  MemberProfile copyWith(void Function(MemberProfile) updates) =>
      super.copyWith((message) => updates(message as MemberProfile))
          as MemberProfile;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use MemberProfile() / MemberProfile.new instead')
  static MemberProfile create() => MemberProfile._();
  static $pb.GeneratedMessage $_createMessage() => MemberProfile._();
  @$core.override
  MemberProfile createEmptyInstance() => MemberProfile._();
  @$core.pragma('dart2js:noInline')
  static MemberProfile getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<MemberProfile>(
          MemberProfile.$_createMessage);
  static MemberProfile? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get userId => $_getSZ(0);
  @$pb.TagNumber(1)
  set userId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasUserId() => $_has(0);
  @$pb.TagNumber(1)
  void clearUserId() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.List<$core.int> get sealedProfile => $_getN(1);
  @$pb.TagNumber(2)
  set sealedProfile($core.List<$core.int> value) => $_setBytes(1, value);
  @$pb.TagNumber(2)
  $core.bool hasSealedProfile() => $_has(1);
  @$pb.TagNumber(2)
  void clearSealedProfile() => $_clearField(2);

  @$pb.TagNumber(3)
  $1.Timestamp get updatedAt => $_getN(2);
  @$pb.TagNumber(3)
  set updatedAt($1.Timestamp value) => $_setField(3, value);
  @$pb.TagNumber(3)
  $core.bool hasUpdatedAt() => $_has(2);
  @$pb.TagNumber(3)
  void clearUpdatedAt() => $_clearField(3);
  @$pb.TagNumber(3)
  $1.Timestamp ensureUpdatedAt() => $_ensure(2);
}

const $core.bool _omitFieldNames =
    $core.bool.fromEnvironment('protobuf.omit_field_names');
const $core.bool _omitMessageNames =
    $core.bool.fromEnvironment('protobuf.omit_message_names');
