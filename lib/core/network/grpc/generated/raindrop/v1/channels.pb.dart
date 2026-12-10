// This is a generated file - do not edit.
//
// Generated from raindrop/v1/channels.proto.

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

export 'package:protobuf/protobuf.dart' show GeneratedMessageGenericExtensions;

/// A channel as the caller sees it.
class Channel extends $pb.GeneratedMessage {
  factory Channel({
    $core.String? channelId,
    $core.String? type,
    $core.String? name,
    $core.String? createdBy,
    $1.Timestamp? createdAt,
    $core.Iterable<$core.String>? yourPermissions,
    $core.int? position,
    $core.String? categoryId,
    $core.String? topic,
    $core.Iterable<$core.String>? participantIds,
    $core.int? disappearAfterSeconds,
  }) {
    final result = Channel._();
    if (channelId != null) result.channelId = channelId;
    if (type != null) result.type = type;
    if (name != null) result.name = name;
    if (createdBy != null) result.createdBy = createdBy;
    if (createdAt != null) result.createdAt = createdAt;
    if (yourPermissions != null) result.yourPermissions.addAll(yourPermissions);
    if (position != null) result.position = position;
    if (categoryId != null) result.categoryId = categoryId;
    if (topic != null) result.topic = topic;
    if (participantIds != null) result.participantIds.addAll(participantIds);
    if (disappearAfterSeconds != null)
      result.disappearAfterSeconds = disappearAfterSeconds;
    return result;
  }

  Channel._();

  factory Channel.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Channel()..mergeFromBuffer(data, registry);
  factory Channel.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Channel()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'Channel',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: Channel.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'channelId')
    ..aOS(2, _omitFieldNames ? '' : 'type')
    ..aOS(3, _omitFieldNames ? '' : 'name')
    ..aOS(4, _omitFieldNames ? '' : 'createdBy')
    ..aOM<$1.Timestamp>(5, _omitFieldNames ? '' : 'createdAt',
        subBuilder: $1.Timestamp.$_createMessage)
    ..pPS(6, _omitFieldNames ? '' : 'yourPermissions')
    ..aI(7, _omitFieldNames ? '' : 'position')
    ..aOS(8, _omitFieldNames ? '' : 'categoryId')
    ..aOS(9, _omitFieldNames ? '' : 'topic')
    ..pPS(10, _omitFieldNames ? '' : 'participantIds')
    ..aI(11, _omitFieldNames ? '' : 'disappearAfterSeconds',
        fieldType: $pb.PbFieldType.OU3)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Channel clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Channel copyWith(void Function(Channel) updates) =>
      super.copyWith((message) => updates(message as Channel)) as Channel;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use Channel() / Channel.new instead')
  static Channel create() => Channel._();
  static $pb.GeneratedMessage $_createMessage() => Channel._();
  @$core.override
  Channel createEmptyInstance() => Channel._();
  @$core.pragma('dart2js:noInline')
  static Channel getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<Channel>(Channel.$_createMessage);
  static Channel? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get channelId => $_getSZ(0);
  @$pb.TagNumber(1)
  set channelId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasChannelId() => $_has(0);
  @$pb.TagNumber(1)
  void clearChannelId() => $_clearField(1);

  /// "text", "voice" or "direct" (a text channel between two members; see participant_ids). An open set: a
  /// server may host types a client does not know, which it hides.
  @$pb.TagNumber(2)
  $core.String get type => $_getSZ(1);
  @$pb.TagNumber(2)
  set type($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasType() => $_has(1);
  @$pb.TagNumber(2)
  void clearType() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.String get name => $_getSZ(2);
  @$pb.TagNumber(3)
  set name($core.String value) => $_setString(2, value);
  @$pb.TagNumber(3)
  $core.bool hasName() => $_has(2);
  @$pb.TagNumber(3)
  void clearName() => $_clearField(3);

  @$pb.TagNumber(4)
  $core.String get createdBy => $_getSZ(3);
  @$pb.TagNumber(4)
  set createdBy($core.String value) => $_setString(3, value);
  @$pb.TagNumber(4)
  $core.bool hasCreatedBy() => $_has(3);
  @$pb.TagNumber(4)
  void clearCreatedBy() => $_clearField(4);

  @$pb.TagNumber(5)
  $1.Timestamp get createdAt => $_getN(4);
  @$pb.TagNumber(5)
  set createdAt($1.Timestamp value) => $_setField(5, value);
  @$pb.TagNumber(5)
  $core.bool hasCreatedAt() => $_has(4);
  @$pb.TagNumber(5)
  void clearCreatedAt() => $_clearField(5);
  @$pb.TagNumber(5)
  $1.Timestamp ensureCreatedAt() => $_ensure(4);

  /// What the calling member may do here, as permission names.
  @$pb.TagNumber(6)
  $pb.PbList<$core.String> get yourPermissions => $_getList(5);

  /// Its place among the channels of its category (or of those in none), lowest first; channels in the
  /// same place go by name.
  @$pb.TagNumber(7)
  $core.int get position => $_getIZ(6);
  @$pb.TagNumber(7)
  set position($core.int value) => $_setSignedInt32(6, value);
  @$pb.TagNumber(7)
  $core.bool hasPosition() => $_has(6);
  @$pb.TagNumber(7)
  void clearPosition() => $_clearField(7);

  /// The category it is in; absent for none.
  @$pb.TagNumber(8)
  $core.String get categoryId => $_getSZ(7);
  @$pb.TagNumber(8)
  set categoryId($core.String value) => $_setString(7, value);
  @$pb.TagNumber(8)
  $core.bool hasCategoryId() => $_has(7);
  @$pb.TagNumber(8)
  void clearCategoryId() => $_clearField(8);

  /// What it is about, as its managers wrote it; absent for none. Like the name, the server can read it.
  @$pb.TagNumber(9)
  $core.String get topic => $_getSZ(8);
  @$pb.TagNumber(9)
  set topic($core.String value) => $_setString(8, value);
  @$pb.TagNumber(9)
  $core.bool hasTopic() => $_has(8);
  @$pb.TagNumber(9)
  void clearTopic() => $_clearField(9);

  /// For a direct channel, its two members. Its name is reserved and means nothing: show the other one's.
  @$pb.TagNumber(10)
  $pb.PbList<$core.String> get participantIds => $_getList(9);

  /// How long a message sent here now lasts, in seconds; absent when messages stay. One of 86400 (a day),
  /// 604800 (a week) or 2419200 (four weeks).
  @$pb.TagNumber(11)
  $core.int get disappearAfterSeconds => $_getIZ(10);
  @$pb.TagNumber(11)
  set disappearAfterSeconds($core.int value) => $_setUnsignedInt32(10, value);
  @$pb.TagNumber(11)
  $core.bool hasDisappearAfterSeconds() => $_has(10);
  @$pb.TagNumber(11)
  void clearDisappearAfterSeconds() => $_clearField(11);
}

/// A heading channels are grouped under. Every member sees every category, whatever channels they see.
class ChannelCategory extends $pb.GeneratedMessage {
  factory ChannelCategory({
    $core.String? categoryId,
    $core.String? name,
    $core.int? position,
  }) {
    final result = ChannelCategory._();
    if (categoryId != null) result.categoryId = categoryId;
    if (name != null) result.name = name;
    if (position != null) result.position = position;
    return result;
  }

  ChannelCategory._();

  factory ChannelCategory.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ChannelCategory()..mergeFromBuffer(data, registry);
  factory ChannelCategory.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ChannelCategory()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ChannelCategory',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: ChannelCategory.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'categoryId')
    ..aOS(2, _omitFieldNames ? '' : 'name')
    ..aI(3, _omitFieldNames ? '' : 'position')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ChannelCategory clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ChannelCategory copyWith(void Function(ChannelCategory) updates) =>
      super.copyWith((message) => updates(message as ChannelCategory))
          as ChannelCategory;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use ChannelCategory() / ChannelCategory.new instead')
  static ChannelCategory create() => ChannelCategory._();
  static $pb.GeneratedMessage $_createMessage() => ChannelCategory._();
  @$core.override
  ChannelCategory createEmptyInstance() => ChannelCategory._();
  @$core.pragma('dart2js:noInline')
  static ChannelCategory getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<ChannelCategory>(
          ChannelCategory.$_createMessage);
  static ChannelCategory? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get categoryId => $_getSZ(0);
  @$pb.TagNumber(1)
  set categoryId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasCategoryId() => $_has(0);
  @$pb.TagNumber(1)
  void clearCategoryId() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.String get name => $_getSZ(1);
  @$pb.TagNumber(2)
  set name($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasName() => $_has(1);
  @$pb.TagNumber(2)
  void clearName() => $_clearField(2);

  /// Its place among the categories, lowest first; categories in the same place go by name. Channels in no
  /// category come before every category.
  @$pb.TagNumber(3)
  $core.int get position => $_getIZ(2);
  @$pb.TagNumber(3)
  set position($core.int value) => $_setSignedInt32(2, value);
  @$pb.TagNumber(3)
  $core.bool hasPosition() => $_has(2);
  @$pb.TagNumber(3)
  void clearPosition() => $_clearField(3);
}

/// Where one channel sits.
class ChannelPlacement extends $pb.GeneratedMessage {
  factory ChannelPlacement({
    $core.String? channelId,
    $core.String? categoryId,
    $core.int? position,
  }) {
    final result = ChannelPlacement._();
    if (channelId != null) result.channelId = channelId;
    if (categoryId != null) result.categoryId = categoryId;
    if (position != null) result.position = position;
    return result;
  }

  ChannelPlacement._();

  factory ChannelPlacement.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ChannelPlacement()..mergeFromBuffer(data, registry);
  factory ChannelPlacement.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ChannelPlacement()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ChannelPlacement',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: ChannelPlacement.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'channelId')
    ..aOS(2, _omitFieldNames ? '' : 'categoryId')
    ..aI(3, _omitFieldNames ? '' : 'position')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ChannelPlacement clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ChannelPlacement copyWith(void Function(ChannelPlacement) updates) =>
      super.copyWith((message) => updates(message as ChannelPlacement))
          as ChannelPlacement;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use ChannelPlacement() / ChannelPlacement.new instead')
  static ChannelPlacement create() => ChannelPlacement._();
  static $pb.GeneratedMessage $_createMessage() => ChannelPlacement._();
  @$core.override
  ChannelPlacement createEmptyInstance() => ChannelPlacement._();
  @$core.pragma('dart2js:noInline')
  static ChannelPlacement getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<ChannelPlacement>(
          ChannelPlacement.$_createMessage);
  static ChannelPlacement? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get channelId => $_getSZ(0);
  @$pb.TagNumber(1)
  set channelId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasChannelId() => $_has(0);
  @$pb.TagNumber(1)
  void clearChannelId() => $_clearField(1);

  /// Absent for no category.
  @$pb.TagNumber(2)
  $core.String get categoryId => $_getSZ(1);
  @$pb.TagNumber(2)
  set categoryId($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasCategoryId() => $_has(1);
  @$pb.TagNumber(2)
  void clearCategoryId() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.int get position => $_getIZ(2);
  @$pb.TagNumber(3)
  set position($core.int value) => $_setSignedInt32(2, value);
  @$pb.TagNumber(3)
  $core.bool hasPosition() => $_has(2);
  @$pb.TagNumber(3)
  void clearPosition() => $_clearField(3);
}

/// Where one category sits.
class CategoryPlacement extends $pb.GeneratedMessage {
  factory CategoryPlacement({
    $core.String? categoryId,
    $core.int? position,
  }) {
    final result = CategoryPlacement._();
    if (categoryId != null) result.categoryId = categoryId;
    if (position != null) result.position = position;
    return result;
  }

  CategoryPlacement._();

  factory CategoryPlacement.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      CategoryPlacement()..mergeFromBuffer(data, registry);
  factory CategoryPlacement.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      CategoryPlacement()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'CategoryPlacement',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: CategoryPlacement.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'categoryId')
    ..aI(2, _omitFieldNames ? '' : 'position')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  CategoryPlacement clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  CategoryPlacement copyWith(void Function(CategoryPlacement) updates) =>
      super.copyWith((message) => updates(message as CategoryPlacement))
          as CategoryPlacement;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use CategoryPlacement() / CategoryPlacement.new instead')
  static CategoryPlacement create() => CategoryPlacement._();
  static $pb.GeneratedMessage $_createMessage() => CategoryPlacement._();
  @$core.override
  CategoryPlacement createEmptyInstance() => CategoryPlacement._();
  @$core.pragma('dart2js:noInline')
  static CategoryPlacement getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<CategoryPlacement>(
          CategoryPlacement.$_createMessage);
  static CategoryPlacement? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get categoryId => $_getSZ(0);
  @$pb.TagNumber(1)
  set categoryId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasCategoryId() => $_has(0);
  @$pb.TagNumber(1)
  void clearCategoryId() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.int get position => $_getIZ(1);
  @$pb.TagNumber(2)
  set position($core.int value) => $_setSignedInt32(1, value);
  @$pb.TagNumber(2)
  $core.bool hasPosition() => $_has(1);
  @$pb.TagNumber(2)
  void clearPosition() => $_clearField(2);
}

/// The whole arrangement as one member sees it: every category, and where each channel they can see sits.
class ChannelLayout extends $pb.GeneratedMessage {
  factory ChannelLayout({
    $core.Iterable<ChannelCategory>? categories,
    $core.Iterable<ChannelPlacement>? channels,
  }) {
    final result = ChannelLayout._();
    if (categories != null) result.categories.addAll(categories);
    if (channels != null) result.channels.addAll(channels);
    return result;
  }

  ChannelLayout._();

  factory ChannelLayout.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ChannelLayout()..mergeFromBuffer(data, registry);
  factory ChannelLayout.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ChannelLayout()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ChannelLayout',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: ChannelLayout.$_createMessage)
    ..pPM<ChannelCategory>(1, _omitFieldNames ? '' : 'categories',
        subBuilder: ChannelCategory.$_createMessage)
    ..pPM<ChannelPlacement>(2, _omitFieldNames ? '' : 'channels',
        subBuilder: ChannelPlacement.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ChannelLayout clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ChannelLayout copyWith(void Function(ChannelLayout) updates) =>
      super.copyWith((message) => updates(message as ChannelLayout))
          as ChannelLayout;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use ChannelLayout() / ChannelLayout.new instead')
  static ChannelLayout create() => ChannelLayout._();
  static $pb.GeneratedMessage $_createMessage() => ChannelLayout._();
  @$core.override
  ChannelLayout createEmptyInstance() => ChannelLayout._();
  @$core.pragma('dart2js:noInline')
  static ChannelLayout getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<ChannelLayout>(
          ChannelLayout.$_createMessage);
  static ChannelLayout? _defaultInstance;

  @$pb.TagNumber(1)
  $pb.PbList<ChannelCategory> get categories => $_getList(0);

  @$pb.TagNumber(2)
  $pb.PbList<ChannelPlacement> get channels => $_getList(1);
}

/// Asks for every visible channel.
class ListChannelsRequest extends $pb.GeneratedMessage {
  factory ListChannelsRequest() => ListChannelsRequest._();

  ListChannelsRequest._();

  factory ListChannelsRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ListChannelsRequest()..mergeFromBuffer(data, registry);
  factory ListChannelsRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ListChannelsRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ListChannelsRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: ListChannelsRequest.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ListChannelsRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ListChannelsRequest copyWith(void Function(ListChannelsRequest) updates) =>
      super.copyWith((message) => updates(message as ListChannelsRequest))
          as ListChannelsRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core
      .Deprecated('Use ListChannelsRequest() / ListChannelsRequest.new instead')
  static ListChannelsRequest create() => ListChannelsRequest._();
  static $pb.GeneratedMessage $_createMessage() => ListChannelsRequest._();
  @$core.override
  ListChannelsRequest createEmptyInstance() => ListChannelsRequest._();
  @$core.pragma('dart2js:noInline')
  static ListChannelsRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<ListChannelsRequest>(
          ListChannelsRequest.$_createMessage);
  static ListChannelsRequest? _defaultInstance;
}

/// Every visible channel, ordered by category, then position, then name.
class ListChannelsResponse extends $pb.GeneratedMessage {
  factory ListChannelsResponse({
    $core.Iterable<Channel>? channels,
    $core.Iterable<ChannelCategory>? categories,
  }) {
    final result = ListChannelsResponse._();
    if (channels != null) result.channels.addAll(channels);
    if (categories != null) result.categories.addAll(categories);
    return result;
  }

  ListChannelsResponse._();

  factory ListChannelsResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ListChannelsResponse()..mergeFromBuffer(data, registry);
  factory ListChannelsResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ListChannelsResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ListChannelsResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: ListChannelsResponse.$_createMessage)
    ..pPM<Channel>(1, _omitFieldNames ? '' : 'channels',
        subBuilder: Channel.$_createMessage)
    ..pPM<ChannelCategory>(2, _omitFieldNames ? '' : 'categories',
        subBuilder: ChannelCategory.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ListChannelsResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ListChannelsResponse copyWith(void Function(ListChannelsResponse) updates) =>
      super.copyWith((message) => updates(message as ListChannelsResponse))
          as ListChannelsResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use ListChannelsResponse() / ListChannelsResponse.new instead')
  static ListChannelsResponse create() => ListChannelsResponse._();
  static $pb.GeneratedMessage $_createMessage() => ListChannelsResponse._();
  @$core.override
  ListChannelsResponse createEmptyInstance() => ListChannelsResponse._();
  @$core.pragma('dart2js:noInline')
  static ListChannelsResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<ListChannelsResponse>(
          ListChannelsResponse.$_createMessage);
  static ListChannelsResponse? _defaultInstance;

  @$pb.TagNumber(1)
  $pb.PbList<Channel> get channels => $_getList(0);

  /// Every category, in order. Empty from a server without channels.layout.v1.
  @$pb.TagNumber(2)
  $pb.PbList<ChannelCategory> get categories => $_getList(1);
}

/// Asks about one channel.
class GetChannelRequest extends $pb.GeneratedMessage {
  factory GetChannelRequest({
    $core.String? channelId,
  }) {
    final result = GetChannelRequest._();
    if (channelId != null) result.channelId = channelId;
    return result;
  }

  GetChannelRequest._();

  factory GetChannelRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GetChannelRequest()..mergeFromBuffer(data, registry);
  factory GetChannelRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GetChannelRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'GetChannelRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: GetChannelRequest.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'channelId')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GetChannelRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GetChannelRequest copyWith(void Function(GetChannelRequest) updates) =>
      super.copyWith((message) => updates(message as GetChannelRequest))
          as GetChannelRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use GetChannelRequest() / GetChannelRequest.new instead')
  static GetChannelRequest create() => GetChannelRequest._();
  static $pb.GeneratedMessage $_createMessage() => GetChannelRequest._();
  @$core.override
  GetChannelRequest createEmptyInstance() => GetChannelRequest._();
  @$core.pragma('dart2js:noInline')
  static GetChannelRequest getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<GetChannelRequest>(
          GetChannelRequest.$_createMessage);
  static GetChannelRequest? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get channelId => $_getSZ(0);
  @$pb.TagNumber(1)
  set channelId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasChannelId() => $_has(0);
  @$pb.TagNumber(1)
  void clearChannelId() => $_clearField(1);
}

/// The channel.
class GetChannelResponse extends $pb.GeneratedMessage {
  factory GetChannelResponse({
    Channel? channel,
  }) {
    final result = GetChannelResponse._();
    if (channel != null) result.channel = channel;
    return result;
  }

  GetChannelResponse._();

  factory GetChannelResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GetChannelResponse()..mergeFromBuffer(data, registry);
  factory GetChannelResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GetChannelResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'GetChannelResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: GetChannelResponse.$_createMessage)
    ..aOM<Channel>(1, _omitFieldNames ? '' : 'channel',
        subBuilder: Channel.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GetChannelResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GetChannelResponse copyWith(void Function(GetChannelResponse) updates) =>
      super.copyWith((message) => updates(message as GetChannelResponse))
          as GetChannelResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use GetChannelResponse() / GetChannelResponse.new instead')
  static GetChannelResponse create() => GetChannelResponse._();
  static $pb.GeneratedMessage $_createMessage() => GetChannelResponse._();
  @$core.override
  GetChannelResponse createEmptyInstance() => GetChannelResponse._();
  @$core.pragma('dart2js:noInline')
  static GetChannelResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<GetChannelResponse>(
          GetChannelResponse.$_createMessage);
  static GetChannelResponse? _defaultInstance;

  @$pb.TagNumber(1)
  Channel get channel => $_getN(0);
  @$pb.TagNumber(1)
  set channel(Channel value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasChannel() => $_has(0);
  @$pb.TagNumber(1)
  void clearChannel() => $_clearField(1);
  @$pb.TagNumber(1)
  Channel ensureChannel() => $_ensure(0);
}

/// Creates a channel.
class CreateChannelRequest extends $pb.GeneratedMessage {
  factory CreateChannelRequest({
    $core.String? type,
    $core.String? name,
  }) {
    final result = CreateChannelRequest._();
    if (type != null) result.type = type;
    if (name != null) result.name = name;
    return result;
  }

  CreateChannelRequest._();

  factory CreateChannelRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      CreateChannelRequest()..mergeFromBuffer(data, registry);
  factory CreateChannelRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      CreateChannelRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'CreateChannelRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: CreateChannelRequest.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'type')
    ..aOS(2, _omitFieldNames ? '' : 'name')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  CreateChannelRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  CreateChannelRequest copyWith(void Function(CreateChannelRequest) updates) =>
      super.copyWith((message) => updates(message as CreateChannelRequest))
          as CreateChannelRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use CreateChannelRequest() / CreateChannelRequest.new instead')
  static CreateChannelRequest create() => CreateChannelRequest._();
  static $pb.GeneratedMessage $_createMessage() => CreateChannelRequest._();
  @$core.override
  CreateChannelRequest createEmptyInstance() => CreateChannelRequest._();
  @$core.pragma('dart2js:noInline')
  static CreateChannelRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<CreateChannelRequest>(
          CreateChannelRequest.$_createMessage);
  static CreateChannelRequest? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get type => $_getSZ(0);
  @$pb.TagNumber(1)
  set type($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasType() => $_has(0);
  @$pb.TagNumber(1)
  void clearType() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.String get name => $_getSZ(1);
  @$pb.TagNumber(2)
  set name($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasName() => $_has(1);
  @$pb.TagNumber(2)
  void clearName() => $_clearField(2);
}

/// The new channel.
class CreateChannelResponse extends $pb.GeneratedMessage {
  factory CreateChannelResponse({
    Channel? channel,
  }) {
    final result = CreateChannelResponse._();
    if (channel != null) result.channel = channel;
    return result;
  }

  CreateChannelResponse._();

  factory CreateChannelResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      CreateChannelResponse()..mergeFromBuffer(data, registry);
  factory CreateChannelResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      CreateChannelResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'CreateChannelResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: CreateChannelResponse.$_createMessage)
    ..aOM<Channel>(1, _omitFieldNames ? '' : 'channel',
        subBuilder: Channel.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  CreateChannelResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  CreateChannelResponse copyWith(
          void Function(CreateChannelResponse) updates) =>
      super.copyWith((message) => updates(message as CreateChannelResponse))
          as CreateChannelResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use CreateChannelResponse() / CreateChannelResponse.new instead')
  static CreateChannelResponse create() => CreateChannelResponse._();
  static $pb.GeneratedMessage $_createMessage() => CreateChannelResponse._();
  @$core.override
  CreateChannelResponse createEmptyInstance() => CreateChannelResponse._();
  @$core.pragma('dart2js:noInline')
  static CreateChannelResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<CreateChannelResponse>(
          CreateChannelResponse.$_createMessage);
  static CreateChannelResponse? _defaultInstance;

  @$pb.TagNumber(1)
  Channel get channel => $_getN(0);
  @$pb.TagNumber(1)
  set channel(Channel value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasChannel() => $_has(0);
  @$pb.TagNumber(1)
  void clearChannel() => $_clearField(1);
  @$pb.TagNumber(1)
  Channel ensureChannel() => $_ensure(0);
}

/// Renames a channel.
class RenameChannelRequest extends $pb.GeneratedMessage {
  factory RenameChannelRequest({
    $core.String? channelId,
    $core.String? name,
  }) {
    final result = RenameChannelRequest._();
    if (channelId != null) result.channelId = channelId;
    if (name != null) result.name = name;
    return result;
  }

  RenameChannelRequest._();

  factory RenameChannelRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RenameChannelRequest()..mergeFromBuffer(data, registry);
  factory RenameChannelRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RenameChannelRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'RenameChannelRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: RenameChannelRequest.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'channelId')
    ..aOS(2, _omitFieldNames ? '' : 'name')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RenameChannelRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RenameChannelRequest copyWith(void Function(RenameChannelRequest) updates) =>
      super.copyWith((message) => updates(message as RenameChannelRequest))
          as RenameChannelRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use RenameChannelRequest() / RenameChannelRequest.new instead')
  static RenameChannelRequest create() => RenameChannelRequest._();
  static $pb.GeneratedMessage $_createMessage() => RenameChannelRequest._();
  @$core.override
  RenameChannelRequest createEmptyInstance() => RenameChannelRequest._();
  @$core.pragma('dart2js:noInline')
  static RenameChannelRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<RenameChannelRequest>(
          RenameChannelRequest.$_createMessage);
  static RenameChannelRequest? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get channelId => $_getSZ(0);
  @$pb.TagNumber(1)
  set channelId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasChannelId() => $_has(0);
  @$pb.TagNumber(1)
  void clearChannelId() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.String get name => $_getSZ(1);
  @$pb.TagNumber(2)
  set name($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasName() => $_has(1);
  @$pb.TagNumber(2)
  void clearName() => $_clearField(2);
}

/// The channel under its new name.
class RenameChannelResponse extends $pb.GeneratedMessage {
  factory RenameChannelResponse({
    Channel? channel,
  }) {
    final result = RenameChannelResponse._();
    if (channel != null) result.channel = channel;
    return result;
  }

  RenameChannelResponse._();

  factory RenameChannelResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RenameChannelResponse()..mergeFromBuffer(data, registry);
  factory RenameChannelResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RenameChannelResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'RenameChannelResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: RenameChannelResponse.$_createMessage)
    ..aOM<Channel>(1, _omitFieldNames ? '' : 'channel',
        subBuilder: Channel.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RenameChannelResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RenameChannelResponse copyWith(
          void Function(RenameChannelResponse) updates) =>
      super.copyWith((message) => updates(message as RenameChannelResponse))
          as RenameChannelResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use RenameChannelResponse() / RenameChannelResponse.new instead')
  static RenameChannelResponse create() => RenameChannelResponse._();
  static $pb.GeneratedMessage $_createMessage() => RenameChannelResponse._();
  @$core.override
  RenameChannelResponse createEmptyInstance() => RenameChannelResponse._();
  @$core.pragma('dart2js:noInline')
  static RenameChannelResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<RenameChannelResponse>(
          RenameChannelResponse.$_createMessage);
  static RenameChannelResponse? _defaultInstance;

  @$pb.TagNumber(1)
  Channel get channel => $_getN(0);
  @$pb.TagNumber(1)
  set channel(Channel value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasChannel() => $_has(0);
  @$pb.TagNumber(1)
  void clearChannel() => $_clearField(1);
  @$pb.TagNumber(1)
  Channel ensureChannel() => $_ensure(0);
}

/// Deletes a channel.
class DeleteChannelRequest extends $pb.GeneratedMessage {
  factory DeleteChannelRequest({
    $core.String? channelId,
  }) {
    final result = DeleteChannelRequest._();
    if (channelId != null) result.channelId = channelId;
    return result;
  }

  DeleteChannelRequest._();

  factory DeleteChannelRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      DeleteChannelRequest()..mergeFromBuffer(data, registry);
  factory DeleteChannelRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      DeleteChannelRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'DeleteChannelRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: DeleteChannelRequest.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'channelId')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  DeleteChannelRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  DeleteChannelRequest copyWith(void Function(DeleteChannelRequest) updates) =>
      super.copyWith((message) => updates(message as DeleteChannelRequest))
          as DeleteChannelRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use DeleteChannelRequest() / DeleteChannelRequest.new instead')
  static DeleteChannelRequest create() => DeleteChannelRequest._();
  static $pb.GeneratedMessage $_createMessage() => DeleteChannelRequest._();
  @$core.override
  DeleteChannelRequest createEmptyInstance() => DeleteChannelRequest._();
  @$core.pragma('dart2js:noInline')
  static DeleteChannelRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<DeleteChannelRequest>(
          DeleteChannelRequest.$_createMessage);
  static DeleteChannelRequest? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get channelId => $_getSZ(0);
  @$pb.TagNumber(1)
  set channelId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasChannelId() => $_has(0);
  @$pb.TagNumber(1)
  void clearChannelId() => $_clearField(1);
}

/// What went with it.
class DeleteChannelResponse extends $pb.GeneratedMessage {
  factory DeleteChannelResponse({
    $core.String? channelId,
    $core.String? message,
  }) {
    final result = DeleteChannelResponse._();
    if (channelId != null) result.channelId = channelId;
    if (message != null) result.message = message;
    return result;
  }

  DeleteChannelResponse._();

  factory DeleteChannelResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      DeleteChannelResponse()..mergeFromBuffer(data, registry);
  factory DeleteChannelResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      DeleteChannelResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'DeleteChannelResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: DeleteChannelResponse.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'channelId')
    ..aOS(2, _omitFieldNames ? '' : 'message')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  DeleteChannelResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  DeleteChannelResponse copyWith(
          void Function(DeleteChannelResponse) updates) =>
      super.copyWith((message) => updates(message as DeleteChannelResponse))
          as DeleteChannelResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use DeleteChannelResponse() / DeleteChannelResponse.new instead')
  static DeleteChannelResponse create() => DeleteChannelResponse._();
  static $pb.GeneratedMessage $_createMessage() => DeleteChannelResponse._();
  @$core.override
  DeleteChannelResponse createEmptyInstance() => DeleteChannelResponse._();
  @$core.pragma('dart2js:noInline')
  static DeleteChannelResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<DeleteChannelResponse>(
          DeleteChannelResponse.$_createMessage);
  static DeleteChannelResponse? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get channelId => $_getSZ(0);
  @$pb.TagNumber(1)
  set channelId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasChannelId() => $_has(0);
  @$pb.TagNumber(1)
  void clearChannelId() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.String get message => $_getSZ(1);
  @$pb.TagNumber(2)
  set message($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasMessage() => $_has(1);
  @$pb.TagNumber(2)
  void clearMessage() => $_clearField(2);
}

/// Sets a channel's topic.
class SetChannelTopicRequest extends $pb.GeneratedMessage {
  factory SetChannelTopicRequest({
    $core.String? channelId,
    $core.String? topic,
  }) {
    final result = SetChannelTopicRequest._();
    if (channelId != null) result.channelId = channelId;
    if (topic != null) result.topic = topic;
    return result;
  }

  SetChannelTopicRequest._();

  factory SetChannelTopicRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SetChannelTopicRequest()..mergeFromBuffer(data, registry);
  factory SetChannelTopicRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SetChannelTopicRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SetChannelTopicRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: SetChannelTopicRequest.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'channelId')
    ..aOS(2, _omitFieldNames ? '' : 'topic')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SetChannelTopicRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SetChannelTopicRequest copyWith(
          void Function(SetChannelTopicRequest) updates) =>
      super.copyWith((message) => updates(message as SetChannelTopicRequest))
          as SetChannelTopicRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use SetChannelTopicRequest() / SetChannelTopicRequest.new instead')
  static SetChannelTopicRequest create() => SetChannelTopicRequest._();
  static $pb.GeneratedMessage $_createMessage() => SetChannelTopicRequest._();
  @$core.override
  SetChannelTopicRequest createEmptyInstance() => SetChannelTopicRequest._();
  @$core.pragma('dart2js:noInline')
  static SetChannelTopicRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<SetChannelTopicRequest>(
          SetChannelTopicRequest.$_createMessage);
  static SetChannelTopicRequest? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get channelId => $_getSZ(0);
  @$pb.TagNumber(1)
  set channelId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasChannelId() => $_has(0);
  @$pb.TagNumber(1)
  void clearChannelId() => $_clearField(1);

  /// At most 1024 characters; empty clears it.
  @$pb.TagNumber(2)
  $core.String get topic => $_getSZ(1);
  @$pb.TagNumber(2)
  set topic($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasTopic() => $_has(1);
  @$pb.TagNumber(2)
  void clearTopic() => $_clearField(2);
}

/// The channel with its new topic.
class SetChannelTopicResponse extends $pb.GeneratedMessage {
  factory SetChannelTopicResponse({
    Channel? channel,
  }) {
    final result = SetChannelTopicResponse._();
    if (channel != null) result.channel = channel;
    return result;
  }

  SetChannelTopicResponse._();

  factory SetChannelTopicResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SetChannelTopicResponse()..mergeFromBuffer(data, registry);
  factory SetChannelTopicResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SetChannelTopicResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SetChannelTopicResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: SetChannelTopicResponse.$_createMessage)
    ..aOM<Channel>(1, _omitFieldNames ? '' : 'channel',
        subBuilder: Channel.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SetChannelTopicResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SetChannelTopicResponse copyWith(
          void Function(SetChannelTopicResponse) updates) =>
      super.copyWith((message) => updates(message as SetChannelTopicResponse))
          as SetChannelTopicResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use SetChannelTopicResponse() / SetChannelTopicResponse.new instead')
  static SetChannelTopicResponse create() => SetChannelTopicResponse._();
  static $pb.GeneratedMessage $_createMessage() => SetChannelTopicResponse._();
  @$core.override
  SetChannelTopicResponse createEmptyInstance() => SetChannelTopicResponse._();
  @$core.pragma('dart2js:noInline')
  static SetChannelTopicResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<SetChannelTopicResponse>(
          SetChannelTopicResponse.$_createMessage);
  static SetChannelTopicResponse? _defaultInstance;

  @$pb.TagNumber(1)
  Channel get channel => $_getN(0);
  @$pb.TagNumber(1)
  set channel(Channel value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasChannel() => $_has(0);
  @$pb.TagNumber(1)
  void clearChannel() => $_clearField(1);
  @$pb.TagNumber(1)
  Channel ensureChannel() => $_ensure(0);
}

/// Moves channels and categories. At most 500 of each in one call; every position from 0 to 100000.
class ArrangeChannelsRequest extends $pb.GeneratedMessage {
  factory ArrangeChannelsRequest({
    $core.Iterable<ChannelPlacement>? channels,
    $core.Iterable<CategoryPlacement>? categories,
  }) {
    final result = ArrangeChannelsRequest._();
    if (channels != null) result.channels.addAll(channels);
    if (categories != null) result.categories.addAll(categories);
    return result;
  }

  ArrangeChannelsRequest._();

  factory ArrangeChannelsRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ArrangeChannelsRequest()..mergeFromBuffer(data, registry);
  factory ArrangeChannelsRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ArrangeChannelsRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ArrangeChannelsRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: ArrangeChannelsRequest.$_createMessage)
    ..pPM<ChannelPlacement>(1, _omitFieldNames ? '' : 'channels',
        subBuilder: ChannelPlacement.$_createMessage)
    ..pPM<CategoryPlacement>(2, _omitFieldNames ? '' : 'categories',
        subBuilder: CategoryPlacement.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ArrangeChannelsRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ArrangeChannelsRequest copyWith(
          void Function(ArrangeChannelsRequest) updates) =>
      super.copyWith((message) => updates(message as ArrangeChannelsRequest))
          as ArrangeChannelsRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use ArrangeChannelsRequest() / ArrangeChannelsRequest.new instead')
  static ArrangeChannelsRequest create() => ArrangeChannelsRequest._();
  static $pb.GeneratedMessage $_createMessage() => ArrangeChannelsRequest._();
  @$core.override
  ArrangeChannelsRequest createEmptyInstance() => ArrangeChannelsRequest._();
  @$core.pragma('dart2js:noInline')
  static ArrangeChannelsRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<ArrangeChannelsRequest>(
          ArrangeChannelsRequest.$_createMessage);
  static ArrangeChannelsRequest? _defaultInstance;

  @$pb.TagNumber(1)
  $pb.PbList<ChannelPlacement> get channels => $_getList(0);

  @$pb.TagNumber(2)
  $pb.PbList<CategoryPlacement> get categories => $_getList(1);
}

/// The arrangement afterwards.
class ArrangeChannelsResponse extends $pb.GeneratedMessage {
  factory ArrangeChannelsResponse({
    ChannelLayout? layout,
  }) {
    final result = ArrangeChannelsResponse._();
    if (layout != null) result.layout = layout;
    return result;
  }

  ArrangeChannelsResponse._();

  factory ArrangeChannelsResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ArrangeChannelsResponse()..mergeFromBuffer(data, registry);
  factory ArrangeChannelsResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ArrangeChannelsResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ArrangeChannelsResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: ArrangeChannelsResponse.$_createMessage)
    ..aOM<ChannelLayout>(1, _omitFieldNames ? '' : 'layout',
        subBuilder: ChannelLayout.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ArrangeChannelsResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ArrangeChannelsResponse copyWith(
          void Function(ArrangeChannelsResponse) updates) =>
      super.copyWith((message) => updates(message as ArrangeChannelsResponse))
          as ArrangeChannelsResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use ArrangeChannelsResponse() / ArrangeChannelsResponse.new instead')
  static ArrangeChannelsResponse create() => ArrangeChannelsResponse._();
  static $pb.GeneratedMessage $_createMessage() => ArrangeChannelsResponse._();
  @$core.override
  ArrangeChannelsResponse createEmptyInstance() => ArrangeChannelsResponse._();
  @$core.pragma('dart2js:noInline')
  static ArrangeChannelsResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<ArrangeChannelsResponse>(
          ArrangeChannelsResponse.$_createMessage);
  static ArrangeChannelsResponse? _defaultInstance;

  @$pb.TagNumber(1)
  ChannelLayout get layout => $_getN(0);
  @$pb.TagNumber(1)
  set layout(ChannelLayout value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasLayout() => $_has(0);
  @$pb.TagNumber(1)
  void clearLayout() => $_clearField(1);
  @$pb.TagNumber(1)
  ChannelLayout ensureLayout() => $_ensure(0);
}

/// Adds a category.
class CreateCategoryRequest extends $pb.GeneratedMessage {
  factory CreateCategoryRequest({
    $core.String? name,
  }) {
    final result = CreateCategoryRequest._();
    if (name != null) result.name = name;
    return result;
  }

  CreateCategoryRequest._();

  factory CreateCategoryRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      CreateCategoryRequest()..mergeFromBuffer(data, registry);
  factory CreateCategoryRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      CreateCategoryRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'CreateCategoryRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: CreateCategoryRequest.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'name')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  CreateCategoryRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  CreateCategoryRequest copyWith(
          void Function(CreateCategoryRequest) updates) =>
      super.copyWith((message) => updates(message as CreateCategoryRequest))
          as CreateCategoryRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use CreateCategoryRequest() / CreateCategoryRequest.new instead')
  static CreateCategoryRequest create() => CreateCategoryRequest._();
  static $pb.GeneratedMessage $_createMessage() => CreateCategoryRequest._();
  @$core.override
  CreateCategoryRequest createEmptyInstance() => CreateCategoryRequest._();
  @$core.pragma('dart2js:noInline')
  static CreateCategoryRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<CreateCategoryRequest>(
          CreateCategoryRequest.$_createMessage);
  static CreateCategoryRequest? _defaultInstance;

  /// 1 to 64 characters.
  @$pb.TagNumber(1)
  $core.String get name => $_getSZ(0);
  @$pb.TagNumber(1)
  set name($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasName() => $_has(0);
  @$pb.TagNumber(1)
  void clearName() => $_clearField(1);
}

/// The new category.
class CreateCategoryResponse extends $pb.GeneratedMessage {
  factory CreateCategoryResponse({
    ChannelCategory? category,
  }) {
    final result = CreateCategoryResponse._();
    if (category != null) result.category = category;
    return result;
  }

  CreateCategoryResponse._();

  factory CreateCategoryResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      CreateCategoryResponse()..mergeFromBuffer(data, registry);
  factory CreateCategoryResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      CreateCategoryResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'CreateCategoryResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: CreateCategoryResponse.$_createMessage)
    ..aOM<ChannelCategory>(1, _omitFieldNames ? '' : 'category',
        subBuilder: ChannelCategory.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  CreateCategoryResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  CreateCategoryResponse copyWith(
          void Function(CreateCategoryResponse) updates) =>
      super.copyWith((message) => updates(message as CreateCategoryResponse))
          as CreateCategoryResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use CreateCategoryResponse() / CreateCategoryResponse.new instead')
  static CreateCategoryResponse create() => CreateCategoryResponse._();
  static $pb.GeneratedMessage $_createMessage() => CreateCategoryResponse._();
  @$core.override
  CreateCategoryResponse createEmptyInstance() => CreateCategoryResponse._();
  @$core.pragma('dart2js:noInline')
  static CreateCategoryResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<CreateCategoryResponse>(
          CreateCategoryResponse.$_createMessage);
  static CreateCategoryResponse? _defaultInstance;

  @$pb.TagNumber(1)
  ChannelCategory get category => $_getN(0);
  @$pb.TagNumber(1)
  set category(ChannelCategory value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasCategory() => $_has(0);
  @$pb.TagNumber(1)
  void clearCategory() => $_clearField(1);
  @$pb.TagNumber(1)
  ChannelCategory ensureCategory() => $_ensure(0);
}

/// Renames a category.
class RenameCategoryRequest extends $pb.GeneratedMessage {
  factory RenameCategoryRequest({
    $core.String? categoryId,
    $core.String? name,
  }) {
    final result = RenameCategoryRequest._();
    if (categoryId != null) result.categoryId = categoryId;
    if (name != null) result.name = name;
    return result;
  }

  RenameCategoryRequest._();

  factory RenameCategoryRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RenameCategoryRequest()..mergeFromBuffer(data, registry);
  factory RenameCategoryRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RenameCategoryRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'RenameCategoryRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: RenameCategoryRequest.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'categoryId')
    ..aOS(2, _omitFieldNames ? '' : 'name')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RenameCategoryRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RenameCategoryRequest copyWith(
          void Function(RenameCategoryRequest) updates) =>
      super.copyWith((message) => updates(message as RenameCategoryRequest))
          as RenameCategoryRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use RenameCategoryRequest() / RenameCategoryRequest.new instead')
  static RenameCategoryRequest create() => RenameCategoryRequest._();
  static $pb.GeneratedMessage $_createMessage() => RenameCategoryRequest._();
  @$core.override
  RenameCategoryRequest createEmptyInstance() => RenameCategoryRequest._();
  @$core.pragma('dart2js:noInline')
  static RenameCategoryRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<RenameCategoryRequest>(
          RenameCategoryRequest.$_createMessage);
  static RenameCategoryRequest? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get categoryId => $_getSZ(0);
  @$pb.TagNumber(1)
  set categoryId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasCategoryId() => $_has(0);
  @$pb.TagNumber(1)
  void clearCategoryId() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.String get name => $_getSZ(1);
  @$pb.TagNumber(2)
  set name($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasName() => $_has(1);
  @$pb.TagNumber(2)
  void clearName() => $_clearField(2);
}

/// The category under its new name.
class RenameCategoryResponse extends $pb.GeneratedMessage {
  factory RenameCategoryResponse({
    ChannelCategory? category,
  }) {
    final result = RenameCategoryResponse._();
    if (category != null) result.category = category;
    return result;
  }

  RenameCategoryResponse._();

  factory RenameCategoryResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RenameCategoryResponse()..mergeFromBuffer(data, registry);
  factory RenameCategoryResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RenameCategoryResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'RenameCategoryResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: RenameCategoryResponse.$_createMessage)
    ..aOM<ChannelCategory>(1, _omitFieldNames ? '' : 'category',
        subBuilder: ChannelCategory.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RenameCategoryResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RenameCategoryResponse copyWith(
          void Function(RenameCategoryResponse) updates) =>
      super.copyWith((message) => updates(message as RenameCategoryResponse))
          as RenameCategoryResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use RenameCategoryResponse() / RenameCategoryResponse.new instead')
  static RenameCategoryResponse create() => RenameCategoryResponse._();
  static $pb.GeneratedMessage $_createMessage() => RenameCategoryResponse._();
  @$core.override
  RenameCategoryResponse createEmptyInstance() => RenameCategoryResponse._();
  @$core.pragma('dart2js:noInline')
  static RenameCategoryResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<RenameCategoryResponse>(
          RenameCategoryResponse.$_createMessage);
  static RenameCategoryResponse? _defaultInstance;

  @$pb.TagNumber(1)
  ChannelCategory get category => $_getN(0);
  @$pb.TagNumber(1)
  set category(ChannelCategory value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasCategory() => $_has(0);
  @$pb.TagNumber(1)
  void clearCategory() => $_clearField(1);
  @$pb.TagNumber(1)
  ChannelCategory ensureCategory() => $_ensure(0);
}

/// Removes a category.
class DeleteCategoryRequest extends $pb.GeneratedMessage {
  factory DeleteCategoryRequest({
    $core.String? categoryId,
  }) {
    final result = DeleteCategoryRequest._();
    if (categoryId != null) result.categoryId = categoryId;
    return result;
  }

  DeleteCategoryRequest._();

  factory DeleteCategoryRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      DeleteCategoryRequest()..mergeFromBuffer(data, registry);
  factory DeleteCategoryRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      DeleteCategoryRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'DeleteCategoryRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: DeleteCategoryRequest.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'categoryId')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  DeleteCategoryRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  DeleteCategoryRequest copyWith(
          void Function(DeleteCategoryRequest) updates) =>
      super.copyWith((message) => updates(message as DeleteCategoryRequest))
          as DeleteCategoryRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use DeleteCategoryRequest() / DeleteCategoryRequest.new instead')
  static DeleteCategoryRequest create() => DeleteCategoryRequest._();
  static $pb.GeneratedMessage $_createMessage() => DeleteCategoryRequest._();
  @$core.override
  DeleteCategoryRequest createEmptyInstance() => DeleteCategoryRequest._();
  @$core.pragma('dart2js:noInline')
  static DeleteCategoryRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<DeleteCategoryRequest>(
          DeleteCategoryRequest.$_createMessage);
  static DeleteCategoryRequest? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get categoryId => $_getSZ(0);
  @$pb.TagNumber(1)
  set categoryId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasCategoryId() => $_has(0);
  @$pb.TagNumber(1)
  void clearCategoryId() => $_clearField(1);
}

/// Whether there was one to remove.
class DeleteCategoryResponse extends $pb.GeneratedMessage {
  factory DeleteCategoryResponse({
    $core.bool? changed,
  }) {
    final result = DeleteCategoryResponse._();
    if (changed != null) result.changed = changed;
    return result;
  }

  DeleteCategoryResponse._();

  factory DeleteCategoryResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      DeleteCategoryResponse()..mergeFromBuffer(data, registry);
  factory DeleteCategoryResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      DeleteCategoryResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'DeleteCategoryResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: DeleteCategoryResponse.$_createMessage)
    ..aOB(1, _omitFieldNames ? '' : 'changed')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  DeleteCategoryResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  DeleteCategoryResponse copyWith(
          void Function(DeleteCategoryResponse) updates) =>
      super.copyWith((message) => updates(message as DeleteCategoryResponse))
          as DeleteCategoryResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use DeleteCategoryResponse() / DeleteCategoryResponse.new instead')
  static DeleteCategoryResponse create() => DeleteCategoryResponse._();
  static $pb.GeneratedMessage $_createMessage() => DeleteCategoryResponse._();
  @$core.override
  DeleteCategoryResponse createEmptyInstance() => DeleteCategoryResponse._();
  @$core.pragma('dart2js:noInline')
  static DeleteCategoryResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<DeleteCategoryResponse>(
          DeleteCategoryResponse.$_createMessage);
  static DeleteCategoryResponse? _defaultInstance;

  @$pb.TagNumber(1)
  $core.bool get changed => $_getBF(0);
  @$pb.TagNumber(1)
  set changed($core.bool value) => $_setBool(0, value);
  @$pb.TagNumber(1)
  $core.bool hasChanged() => $_has(0);
  @$pb.TagNumber(1)
  void clearChanged() => $_clearField(1);
}

/// Asks for the direct channel with a member.
class OpenDirectRequest extends $pb.GeneratedMessage {
  factory OpenDirectRequest({
    $core.String? userId,
  }) {
    final result = OpenDirectRequest._();
    if (userId != null) result.userId = userId;
    return result;
  }

  OpenDirectRequest._();

  factory OpenDirectRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      OpenDirectRequest()..mergeFromBuffer(data, registry);
  factory OpenDirectRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      OpenDirectRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'OpenDirectRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: OpenDirectRequest.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'userId')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  OpenDirectRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  OpenDirectRequest copyWith(void Function(OpenDirectRequest) updates) =>
      super.copyWith((message) => updates(message as OpenDirectRequest))
          as OpenDirectRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use OpenDirectRequest() / OpenDirectRequest.new instead')
  static OpenDirectRequest create() => OpenDirectRequest._();
  static $pb.GeneratedMessage $_createMessage() => OpenDirectRequest._();
  @$core.override
  OpenDirectRequest createEmptyInstance() => OpenDirectRequest._();
  @$core.pragma('dart2js:noInline')
  static OpenDirectRequest getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<OpenDirectRequest>(
          OpenDirectRequest.$_createMessage);
  static OpenDirectRequest? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get userId => $_getSZ(0);
  @$pb.TagNumber(1)
  set userId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasUserId() => $_has(0);
  @$pb.TagNumber(1)
  void clearUserId() => $_clearField(1);
}

/// The direct channel, new or not.
class OpenDirectResponse extends $pb.GeneratedMessage {
  factory OpenDirectResponse({
    Channel? channel,
  }) {
    final result = OpenDirectResponse._();
    if (channel != null) result.channel = channel;
    return result;
  }

  OpenDirectResponse._();

  factory OpenDirectResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      OpenDirectResponse()..mergeFromBuffer(data, registry);
  factory OpenDirectResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      OpenDirectResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'OpenDirectResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: OpenDirectResponse.$_createMessage)
    ..aOM<Channel>(1, _omitFieldNames ? '' : 'channel',
        subBuilder: Channel.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  OpenDirectResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  OpenDirectResponse copyWith(void Function(OpenDirectResponse) updates) =>
      super.copyWith((message) => updates(message as OpenDirectResponse))
          as OpenDirectResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use OpenDirectResponse() / OpenDirectResponse.new instead')
  static OpenDirectResponse create() => OpenDirectResponse._();
  static $pb.GeneratedMessage $_createMessage() => OpenDirectResponse._();
  @$core.override
  OpenDirectResponse createEmptyInstance() => OpenDirectResponse._();
  @$core.pragma('dart2js:noInline')
  static OpenDirectResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<OpenDirectResponse>(
          OpenDirectResponse.$_createMessage);
  static OpenDirectResponse? _defaultInstance;

  @$pb.TagNumber(1)
  Channel get channel => $_getN(0);
  @$pb.TagNumber(1)
  set channel(Channel value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasChannel() => $_has(0);
  @$pb.TagNumber(1)
  void clearChannel() => $_clearField(1);
  @$pb.TagNumber(1)
  Channel ensureChannel() => $_ensure(0);
}

/// Blocks a member.
class BlockMemberRequest extends $pb.GeneratedMessage {
  factory BlockMemberRequest({
    $core.String? userId,
  }) {
    final result = BlockMemberRequest._();
    if (userId != null) result.userId = userId;
    return result;
  }

  BlockMemberRequest._();

  factory BlockMemberRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      BlockMemberRequest()..mergeFromBuffer(data, registry);
  factory BlockMemberRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      BlockMemberRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'BlockMemberRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: BlockMemberRequest.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'userId')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  BlockMemberRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  BlockMemberRequest copyWith(void Function(BlockMemberRequest) updates) =>
      super.copyWith((message) => updates(message as BlockMemberRequest))
          as BlockMemberRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use BlockMemberRequest() / BlockMemberRequest.new instead')
  static BlockMemberRequest create() => BlockMemberRequest._();
  static $pb.GeneratedMessage $_createMessage() => BlockMemberRequest._();
  @$core.override
  BlockMemberRequest createEmptyInstance() => BlockMemberRequest._();
  @$core.pragma('dart2js:noInline')
  static BlockMemberRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<BlockMemberRequest>(
          BlockMemberRequest.$_createMessage);
  static BlockMemberRequest? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get userId => $_getSZ(0);
  @$pb.TagNumber(1)
  set userId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasUserId() => $_has(0);
  @$pb.TagNumber(1)
  void clearUserId() => $_clearField(1);
}

/// Whether they were not blocked already.
class BlockMemberResponse extends $pb.GeneratedMessage {
  factory BlockMemberResponse({
    $core.bool? changed,
  }) {
    final result = BlockMemberResponse._();
    if (changed != null) result.changed = changed;
    return result;
  }

  BlockMemberResponse._();

  factory BlockMemberResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      BlockMemberResponse()..mergeFromBuffer(data, registry);
  factory BlockMemberResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      BlockMemberResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'BlockMemberResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: BlockMemberResponse.$_createMessage)
    ..aOB(1, _omitFieldNames ? '' : 'changed')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  BlockMemberResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  BlockMemberResponse copyWith(void Function(BlockMemberResponse) updates) =>
      super.copyWith((message) => updates(message as BlockMemberResponse))
          as BlockMemberResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core
      .Deprecated('Use BlockMemberResponse() / BlockMemberResponse.new instead')
  static BlockMemberResponse create() => BlockMemberResponse._();
  static $pb.GeneratedMessage $_createMessage() => BlockMemberResponse._();
  @$core.override
  BlockMemberResponse createEmptyInstance() => BlockMemberResponse._();
  @$core.pragma('dart2js:noInline')
  static BlockMemberResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<BlockMemberResponse>(
          BlockMemberResponse.$_createMessage);
  static BlockMemberResponse? _defaultInstance;

  @$pb.TagNumber(1)
  $core.bool get changed => $_getBF(0);
  @$pb.TagNumber(1)
  set changed($core.bool value) => $_setBool(0, value);
  @$pb.TagNumber(1)
  $core.bool hasChanged() => $_has(0);
  @$pb.TagNumber(1)
  void clearChanged() => $_clearField(1);
}

/// Lifts a block.
class UnblockMemberRequest extends $pb.GeneratedMessage {
  factory UnblockMemberRequest({
    $core.String? userId,
  }) {
    final result = UnblockMemberRequest._();
    if (userId != null) result.userId = userId;
    return result;
  }

  UnblockMemberRequest._();

  factory UnblockMemberRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      UnblockMemberRequest()..mergeFromBuffer(data, registry);
  factory UnblockMemberRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      UnblockMemberRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'UnblockMemberRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: UnblockMemberRequest.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'userId')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  UnblockMemberRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  UnblockMemberRequest copyWith(void Function(UnblockMemberRequest) updates) =>
      super.copyWith((message) => updates(message as UnblockMemberRequest))
          as UnblockMemberRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use UnblockMemberRequest() / UnblockMemberRequest.new instead')
  static UnblockMemberRequest create() => UnblockMemberRequest._();
  static $pb.GeneratedMessage $_createMessage() => UnblockMemberRequest._();
  @$core.override
  UnblockMemberRequest createEmptyInstance() => UnblockMemberRequest._();
  @$core.pragma('dart2js:noInline')
  static UnblockMemberRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<UnblockMemberRequest>(
          UnblockMemberRequest.$_createMessage);
  static UnblockMemberRequest? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get userId => $_getSZ(0);
  @$pb.TagNumber(1)
  set userId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasUserId() => $_has(0);
  @$pb.TagNumber(1)
  void clearUserId() => $_clearField(1);
}

/// Whether there was one.
class UnblockMemberResponse extends $pb.GeneratedMessage {
  factory UnblockMemberResponse({
    $core.bool? changed,
  }) {
    final result = UnblockMemberResponse._();
    if (changed != null) result.changed = changed;
    return result;
  }

  UnblockMemberResponse._();

  factory UnblockMemberResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      UnblockMemberResponse()..mergeFromBuffer(data, registry);
  factory UnblockMemberResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      UnblockMemberResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'UnblockMemberResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: UnblockMemberResponse.$_createMessage)
    ..aOB(1, _omitFieldNames ? '' : 'changed')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  UnblockMemberResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  UnblockMemberResponse copyWith(
          void Function(UnblockMemberResponse) updates) =>
      super.copyWith((message) => updates(message as UnblockMemberResponse))
          as UnblockMemberResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use UnblockMemberResponse() / UnblockMemberResponse.new instead')
  static UnblockMemberResponse create() => UnblockMemberResponse._();
  static $pb.GeneratedMessage $_createMessage() => UnblockMemberResponse._();
  @$core.override
  UnblockMemberResponse createEmptyInstance() => UnblockMemberResponse._();
  @$core.pragma('dart2js:noInline')
  static UnblockMemberResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<UnblockMemberResponse>(
          UnblockMemberResponse.$_createMessage);
  static UnblockMemberResponse? _defaultInstance;

  @$pb.TagNumber(1)
  $core.bool get changed => $_getBF(0);
  @$pb.TagNumber(1)
  set changed($core.bool value) => $_setBool(0, value);
  @$pb.TagNumber(1)
  $core.bool hasChanged() => $_has(0);
  @$pb.TagNumber(1)
  void clearChanged() => $_clearField(1);
}

/// Asks whom the caller has blocked.
class ListBlockedRequest extends $pb.GeneratedMessage {
  factory ListBlockedRequest() => ListBlockedRequest._();

  ListBlockedRequest._();

  factory ListBlockedRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ListBlockedRequest()..mergeFromBuffer(data, registry);
  factory ListBlockedRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ListBlockedRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ListBlockedRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: ListBlockedRequest.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ListBlockedRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ListBlockedRequest copyWith(void Function(ListBlockedRequest) updates) =>
      super.copyWith((message) => updates(message as ListBlockedRequest))
          as ListBlockedRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use ListBlockedRequest() / ListBlockedRequest.new instead')
  static ListBlockedRequest create() => ListBlockedRequest._();
  static $pb.GeneratedMessage $_createMessage() => ListBlockedRequest._();
  @$core.override
  ListBlockedRequest createEmptyInstance() => ListBlockedRequest._();
  @$core.pragma('dart2js:noInline')
  static ListBlockedRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<ListBlockedRequest>(
          ListBlockedRequest.$_createMessage);
  static ListBlockedRequest? _defaultInstance;
}

/// Their ids.
class ListBlockedResponse extends $pb.GeneratedMessage {
  factory ListBlockedResponse({
    $core.Iterable<$core.String>? userIds,
  }) {
    final result = ListBlockedResponse._();
    if (userIds != null) result.userIds.addAll(userIds);
    return result;
  }

  ListBlockedResponse._();

  factory ListBlockedResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ListBlockedResponse()..mergeFromBuffer(data, registry);
  factory ListBlockedResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ListBlockedResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ListBlockedResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: ListBlockedResponse.$_createMessage)
    ..pPS(1, _omitFieldNames ? '' : 'userIds')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ListBlockedResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ListBlockedResponse copyWith(void Function(ListBlockedResponse) updates) =>
      super.copyWith((message) => updates(message as ListBlockedResponse))
          as ListBlockedResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core
      .Deprecated('Use ListBlockedResponse() / ListBlockedResponse.new instead')
  static ListBlockedResponse create() => ListBlockedResponse._();
  static $pb.GeneratedMessage $_createMessage() => ListBlockedResponse._();
  @$core.override
  ListBlockedResponse createEmptyInstance() => ListBlockedResponse._();
  @$core.pragma('dart2js:noInline')
  static ListBlockedResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<ListBlockedResponse>(
          ListBlockedResponse.$_createMessage);
  static ListBlockedResponse? _defaultInstance;

  @$pb.TagNumber(1)
  $pb.PbList<$core.String> get userIds => $_getList(0);
}

/// Sets or clears how long a channel's messages last.
class SetDisappearingMessagesRequest extends $pb.GeneratedMessage {
  factory SetDisappearingMessagesRequest({
    $core.String? channelId,
    $core.int? seconds,
  }) {
    final result = SetDisappearingMessagesRequest._();
    if (channelId != null) result.channelId = channelId;
    if (seconds != null) result.seconds = seconds;
    return result;
  }

  SetDisappearingMessagesRequest._();

  factory SetDisappearingMessagesRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SetDisappearingMessagesRequest()..mergeFromBuffer(data, registry);
  factory SetDisappearingMessagesRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SetDisappearingMessagesRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SetDisappearingMessagesRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: SetDisappearingMessagesRequest.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'channelId')
    ..aI(2, _omitFieldNames ? '' : 'seconds', fieldType: $pb.PbFieldType.OU3)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SetDisappearingMessagesRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SetDisappearingMessagesRequest copyWith(
          void Function(SetDisappearingMessagesRequest) updates) =>
      super.copyWith(
              (message) => updates(message as SetDisappearingMessagesRequest))
          as SetDisappearingMessagesRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use SetDisappearingMessagesRequest() / SetDisappearingMessagesRequest.new instead')
  static SetDisappearingMessagesRequest create() =>
      SetDisappearingMessagesRequest._();
  static $pb.GeneratedMessage $_createMessage() =>
      SetDisappearingMessagesRequest._();
  @$core.override
  SetDisappearingMessagesRequest createEmptyInstance() =>
      SetDisappearingMessagesRequest._();
  @$core.pragma('dart2js:noInline')
  static SetDisappearingMessagesRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<SetDisappearingMessagesRequest>(
          SetDisappearingMessagesRequest.$_createMessage);
  static SetDisappearingMessagesRequest? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get channelId => $_getSZ(0);
  @$pb.TagNumber(1)
  set channelId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasChannelId() => $_has(0);
  @$pb.TagNumber(1)
  void clearChannelId() => $_clearField(1);

  /// 0 to stop; otherwise 86400, 604800 or 2419200 (invalid_disappearing_time).
  @$pb.TagNumber(2)
  $core.int get seconds => $_getIZ(1);
  @$pb.TagNumber(2)
  set seconds($core.int value) => $_setUnsignedInt32(1, value);
  @$pb.TagNumber(2)
  $core.bool hasSeconds() => $_has(1);
  @$pb.TagNumber(2)
  void clearSeconds() => $_clearField(2);
}

/// The channel as it now is.
class SetDisappearingMessagesResponse extends $pb.GeneratedMessage {
  factory SetDisappearingMessagesResponse({
    Channel? channel,
  }) {
    final result = SetDisappearingMessagesResponse._();
    if (channel != null) result.channel = channel;
    return result;
  }

  SetDisappearingMessagesResponse._();

  factory SetDisappearingMessagesResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SetDisappearingMessagesResponse()..mergeFromBuffer(data, registry);
  factory SetDisappearingMessagesResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SetDisappearingMessagesResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SetDisappearingMessagesResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: SetDisappearingMessagesResponse.$_createMessage)
    ..aOM<Channel>(1, _omitFieldNames ? '' : 'channel',
        subBuilder: Channel.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SetDisappearingMessagesResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SetDisappearingMessagesResponse copyWith(
          void Function(SetDisappearingMessagesResponse) updates) =>
      super.copyWith(
              (message) => updates(message as SetDisappearingMessagesResponse))
          as SetDisappearingMessagesResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use SetDisappearingMessagesResponse() / SetDisappearingMessagesResponse.new instead')
  static SetDisappearingMessagesResponse create() =>
      SetDisappearingMessagesResponse._();
  static $pb.GeneratedMessage $_createMessage() =>
      SetDisappearingMessagesResponse._();
  @$core.override
  SetDisappearingMessagesResponse createEmptyInstance() =>
      SetDisappearingMessagesResponse._();
  @$core.pragma('dart2js:noInline')
  static SetDisappearingMessagesResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<SetDisappearingMessagesResponse>(
          SetDisappearingMessagesResponse.$_createMessage);
  static SetDisappearingMessagesResponse? _defaultInstance;

  @$pb.TagNumber(1)
  Channel get channel => $_getN(0);
  @$pb.TagNumber(1)
  set channel(Channel value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasChannel() => $_has(0);
  @$pb.TagNumber(1)
  void clearChannel() => $_clearField(1);
  @$pb.TagNumber(1)
  Channel ensureChannel() => $_ensure(0);
}

const $core.bool _omitFieldNames =
    $core.bool.fromEnvironment('protobuf.omit_field_names');
const $core.bool _omitMessageNames =
    $core.bool.fromEnvironment('protobuf.omit_message_names');
