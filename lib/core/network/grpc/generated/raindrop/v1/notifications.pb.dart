// This is a generated file - do not edit.
//
// Generated from raindrop/v1/notifications.proto.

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

import 'notifications.pbenum.dart';

export 'package:protobuf/protobuf.dart' show GeneratedMessageGenericExtensions;

export 'notifications.pbenum.dart';

/// A place in a channel's timeline. Timelines are ordered by sent_at, then by message_id as text, so
/// positions are compared in that order and never by id alone.
class MessagePosition extends $pb.GeneratedMessage {
  factory MessagePosition({
    $1.Timestamp? sentAt,
    $core.String? messageId,
  }) {
    final result = MessagePosition._();
    if (sentAt != null) result.sentAt = sentAt;
    if (messageId != null) result.messageId = messageId;
    return result;
  }

  MessagePosition._();

  factory MessagePosition.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      MessagePosition()..mergeFromBuffer(data, registry);
  factory MessagePosition.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      MessagePosition()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'MessagePosition',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: MessagePosition.$_createMessage)
    ..aOM<$1.Timestamp>(1, _omitFieldNames ? '' : 'sentAt',
        subBuilder: $1.Timestamp.$_createMessage)
    ..aOS(2, _omitFieldNames ? '' : 'messageId')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  MessagePosition clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  MessagePosition copyWith(void Function(MessagePosition) updates) =>
      super.copyWith((message) => updates(message as MessagePosition))
          as MessagePosition;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use MessagePosition() / MessagePosition.new instead')
  static MessagePosition create() => MessagePosition._();
  static $pb.GeneratedMessage $_createMessage() => MessagePosition._();
  @$core.override
  MessagePosition createEmptyInstance() => MessagePosition._();
  @$core.pragma('dart2js:noInline')
  static MessagePosition getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<MessagePosition>(
          MessagePosition.$_createMessage);
  static MessagePosition? _defaultInstance;

  @$pb.TagNumber(1)
  $1.Timestamp get sentAt => $_getN(0);
  @$pb.TagNumber(1)
  set sentAt($1.Timestamp value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasSentAt() => $_has(0);
  @$pb.TagNumber(1)
  void clearSentAt() => $_clearField(1);
  @$pb.TagNumber(1)
  $1.Timestamp ensureSentAt() => $_ensure(0);

  /// Empty for a marker that no message set: the account had read everything before sent_at (the time
  /// it first joined the server).
  @$pb.TagNumber(2)
  $core.String get messageId => $_getSZ(1);
  @$pb.TagNumber(2)
  set messageId($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasMessageId() => $_has(1);
  @$pb.TagNumber(2)
  void clearMessageId() => $_clearField(2);
}

enum NotificationScope_Scope { channelId, server, notSet }

/// What a mute covers.
class NotificationScope extends $pb.GeneratedMessage {
  factory NotificationScope({
    $core.String? channelId,
    ServerScope? server,
  }) {
    final result = NotificationScope._();
    if (channelId != null) result.channelId = channelId;
    if (server != null) result.server = server;
    return result;
  }

  NotificationScope._();

  factory NotificationScope.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      NotificationScope()..mergeFromBuffer(data, registry);
  factory NotificationScope.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      NotificationScope()..mergeFromJson(json, registry);

  static const $core.Map<$core.int, NotificationScope_Scope>
      _NotificationScope_ScopeByTag = {
    1: NotificationScope_Scope.channelId,
    2: NotificationScope_Scope.server,
    0: NotificationScope_Scope.notSet
  };
  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'NotificationScope',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: NotificationScope.$_createMessage)
    ..oo(0, [1, 2])
    ..aOS(1, _omitFieldNames ? '' : 'channelId')
    ..aOM<ServerScope>(2, _omitFieldNames ? '' : 'server',
        subBuilder: ServerScope.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  NotificationScope clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  NotificationScope copyWith(void Function(NotificationScope) updates) =>
      super.copyWith((message) => updates(message as NotificationScope))
          as NotificationScope;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use NotificationScope() / NotificationScope.new instead')
  static NotificationScope create() => NotificationScope._();
  static $pb.GeneratedMessage $_createMessage() => NotificationScope._();
  @$core.override
  NotificationScope createEmptyInstance() => NotificationScope._();
  @$core.pragma('dart2js:noInline')
  static NotificationScope getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<NotificationScope>(
          NotificationScope.$_createMessage);
  static NotificationScope? _defaultInstance;

  @$pb.TagNumber(1)
  @$pb.TagNumber(2)
  NotificationScope_Scope whichScope() =>
      _NotificationScope_ScopeByTag[$_whichOneof(0)]!;
  @$pb.TagNumber(1)
  @$pb.TagNumber(2)
  void clearScope() => $_clearField($_whichOneof(0));

  @$pb.TagNumber(1)
  $core.String get channelId => $_getSZ(0);
  @$pb.TagNumber(1)
  set channelId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasChannelId() => $_has(0);
  @$pb.TagNumber(1)
  void clearChannelId() => $_clearField(1);

  @$pb.TagNumber(2)
  ServerScope get server => $_getN(1);
  @$pb.TagNumber(2)
  set server(ServerScope value) => $_setField(2, value);
  @$pb.TagNumber(2)
  $core.bool hasServer() => $_has(1);
  @$pb.TagNumber(2)
  void clearServer() => $_clearField(2);
  @$pb.TagNumber(2)
  ServerScope ensureServer() => $_ensure(1);
}

/// The whole server: every channel in it, including ones created later.
class ServerScope extends $pb.GeneratedMessage {
  factory ServerScope() => ServerScope._();

  ServerScope._();

  factory ServerScope.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ServerScope()..mergeFromBuffer(data, registry);
  factory ServerScope.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ServerScope()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ServerScope',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: ServerScope.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ServerScope clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ServerScope copyWith(void Function(ServerScope) updates) =>
      super.copyWith((message) => updates(message as ServerScope))
          as ServerScope;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use ServerScope() / ServerScope.new instead')
  static ServerScope create() => ServerScope._();
  static $pb.GeneratedMessage $_createMessage() => ServerScope._();
  @$core.override
  ServerScope createEmptyInstance() => ServerScope._();
  @$core.pragma('dart2js:noInline')
  static ServerScope getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<ServerScope>(
          ServerScope.$_createMessage);
  static ServerScope? _defaultInstance;
}

/// A mute in force.
class Mute extends $pb.GeneratedMessage {
  factory Mute({
    $1.Timestamp? until,
  }) {
    final result = Mute._();
    if (until != null) result.until = until;
    return result;
  }

  Mute._();

  factory Mute.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Mute()..mergeFromBuffer(data, registry);
  factory Mute.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Mute()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'Mute',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: Mute.$_createMessage)
    ..aOM<$1.Timestamp>(1, _omitFieldNames ? '' : 'until',
        subBuilder: $1.Timestamp.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Mute clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Mute copyWith(void Function(Mute) updates) =>
      super.copyWith((message) => updates(message as Mute)) as Mute;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use Mute() / Mute.new instead')
  static Mute create() => Mute._();
  static $pb.GeneratedMessage $_createMessage() => Mute._();
  @$core.override
  Mute createEmptyInstance() => Mute._();
  @$core.pragma('dart2js:noInline')
  static Mute getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<Mute>(Mute.$_createMessage);
  static Mute? _defaultInstance;

  /// When it ends, by the server's clock; absent: until it is turned off.
  @$pb.TagNumber(1)
  $1.Timestamp get until => $_getN(0);
  @$pb.TagNumber(1)
  set until($1.Timestamp value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasUntil() => $_has(0);
  @$pb.TagNumber(1)
  void clearUntil() => $_clearField(1);
  @$pb.TagNumber(1)
  $1.Timestamp ensureUntil() => $_ensure(0);
}

/// One channel, as the caller's notifications see it.
class ChannelNotificationState extends $pb.GeneratedMessage {
  factory ChannelNotificationState({
    $core.String? channelId,
    MessagePosition? latest,
    MessagePosition? readUpTo,
    Mute? mute,
  }) {
    final result = ChannelNotificationState._();
    if (channelId != null) result.channelId = channelId;
    if (latest != null) result.latest = latest;
    if (readUpTo != null) result.readUpTo = readUpTo;
    if (mute != null) result.mute = mute;
    return result;
  }

  ChannelNotificationState._();

  factory ChannelNotificationState.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ChannelNotificationState()..mergeFromBuffer(data, registry);
  factory ChannelNotificationState.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ChannelNotificationState()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ChannelNotificationState',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: ChannelNotificationState.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'channelId')
    ..aOM<MessagePosition>(2, _omitFieldNames ? '' : 'latest',
        subBuilder: MessagePosition.$_createMessage)
    ..aOM<MessagePosition>(3, _omitFieldNames ? '' : 'readUpTo',
        subBuilder: MessagePosition.$_createMessage)
    ..aOM<Mute>(4, _omitFieldNames ? '' : 'mute',
        subBuilder: Mute.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ChannelNotificationState clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ChannelNotificationState copyWith(
          void Function(ChannelNotificationState) updates) =>
      super.copyWith((message) => updates(message as ChannelNotificationState))
          as ChannelNotificationState;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use ChannelNotificationState() / ChannelNotificationState.new instead')
  static ChannelNotificationState create() => ChannelNotificationState._();
  static $pb.GeneratedMessage $_createMessage() => ChannelNotificationState._();
  @$core.override
  ChannelNotificationState createEmptyInstance() =>
      ChannelNotificationState._();
  @$core.pragma('dart2js:noInline')
  static ChannelNotificationState getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<ChannelNotificationState>(
          ChannelNotificationState.$_createMessage);
  static ChannelNotificationState? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get channelId => $_getSZ(0);
  @$pb.TagNumber(1)
  set channelId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasChannelId() => $_has(0);
  @$pb.TagNumber(1)
  void clearChannelId() => $_clearField(1);

  /// The newest message in the channel that the caller did not write and that is not deleted; absent
  /// when there is none.
  @$pb.TagNumber(2)
  MessagePosition get latest => $_getN(1);
  @$pb.TagNumber(2)
  set latest(MessagePosition value) => $_setField(2, value);
  @$pb.TagNumber(2)
  $core.bool hasLatest() => $_has(1);
  @$pb.TagNumber(2)
  void clearLatest() => $_clearField(2);
  @$pb.TagNumber(2)
  MessagePosition ensureLatest() => $_ensure(1);

  /// Everything up to here has been read. The channel is unread when latest is after it.
  @$pb.TagNumber(3)
  MessagePosition get readUpTo => $_getN(2);
  @$pb.TagNumber(3)
  set readUpTo(MessagePosition value) => $_setField(3, value);
  @$pb.TagNumber(3)
  $core.bool hasReadUpTo() => $_has(2);
  @$pb.TagNumber(3)
  void clearReadUpTo() => $_clearField(3);
  @$pb.TagNumber(3)
  MessagePosition ensureReadUpTo() => $_ensure(2);

  /// Absent: not muted. A mute that has ended is absent.
  @$pb.TagNumber(4)
  Mute get mute => $_getN(3);
  @$pb.TagNumber(4)
  set mute(Mute value) => $_setField(4, value);
  @$pb.TagNumber(4)
  $core.bool hasMute() => $_has(3);
  @$pb.TagNumber(4)
  void clearMute() => $_clearField(4);
  @$pb.TagNumber(4)
  Mute ensureMute() => $_ensure(3);
}

/// One read marker that moved.
class ReadMarker extends $pb.GeneratedMessage {
  factory ReadMarker({
    $core.String? channelId,
    MessagePosition? readUpTo,
  }) {
    final result = ReadMarker._();
    if (channelId != null) result.channelId = channelId;
    if (readUpTo != null) result.readUpTo = readUpTo;
    return result;
  }

  ReadMarker._();

  factory ReadMarker.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ReadMarker()..mergeFromBuffer(data, registry);
  factory ReadMarker.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ReadMarker()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ReadMarker',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: ReadMarker.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'channelId')
    ..aOM<MessagePosition>(2, _omitFieldNames ? '' : 'readUpTo',
        subBuilder: MessagePosition.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ReadMarker clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ReadMarker copyWith(void Function(ReadMarker) updates) =>
      super.copyWith((message) => updates(message as ReadMarker)) as ReadMarker;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use ReadMarker() / ReadMarker.new instead')
  static ReadMarker create() => ReadMarker._();
  static $pb.GeneratedMessage $_createMessage() => ReadMarker._();
  @$core.override
  ReadMarker createEmptyInstance() => ReadMarker._();
  @$core.pragma('dart2js:noInline')
  static ReadMarker getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<ReadMarker>(ReadMarker.$_createMessage);
  static ReadMarker? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get channelId => $_getSZ(0);
  @$pb.TagNumber(1)
  set channelId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasChannelId() => $_has(0);
  @$pb.TagNumber(1)
  void clearChannelId() => $_clearField(1);

  @$pb.TagNumber(2)
  MessagePosition get readUpTo => $_getN(1);
  @$pb.TagNumber(2)
  set readUpTo(MessagePosition value) => $_setField(2, value);
  @$pb.TagNumber(2)
  $core.bool hasReadUpTo() => $_has(1);
  @$pb.TagNumber(2)
  void clearReadUpTo() => $_clearField(2);
  @$pb.TagNumber(2)
  MessagePosition ensureReadUpTo() => $_ensure(1);
}

/// Asks for the caller's state.
class GetNotificationStateRequest extends $pb.GeneratedMessage {
  factory GetNotificationStateRequest() => GetNotificationStateRequest._();

  GetNotificationStateRequest._();

  factory GetNotificationStateRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GetNotificationStateRequest()..mergeFromBuffer(data, registry);
  factory GetNotificationStateRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GetNotificationStateRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'GetNotificationStateRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: GetNotificationStateRequest.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GetNotificationStateRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GetNotificationStateRequest copyWith(
          void Function(GetNotificationStateRequest) updates) =>
      super.copyWith(
              (message) => updates(message as GetNotificationStateRequest))
          as GetNotificationStateRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use GetNotificationStateRequest() / GetNotificationStateRequest.new instead')
  static GetNotificationStateRequest create() =>
      GetNotificationStateRequest._();
  static $pb.GeneratedMessage $_createMessage() =>
      GetNotificationStateRequest._();
  @$core.override
  GetNotificationStateRequest createEmptyInstance() =>
      GetNotificationStateRequest._();
  @$core.pragma('dart2js:noInline')
  static GetNotificationStateRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<GetNotificationStateRequest>(
          GetNotificationStateRequest.$_createMessage);
  static GetNotificationStateRequest? _defaultInstance;
}

/// The caller's state.
class GetNotificationStateResponse extends $pb.GeneratedMessage {
  factory GetNotificationStateResponse({
    Mute? serverMute,
    $core.Iterable<ChannelNotificationState>? channels,
  }) {
    final result = GetNotificationStateResponse._();
    if (serverMute != null) result.serverMute = serverMute;
    if (channels != null) result.channels.addAll(channels);
    return result;
  }

  GetNotificationStateResponse._();

  factory GetNotificationStateResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GetNotificationStateResponse()..mergeFromBuffer(data, registry);
  factory GetNotificationStateResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GetNotificationStateResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'GetNotificationStateResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: GetNotificationStateResponse.$_createMessage)
    ..aOM<Mute>(1, _omitFieldNames ? '' : 'serverMute',
        subBuilder: Mute.$_createMessage)
    ..pPM<ChannelNotificationState>(2, _omitFieldNames ? '' : 'channels',
        subBuilder: ChannelNotificationState.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GetNotificationStateResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GetNotificationStateResponse copyWith(
          void Function(GetNotificationStateResponse) updates) =>
      super.copyWith(
              (message) => updates(message as GetNotificationStateResponse))
          as GetNotificationStateResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use GetNotificationStateResponse() / GetNotificationStateResponse.new instead')
  static GetNotificationStateResponse create() =>
      GetNotificationStateResponse._();
  static $pb.GeneratedMessage $_createMessage() =>
      GetNotificationStateResponse._();
  @$core.override
  GetNotificationStateResponse createEmptyInstance() =>
      GetNotificationStateResponse._();
  @$core.pragma('dart2js:noInline')
  static GetNotificationStateResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<GetNotificationStateResponse>(
          GetNotificationStateResponse.$_createMessage);
  static GetNotificationStateResponse? _defaultInstance;

  /// The whole server's mute; absent: not muted. A channel is quiet while either it or the server is
  /// muted.
  @$pb.TagNumber(1)
  Mute get serverMute => $_getN(0);
  @$pb.TagNumber(1)
  set serverMute(Mute value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasServerMute() => $_has(0);
  @$pb.TagNumber(1)
  void clearServerMute() => $_clearField(1);
  @$pb.TagNumber(1)
  Mute ensureServerMute() => $_ensure(0);

  /// Every channel the caller can see.
  @$pb.TagNumber(2)
  $pb.PbList<ChannelNotificationState> get channels => $_getList(1);
}

/// Marks a channel read up to a message.
class MarkChannelReadRequest extends $pb.GeneratedMessage {
  factory MarkChannelReadRequest({
    $core.String? channelId,
    $core.String? messageId,
  }) {
    final result = MarkChannelReadRequest._();
    if (channelId != null) result.channelId = channelId;
    if (messageId != null) result.messageId = messageId;
    return result;
  }

  MarkChannelReadRequest._();

  factory MarkChannelReadRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      MarkChannelReadRequest()..mergeFromBuffer(data, registry);
  factory MarkChannelReadRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      MarkChannelReadRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'MarkChannelReadRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: MarkChannelReadRequest.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'channelId')
    ..aOS(2, _omitFieldNames ? '' : 'messageId')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  MarkChannelReadRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  MarkChannelReadRequest copyWith(
          void Function(MarkChannelReadRequest) updates) =>
      super.copyWith((message) => updates(message as MarkChannelReadRequest))
          as MarkChannelReadRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use MarkChannelReadRequest() / MarkChannelReadRequest.new instead')
  static MarkChannelReadRequest create() => MarkChannelReadRequest._();
  static $pb.GeneratedMessage $_createMessage() => MarkChannelReadRequest._();
  @$core.override
  MarkChannelReadRequest createEmptyInstance() => MarkChannelReadRequest._();
  @$core.pragma('dart2js:noInline')
  static MarkChannelReadRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<MarkChannelReadRequest>(
          MarkChannelReadRequest.$_createMessage);
  static MarkChannelReadRequest? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get channelId => $_getSZ(0);
  @$pb.TagNumber(1)
  set channelId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasChannelId() => $_has(0);
  @$pb.TagNumber(1)
  void clearChannelId() => $_clearField(1);

  /// A message in that channel; its position is the server's, so a client never sends a time.
  @$pb.TagNumber(2)
  $core.String get messageId => $_getSZ(1);
  @$pb.TagNumber(2)
  set messageId($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasMessageId() => $_has(1);
  @$pb.TagNumber(2)
  void clearMessageId() => $_clearField(2);
}

/// The marker as it is now, which may be later than the message asked for.
class MarkChannelReadResponse extends $pb.GeneratedMessage {
  factory MarkChannelReadResponse({
    ReadMarker? marker,
  }) {
    final result = MarkChannelReadResponse._();
    if (marker != null) result.marker = marker;
    return result;
  }

  MarkChannelReadResponse._();

  factory MarkChannelReadResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      MarkChannelReadResponse()..mergeFromBuffer(data, registry);
  factory MarkChannelReadResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      MarkChannelReadResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'MarkChannelReadResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: MarkChannelReadResponse.$_createMessage)
    ..aOM<ReadMarker>(1, _omitFieldNames ? '' : 'marker',
        subBuilder: ReadMarker.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  MarkChannelReadResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  MarkChannelReadResponse copyWith(
          void Function(MarkChannelReadResponse) updates) =>
      super.copyWith((message) => updates(message as MarkChannelReadResponse))
          as MarkChannelReadResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use MarkChannelReadResponse() / MarkChannelReadResponse.new instead')
  static MarkChannelReadResponse create() => MarkChannelReadResponse._();
  static $pb.GeneratedMessage $_createMessage() => MarkChannelReadResponse._();
  @$core.override
  MarkChannelReadResponse createEmptyInstance() => MarkChannelReadResponse._();
  @$core.pragma('dart2js:noInline')
  static MarkChannelReadResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<MarkChannelReadResponse>(
          MarkChannelReadResponse.$_createMessage);
  static MarkChannelReadResponse? _defaultInstance;

  @$pb.TagNumber(1)
  ReadMarker get marker => $_getN(0);
  @$pb.TagNumber(1)
  set marker(ReadMarker value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasMarker() => $_has(0);
  @$pb.TagNumber(1)
  void clearMarker() => $_clearField(1);
  @$pb.TagNumber(1)
  ReadMarker ensureMarker() => $_ensure(0);
}

/// Marks every channel the caller can see read.
class MarkServerReadRequest extends $pb.GeneratedMessage {
  factory MarkServerReadRequest() => MarkServerReadRequest._();

  MarkServerReadRequest._();

  factory MarkServerReadRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      MarkServerReadRequest()..mergeFromBuffer(data, registry);
  factory MarkServerReadRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      MarkServerReadRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'MarkServerReadRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: MarkServerReadRequest.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  MarkServerReadRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  MarkServerReadRequest copyWith(
          void Function(MarkServerReadRequest) updates) =>
      super.copyWith((message) => updates(message as MarkServerReadRequest))
          as MarkServerReadRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use MarkServerReadRequest() / MarkServerReadRequest.new instead')
  static MarkServerReadRequest create() => MarkServerReadRequest._();
  static $pb.GeneratedMessage $_createMessage() => MarkServerReadRequest._();
  @$core.override
  MarkServerReadRequest createEmptyInstance() => MarkServerReadRequest._();
  @$core.pragma('dart2js:noInline')
  static MarkServerReadRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<MarkServerReadRequest>(
          MarkServerReadRequest.$_createMessage);
  static MarkServerReadRequest? _defaultInstance;
}

/// Every marker that moved.
class MarkServerReadResponse extends $pb.GeneratedMessage {
  factory MarkServerReadResponse({
    $core.Iterable<ReadMarker>? markers,
  }) {
    final result = MarkServerReadResponse._();
    if (markers != null) result.markers.addAll(markers);
    return result;
  }

  MarkServerReadResponse._();

  factory MarkServerReadResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      MarkServerReadResponse()..mergeFromBuffer(data, registry);
  factory MarkServerReadResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      MarkServerReadResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'MarkServerReadResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: MarkServerReadResponse.$_createMessage)
    ..pPM<ReadMarker>(1, _omitFieldNames ? '' : 'markers',
        subBuilder: ReadMarker.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  MarkServerReadResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  MarkServerReadResponse copyWith(
          void Function(MarkServerReadResponse) updates) =>
      super.copyWith((message) => updates(message as MarkServerReadResponse))
          as MarkServerReadResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use MarkServerReadResponse() / MarkServerReadResponse.new instead')
  static MarkServerReadResponse create() => MarkServerReadResponse._();
  static $pb.GeneratedMessage $_createMessage() => MarkServerReadResponse._();
  @$core.override
  MarkServerReadResponse createEmptyInstance() => MarkServerReadResponse._();
  @$core.pragma('dart2js:noInline')
  static MarkServerReadResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<MarkServerReadResponse>(
          MarkServerReadResponse.$_createMessage);
  static MarkServerReadResponse? _defaultInstance;

  @$pb.TagNumber(1)
  $pb.PbList<ReadMarker> get markers => $_getList(0);
}

/// Sets or clears a mute.
class SetMuteRequest extends $pb.GeneratedMessage {
  factory SetMuteRequest({
    NotificationScope? scope,
    Mute? mute,
  }) {
    final result = SetMuteRequest._();
    if (scope != null) result.scope = scope;
    if (mute != null) result.mute = mute;
    return result;
  }

  SetMuteRequest._();

  factory SetMuteRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SetMuteRequest()..mergeFromBuffer(data, registry);
  factory SetMuteRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SetMuteRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SetMuteRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: SetMuteRequest.$_createMessage)
    ..aOM<NotificationScope>(1, _omitFieldNames ? '' : 'scope',
        subBuilder: NotificationScope.$_createMessage)
    ..aOM<Mute>(2, _omitFieldNames ? '' : 'mute',
        subBuilder: Mute.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SetMuteRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SetMuteRequest copyWith(void Function(SetMuteRequest) updates) =>
      super.copyWith((message) => updates(message as SetMuteRequest))
          as SetMuteRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use SetMuteRequest() / SetMuteRequest.new instead')
  static SetMuteRequest create() => SetMuteRequest._();
  static $pb.GeneratedMessage $_createMessage() => SetMuteRequest._();
  @$core.override
  SetMuteRequest createEmptyInstance() => SetMuteRequest._();
  @$core.pragma('dart2js:noInline')
  static SetMuteRequest getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<SetMuteRequest>(
          SetMuteRequest.$_createMessage);
  static SetMuteRequest? _defaultInstance;

  @$pb.TagNumber(1)
  NotificationScope get scope => $_getN(0);
  @$pb.TagNumber(1)
  set scope(NotificationScope value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasScope() => $_has(0);
  @$pb.TagNumber(1)
  void clearScope() => $_clearField(1);
  @$pb.TagNumber(1)
  NotificationScope ensureScope() => $_ensure(0);

  /// Absent: unmute. An until that has already passed is refused with invalid_mute.
  @$pb.TagNumber(2)
  Mute get mute => $_getN(1);
  @$pb.TagNumber(2)
  set mute(Mute value) => $_setField(2, value);
  @$pb.TagNumber(2)
  $core.bool hasMute() => $_has(1);
  @$pb.TagNumber(2)
  void clearMute() => $_clearField(2);
  @$pb.TagNumber(2)
  Mute ensureMute() => $_ensure(1);
}

/// The mute as it is now.
class SetMuteResponse extends $pb.GeneratedMessage {
  factory SetMuteResponse({
    NotificationScope? scope,
    Mute? mute,
  }) {
    final result = SetMuteResponse._();
    if (scope != null) result.scope = scope;
    if (mute != null) result.mute = mute;
    return result;
  }

  SetMuteResponse._();

  factory SetMuteResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SetMuteResponse()..mergeFromBuffer(data, registry);
  factory SetMuteResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SetMuteResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SetMuteResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: SetMuteResponse.$_createMessage)
    ..aOM<NotificationScope>(1, _omitFieldNames ? '' : 'scope',
        subBuilder: NotificationScope.$_createMessage)
    ..aOM<Mute>(2, _omitFieldNames ? '' : 'mute',
        subBuilder: Mute.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SetMuteResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SetMuteResponse copyWith(void Function(SetMuteResponse) updates) =>
      super.copyWith((message) => updates(message as SetMuteResponse))
          as SetMuteResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use SetMuteResponse() / SetMuteResponse.new instead')
  static SetMuteResponse create() => SetMuteResponse._();
  static $pb.GeneratedMessage $_createMessage() => SetMuteResponse._();
  @$core.override
  SetMuteResponse createEmptyInstance() => SetMuteResponse._();
  @$core.pragma('dart2js:noInline')
  static SetMuteResponse getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<SetMuteResponse>(
          SetMuteResponse.$_createMessage);
  static SetMuteResponse? _defaultInstance;

  @$pb.TagNumber(1)
  NotificationScope get scope => $_getN(0);
  @$pb.TagNumber(1)
  set scope(NotificationScope value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasScope() => $_has(0);
  @$pb.TagNumber(1)
  void clearScope() => $_clearField(1);
  @$pb.TagNumber(1)
  NotificationScope ensureScope() => $_ensure(0);

  @$pb.TagNumber(2)
  Mute get mute => $_getN(1);
  @$pb.TagNumber(2)
  set mute(Mute value) => $_setField(2, value);
  @$pb.TagNumber(2)
  $core.bool hasMute() => $_has(1);
  @$pb.TagNumber(2)
  void clearMute() => $_clearField(2);
  @$pb.TagNumber(2)
  Mute ensureMute() => $_ensure(1);
}

/// Registers this device for pushes.
class RegisterPushTargetRequest extends $pb.GeneratedMessage {
  factory RegisterPushTargetRequest({
    PushPlatform? platform,
    $core.String? gatewayToken,
    $core.List<$core.int>? payloadKey,
    $core.String? tag,
  }) {
    final result = RegisterPushTargetRequest._();
    if (platform != null) result.platform = platform;
    if (gatewayToken != null) result.gatewayToken = gatewayToken;
    if (payloadKey != null) result.payloadKey = payloadKey;
    if (tag != null) result.tag = tag;
    return result;
  }

  RegisterPushTargetRequest._();

  factory RegisterPushTargetRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RegisterPushTargetRequest()..mergeFromBuffer(data, registry);
  factory RegisterPushTargetRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RegisterPushTargetRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'RegisterPushTargetRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: RegisterPushTargetRequest.$_createMessage)
    ..aE<PushPlatform>(1, _omitFieldNames ? '' : 'platform',
        enumValues: PushPlatform.values)
    ..aOS(2, _omitFieldNames ? '' : 'gatewayToken')
    ..a<$core.List<$core.int>>(
        3, _omitFieldNames ? '' : 'payloadKey', $pb.PbFieldType.OY)
    ..aOS(4, _omitFieldNames ? '' : 'tag')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RegisterPushTargetRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RegisterPushTargetRequest copyWith(
          void Function(RegisterPushTargetRequest) updates) =>
      super.copyWith((message) => updates(message as RegisterPushTargetRequest))
          as RegisterPushTargetRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use RegisterPushTargetRequest() / RegisterPushTargetRequest.new instead')
  static RegisterPushTargetRequest create() => RegisterPushTargetRequest._();
  static $pb.GeneratedMessage $_createMessage() =>
      RegisterPushTargetRequest._();
  @$core.override
  RegisterPushTargetRequest createEmptyInstance() =>
      RegisterPushTargetRequest._();
  @$core.pragma('dart2js:noInline')
  static RegisterPushTargetRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<RegisterPushTargetRequest>(
          RegisterPushTargetRequest.$_createMessage);
  static RegisterPushTargetRequest? _defaultInstance;

  @$pb.TagNumber(1)
  PushPlatform get platform => $_getN(0);
  @$pb.TagNumber(1)
  set platform(PushPlatform value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasPlatform() => $_has(0);
  @$pb.TagNumber(1)
  void clearPlatform() => $_clearField(1);

  /// What the push gateway (GetServerInfoResponse.push_gateway_url) returned when the device
  /// registered with it. Opaque to this server, which never sees the device's APNs or FCM token.
  @$pb.TagNumber(2)
  $core.String get gatewayToken => $_getSZ(1);
  @$pb.TagNumber(2)
  set gatewayToken($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasGatewayToken() => $_has(1);
  @$pb.TagNumber(2)
  void clearGatewayToken() => $_clearField(2);

  /// 32 bytes, AES-256-GCM. The server encrypts every push to this device with it, so the gateway,
  /// Apple and Google see none of what a push says.
  @$pb.TagNumber(3)
  $core.List<$core.int> get payloadKey => $_getN(2);
  @$pb.TagNumber(3)
  set payloadKey($core.List<$core.int> value) => $_setBytes(2, value);
  @$pb.TagNumber(3)
  $core.bool hasPayloadKey() => $_has(2);
  @$pb.TagNumber(3)
  void clearPayloadKey() => $_clearField(3);

  /// Up to 64 characters the device chooses, echoed in every push, so a device signed in to several
  /// servers knows which one a push came from.
  @$pb.TagNumber(4)
  $core.String get tag => $_getSZ(3);
  @$pb.TagNumber(4)
  set tag($core.String value) => $_setString(3, value);
  @$pb.TagNumber(4)
  $core.bool hasTag() => $_has(3);
  @$pb.TagNumber(4)
  void clearTag() => $_clearField(4);
}

/// Registered.
class RegisterPushTargetResponse extends $pb.GeneratedMessage {
  factory RegisterPushTargetResponse() => RegisterPushTargetResponse._();

  RegisterPushTargetResponse._();

  factory RegisterPushTargetResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RegisterPushTargetResponse()..mergeFromBuffer(data, registry);
  factory RegisterPushTargetResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RegisterPushTargetResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'RegisterPushTargetResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: RegisterPushTargetResponse.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RegisterPushTargetResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RegisterPushTargetResponse copyWith(
          void Function(RegisterPushTargetResponse) updates) =>
      super.copyWith(
              (message) => updates(message as RegisterPushTargetResponse))
          as RegisterPushTargetResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use RegisterPushTargetResponse() / RegisterPushTargetResponse.new instead')
  static RegisterPushTargetResponse create() => RegisterPushTargetResponse._();
  static $pb.GeneratedMessage $_createMessage() =>
      RegisterPushTargetResponse._();
  @$core.override
  RegisterPushTargetResponse createEmptyInstance() =>
      RegisterPushTargetResponse._();
  @$core.pragma('dart2js:noInline')
  static RegisterPushTargetResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<RegisterPushTargetResponse>(
          RegisterPushTargetResponse.$_createMessage);
  static RegisterPushTargetResponse? _defaultInstance;
}

/// Unregisters this device.
class UnregisterPushTargetRequest extends $pb.GeneratedMessage {
  factory UnregisterPushTargetRequest() => UnregisterPushTargetRequest._();

  UnregisterPushTargetRequest._();

  factory UnregisterPushTargetRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      UnregisterPushTargetRequest()..mergeFromBuffer(data, registry);
  factory UnregisterPushTargetRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      UnregisterPushTargetRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'UnregisterPushTargetRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: UnregisterPushTargetRequest.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  UnregisterPushTargetRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  UnregisterPushTargetRequest copyWith(
          void Function(UnregisterPushTargetRequest) updates) =>
      super.copyWith(
              (message) => updates(message as UnregisterPushTargetRequest))
          as UnregisterPushTargetRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use UnregisterPushTargetRequest() / UnregisterPushTargetRequest.new instead')
  static UnregisterPushTargetRequest create() =>
      UnregisterPushTargetRequest._();
  static $pb.GeneratedMessage $_createMessage() =>
      UnregisterPushTargetRequest._();
  @$core.override
  UnregisterPushTargetRequest createEmptyInstance() =>
      UnregisterPushTargetRequest._();
  @$core.pragma('dart2js:noInline')
  static UnregisterPushTargetRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<UnregisterPushTargetRequest>(
          UnregisterPushTargetRequest.$_createMessage);
  static UnregisterPushTargetRequest? _defaultInstance;
}

/// Unregistered, or never was.
class UnregisterPushTargetResponse extends $pb.GeneratedMessage {
  factory UnregisterPushTargetResponse() => UnregisterPushTargetResponse._();

  UnregisterPushTargetResponse._();

  factory UnregisterPushTargetResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      UnregisterPushTargetResponse()..mergeFromBuffer(data, registry);
  factory UnregisterPushTargetResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      UnregisterPushTargetResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'UnregisterPushTargetResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: UnregisterPushTargetResponse.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  UnregisterPushTargetResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  UnregisterPushTargetResponse copyWith(
          void Function(UnregisterPushTargetResponse) updates) =>
      super.copyWith(
              (message) => updates(message as UnregisterPushTargetResponse))
          as UnregisterPushTargetResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use UnregisterPushTargetResponse() / UnregisterPushTargetResponse.new instead')
  static UnregisterPushTargetResponse create() =>
      UnregisterPushTargetResponse._();
  static $pb.GeneratedMessage $_createMessage() =>
      UnregisterPushTargetResponse._();
  @$core.override
  UnregisterPushTargetResponse createEmptyInstance() =>
      UnregisterPushTargetResponse._();
  @$core.pragma('dart2js:noInline')
  static UnregisterPushTargetResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<UnregisterPushTargetResponse>(
          UnregisterPushTargetResponse.$_createMessage);
  static UnregisterPushTargetResponse? _defaultInstance;
}

enum PushPayload_Kind { message, clear_2, notSet }

/// The plaintext of an encrypted push, in the proto3 JSON mapping (lowerCamelCase names, RFC 3339
/// times) so the phones' own push handlers can read it without a protobuf runtime. It is encrypted
/// with AES-256-GCM under the device's payload_key and sent as nonce (12 bytes) ‖ ciphertext ‖ tag
/// (16 bytes), with no associated data. Only devices decode it; nothing on the wire carries it
/// unencrypted.
class PushPayload extends $pb.GeneratedMessage {
  factory PushPayload({
    PushMessage? message,
    PushClear? clear_2,
    $core.String? tag,
  }) {
    final result = PushPayload._();
    if (message != null) result.message = message;
    if (clear_2 != null) result.clear_2 = clear_2;
    if (tag != null) result.tag = tag;
    return result;
  }

  PushPayload._();

  factory PushPayload.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      PushPayload()..mergeFromBuffer(data, registry);
  factory PushPayload.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      PushPayload()..mergeFromJson(json, registry);

  static const $core.Map<$core.int, PushPayload_Kind> _PushPayload_KindByTag = {
    1: PushPayload_Kind.message,
    2: PushPayload_Kind.clear_2,
    0: PushPayload_Kind.notSet
  };
  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'PushPayload',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: PushPayload.$_createMessage)
    ..oo(0, [1, 2])
    ..aOM<PushMessage>(1, _omitFieldNames ? '' : 'message',
        subBuilder: PushMessage.$_createMessage)
    ..aOM<PushClear>(2, _omitFieldNames ? '' : 'clear',
        subBuilder: PushClear.$_createMessage)
    ..aOS(3, _omitFieldNames ? '' : 'tag')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PushPayload clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PushPayload copyWith(void Function(PushPayload) updates) =>
      super.copyWith((message) => updates(message as PushPayload))
          as PushPayload;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use PushPayload() / PushPayload.new instead')
  static PushPayload create() => PushPayload._();
  static $pb.GeneratedMessage $_createMessage() => PushPayload._();
  @$core.override
  PushPayload createEmptyInstance() => PushPayload._();
  @$core.pragma('dart2js:noInline')
  static PushPayload getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<PushPayload>(
          PushPayload.$_createMessage);
  static PushPayload? _defaultInstance;

  @$pb.TagNumber(1)
  @$pb.TagNumber(2)
  PushPayload_Kind whichKind() => _PushPayload_KindByTag[$_whichOneof(0)]!;
  @$pb.TagNumber(1)
  @$pb.TagNumber(2)
  void clearKind() => $_clearField($_whichOneof(0));

  /// A message arrived in a channel the device's user can see and has not muted.
  @$pb.TagNumber(1)
  PushMessage get message => $_getN(0);
  @$pb.TagNumber(1)
  set message(PushMessage value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasMessage() => $_has(0);
  @$pb.TagNumber(1)
  void clearMessage() => $_clearField(1);
  @$pb.TagNumber(1)
  PushMessage ensureMessage() => $_ensure(0);

  /// The user read a channel on another device: remove what is shown for it.
  @$pb.TagNumber(2)
  PushClear get clear_2 => $_getN(1);
  @$pb.TagNumber(2)
  set clear_2(PushClear value) => $_setField(2, value);
  @$pb.TagNumber(2)
  $core.bool hasClear_2() => $_has(1);
  @$pb.TagNumber(2)
  void clearClear_2() => $_clearField(2);
  @$pb.TagNumber(2)
  PushClear ensureClear_2() => $_ensure(1);

  /// RegisterPushTargetRequest.tag.
  @$pb.TagNumber(3)
  $core.String get tag => $_getSZ(2);
  @$pb.TagNumber(3)
  set tag($core.String value) => $_setString(2, value);
  @$pb.TagNumber(3)
  $core.bool hasTag() => $_has(2);
  @$pb.TagNumber(3)
  void clearTag() => $_clearField(3);
}

/// What a message push shows: who wrote where, never what.
class PushMessage extends $pb.GeneratedMessage {
  factory PushMessage({
    $core.String? channelId,
    $core.String? channelName,
    $core.String? messageId,
    $core.String? authorId,
    $core.String? authorName,
    $1.Timestamp? sentAt,
    $core.bool? direct,
  }) {
    final result = PushMessage._();
    if (channelId != null) result.channelId = channelId;
    if (channelName != null) result.channelName = channelName;
    if (messageId != null) result.messageId = messageId;
    if (authorId != null) result.authorId = authorId;
    if (authorName != null) result.authorName = authorName;
    if (sentAt != null) result.sentAt = sentAt;
    if (direct != null) result.direct = direct;
    return result;
  }

  PushMessage._();

  factory PushMessage.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      PushMessage()..mergeFromBuffer(data, registry);
  factory PushMessage.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      PushMessage()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'PushMessage',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: PushMessage.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'channelId')
    ..aOS(2, _omitFieldNames ? '' : 'channelName')
    ..aOS(3, _omitFieldNames ? '' : 'messageId')
    ..aOS(4, _omitFieldNames ? '' : 'authorId')
    ..aOS(5, _omitFieldNames ? '' : 'authorName')
    ..aOM<$1.Timestamp>(6, _omitFieldNames ? '' : 'sentAt',
        subBuilder: $1.Timestamp.$_createMessage)
    ..aOB(7, _omitFieldNames ? '' : 'direct')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PushMessage clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PushMessage copyWith(void Function(PushMessage) updates) =>
      super.copyWith((message) => updates(message as PushMessage))
          as PushMessage;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use PushMessage() / PushMessage.new instead')
  static PushMessage create() => PushMessage._();
  static $pb.GeneratedMessage $_createMessage() => PushMessage._();
  @$core.override
  PushMessage createEmptyInstance() => PushMessage._();
  @$core.pragma('dart2js:noInline')
  static PushMessage getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<PushMessage>(
          PushMessage.$_createMessage);
  static PushMessage? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get channelId => $_getSZ(0);
  @$pb.TagNumber(1)
  set channelId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasChannelId() => $_has(0);
  @$pb.TagNumber(1)
  void clearChannelId() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.String get channelName => $_getSZ(1);
  @$pb.TagNumber(2)
  set channelName($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasChannelName() => $_has(1);
  @$pb.TagNumber(2)
  void clearChannelName() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.String get messageId => $_getSZ(2);
  @$pb.TagNumber(3)
  set messageId($core.String value) => $_setString(2, value);
  @$pb.TagNumber(3)
  $core.bool hasMessageId() => $_has(2);
  @$pb.TagNumber(3)
  void clearMessageId() => $_clearField(3);

  @$pb.TagNumber(4)
  $core.String get authorId => $_getSZ(3);
  @$pb.TagNumber(4)
  set authorId($core.String value) => $_setString(3, value);
  @$pb.TagNumber(4)
  $core.bool hasAuthorId() => $_has(3);
  @$pb.TagNumber(4)
  void clearAuthorId() => $_clearField(4);

  @$pb.TagNumber(5)
  $core.String get authorName => $_getSZ(4);
  @$pb.TagNumber(5)
  set authorName($core.String value) => $_setString(4, value);
  @$pb.TagNumber(5)
  $core.bool hasAuthorName() => $_has(4);
  @$pb.TagNumber(5)
  void clearAuthorName() => $_clearField(5);

  @$pb.TagNumber(6)
  $1.Timestamp get sentAt => $_getN(5);
  @$pb.TagNumber(6)
  set sentAt($1.Timestamp value) => $_setField(6, value);
  @$pb.TagNumber(6)
  $core.bool hasSentAt() => $_has(5);
  @$pb.TagNumber(6)
  void clearSentAt() => $_clearField(6);
  @$pb.TagNumber(6)
  $1.Timestamp ensureSentAt() => $_ensure(5);

  /// A direct message: channel_name is reserved and means nothing; say it is to the device's user.
  @$pb.TagNumber(7)
  $core.bool get direct => $_getBF(6);
  @$pb.TagNumber(7)
  set direct($core.bool value) => $_setBool(6, value);
  @$pb.TagNumber(7)
  $core.bool hasDirect() => $_has(6);
  @$pb.TagNumber(7)
  void clearDirect() => $_clearField(7);
}

/// A channel was read on another device.
class PushClear extends $pb.GeneratedMessage {
  factory PushClear({
    $core.String? channelId,
  }) {
    final result = PushClear._();
    if (channelId != null) result.channelId = channelId;
    return result;
  }

  PushClear._();

  factory PushClear.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      PushClear()..mergeFromBuffer(data, registry);
  factory PushClear.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      PushClear()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'PushClear',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: PushClear.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'channelId')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PushClear clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PushClear copyWith(void Function(PushClear) updates) =>
      super.copyWith((message) => updates(message as PushClear)) as PushClear;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use PushClear() / PushClear.new instead')
  static PushClear create() => PushClear._();
  static $pb.GeneratedMessage $_createMessage() => PushClear._();
  @$core.override
  PushClear createEmptyInstance() => PushClear._();
  @$core.pragma('dart2js:noInline')
  static PushClear getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<PushClear>(PushClear.$_createMessage);
  static PushClear? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get channelId => $_getSZ(0);
  @$pb.TagNumber(1)
  set channelId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasChannelId() => $_has(0);
  @$pb.TagNumber(1)
  void clearChannelId() => $_clearField(1);
}

/// To the account's own streams: read markers moved.
class ReadMarkersEvent extends $pb.GeneratedMessage {
  factory ReadMarkersEvent({
    $core.Iterable<ReadMarker>? markers,
  }) {
    final result = ReadMarkersEvent._();
    if (markers != null) result.markers.addAll(markers);
    return result;
  }

  ReadMarkersEvent._();

  factory ReadMarkersEvent.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ReadMarkersEvent()..mergeFromBuffer(data, registry);
  factory ReadMarkersEvent.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ReadMarkersEvent()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ReadMarkersEvent',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: ReadMarkersEvent.$_createMessage)
    ..pPM<ReadMarker>(1, _omitFieldNames ? '' : 'markers',
        subBuilder: ReadMarker.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ReadMarkersEvent clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ReadMarkersEvent copyWith(void Function(ReadMarkersEvent) updates) =>
      super.copyWith((message) => updates(message as ReadMarkersEvent))
          as ReadMarkersEvent;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use ReadMarkersEvent() / ReadMarkersEvent.new instead')
  static ReadMarkersEvent create() => ReadMarkersEvent._();
  static $pb.GeneratedMessage $_createMessage() => ReadMarkersEvent._();
  @$core.override
  ReadMarkersEvent createEmptyInstance() => ReadMarkersEvent._();
  @$core.pragma('dart2js:noInline')
  static ReadMarkersEvent getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<ReadMarkersEvent>(
          ReadMarkersEvent.$_createMessage);
  static ReadMarkersEvent? _defaultInstance;

  @$pb.TagNumber(1)
  $pb.PbList<ReadMarker> get markers => $_getList(0);
}

/// To the account's own streams: a mute was set or cleared.
class MuteEvent extends $pb.GeneratedMessage {
  factory MuteEvent({
    NotificationScope? scope,
    Mute? mute,
  }) {
    final result = MuteEvent._();
    if (scope != null) result.scope = scope;
    if (mute != null) result.mute = mute;
    return result;
  }

  MuteEvent._();

  factory MuteEvent.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      MuteEvent()..mergeFromBuffer(data, registry);
  factory MuteEvent.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      MuteEvent()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'MuteEvent',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: MuteEvent.$_createMessage)
    ..aOM<NotificationScope>(1, _omitFieldNames ? '' : 'scope',
        subBuilder: NotificationScope.$_createMessage)
    ..aOM<Mute>(2, _omitFieldNames ? '' : 'mute',
        subBuilder: Mute.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  MuteEvent clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  MuteEvent copyWith(void Function(MuteEvent) updates) =>
      super.copyWith((message) => updates(message as MuteEvent)) as MuteEvent;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use MuteEvent() / MuteEvent.new instead')
  static MuteEvent create() => MuteEvent._();
  static $pb.GeneratedMessage $_createMessage() => MuteEvent._();
  @$core.override
  MuteEvent createEmptyInstance() => MuteEvent._();
  @$core.pragma('dart2js:noInline')
  static MuteEvent getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<MuteEvent>(MuteEvent.$_createMessage);
  static MuteEvent? _defaultInstance;

  @$pb.TagNumber(1)
  NotificationScope get scope => $_getN(0);
  @$pb.TagNumber(1)
  set scope(NotificationScope value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasScope() => $_has(0);
  @$pb.TagNumber(1)
  void clearScope() => $_clearField(1);
  @$pb.TagNumber(1)
  NotificationScope ensureScope() => $_ensure(0);

  /// Absent: no longer muted.
  @$pb.TagNumber(2)
  Mute get mute => $_getN(1);
  @$pb.TagNumber(2)
  set mute(Mute value) => $_setField(2, value);
  @$pb.TagNumber(2)
  $core.bool hasMute() => $_has(1);
  @$pb.TagNumber(2)
  void clearMute() => $_clearField(2);
  @$pb.TagNumber(2)
  Mute ensureMute() => $_ensure(1);
}

const $core.bool _omitFieldNames =
    $core.bool.fromEnvironment('protobuf.omit_field_names');
const $core.bool _omitMessageNames =
    $core.bool.fromEnvironment('protobuf.omit_message_names');
