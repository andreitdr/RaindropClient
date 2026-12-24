// This is a generated file - do not edit.
//
// Generated from raindrop/v1/text.proto.

// @dart = 3.3

// ignore_for_file: annotate_overrides, camel_case_types, comment_references
// ignore_for_file: constant_identifier_names
// ignore_for_file: curly_braces_in_flow_control_structures
// ignore_for_file: deprecated_member_use_from_same_package, library_prefixes
// ignore_for_file: non_constant_identifier_names, prefer_relative_imports

import 'dart:core' as $core;

import 'package:fixnum/fixnum.dart' as $fixnum;
import 'package:protobuf/protobuf.dart' as $pb;
import 'package:protobuf/well_known_types/google/protobuf/timestamp.pb.dart'
    as $1;

import 'attachments.pbenum.dart' as $2;
import 'text.pbenum.dart';

export 'package:protobuf/protobuf.dart' show GeneratedMessageGenericExtensions;

export 'text.pbenum.dart';

/// A message as a client sees it. A deleted one still arrives, with no content or ciphertext and
/// deleted set, because it keeps its place in the conversation.
class ChannelMessage extends $pb.GeneratedMessage {
  factory ChannelMessage({
    $core.String? messageId,
    $core.String? channelId,
    $core.String? authorId,
    $core.String? content,
    $1.Timestamp? sentAt,
    $core.bool? deleted,
    $1.Timestamp? deletedAt,
    $core.String? deletedBy,
    $core.List<$core.int>? ciphertext,
    $fixnum.Int64? epoch,
    $core.String? senderDeviceId,
    $core.Iterable<MessageAttachment>? attachments,
    $core.Iterable<MessageUpdate>? updates,
    $1.Timestamp? expiresAt,
  }) {
    final result = ChannelMessage._();
    if (messageId != null) result.messageId = messageId;
    if (channelId != null) result.channelId = channelId;
    if (authorId != null) result.authorId = authorId;
    if (content != null) result.content = content;
    if (sentAt != null) result.sentAt = sentAt;
    if (deleted != null) result.deleted = deleted;
    if (deletedAt != null) result.deletedAt = deletedAt;
    if (deletedBy != null) result.deletedBy = deletedBy;
    if (ciphertext != null) result.ciphertext = ciphertext;
    if (epoch != null) result.epoch = epoch;
    if (senderDeviceId != null) result.senderDeviceId = senderDeviceId;
    if (attachments != null) result.attachments.addAll(attachments);
    if (updates != null) result.updates.addAll(updates);
    if (expiresAt != null) result.expiresAt = expiresAt;
    return result;
  }

  ChannelMessage._();

  factory ChannelMessage.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ChannelMessage()..mergeFromBuffer(data, registry);
  factory ChannelMessage.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ChannelMessage()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ChannelMessage',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: ChannelMessage.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'messageId')
    ..aOS(2, _omitFieldNames ? '' : 'channelId')
    ..aOS(3, _omitFieldNames ? '' : 'authorId')
    ..aOS(4, _omitFieldNames ? '' : 'content')
    ..aOM<$1.Timestamp>(5, _omitFieldNames ? '' : 'sentAt',
        subBuilder: $1.Timestamp.$_createMessage)
    ..aOB(6, _omitFieldNames ? '' : 'deleted')
    ..aOM<$1.Timestamp>(7, _omitFieldNames ? '' : 'deletedAt',
        subBuilder: $1.Timestamp.$_createMessage)
    ..aOS(8, _omitFieldNames ? '' : 'deletedBy')
    ..a<$core.List<$core.int>>(
        9, _omitFieldNames ? '' : 'ciphertext', $pb.PbFieldType.OY)
    ..aInt64(10, _omitFieldNames ? '' : 'epoch')
    ..aOS(11, _omitFieldNames ? '' : 'senderDeviceId')
    ..pPM<MessageAttachment>(12, _omitFieldNames ? '' : 'attachments',
        subBuilder: MessageAttachment.$_createMessage)
    ..pPM<MessageUpdate>(13, _omitFieldNames ? '' : 'updates',
        subBuilder: MessageUpdate.$_createMessage)
    ..aOM<$1.Timestamp>(14, _omitFieldNames ? '' : 'expiresAt',
        subBuilder: $1.Timestamp.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ChannelMessage clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ChannelMessage copyWith(void Function(ChannelMessage) updates) =>
      super.copyWith((message) => updates(message as ChannelMessage))
          as ChannelMessage;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use ChannelMessage() / ChannelMessage.new instead')
  static ChannelMessage create() => ChannelMessage._();
  static $pb.GeneratedMessage $_createMessage() => ChannelMessage._();
  @$core.override
  ChannelMessage createEmptyInstance() => ChannelMessage._();
  @$core.pragma('dart2js:noInline')
  static ChannelMessage getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<ChannelMessage>(
          ChannelMessage.$_createMessage);
  static ChannelMessage? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get messageId => $_getSZ(0);
  @$pb.TagNumber(1)
  set messageId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasMessageId() => $_has(0);
  @$pb.TagNumber(1)
  void clearMessageId() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.String get channelId => $_getSZ(1);
  @$pb.TagNumber(2)
  set channelId($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasChannelId() => $_has(1);
  @$pb.TagNumber(2)
  void clearChannelId() => $_clearField(2);

  /// Resolve with UserService.LookupUser; a message names a UUID, never a username.
  @$pb.TagNumber(3)
  $core.String get authorId => $_getSZ(2);
  @$pb.TagNumber(3)
  set authorId($core.String value) => $_setString(2, value);
  @$pb.TagNumber(3)
  $core.bool hasAuthorId() => $_has(2);
  @$pb.TagNumber(3)
  void clearAuthorId() => $_clearField(3);

  /// Plaintext messages only; absent once deleted.
  @$pb.TagNumber(4)
  $core.String get content => $_getSZ(3);
  @$pb.TagNumber(4)
  set content($core.String value) => $_setString(3, value);
  @$pb.TagNumber(4)
  $core.bool hasContent() => $_has(3);
  @$pb.TagNumber(4)
  void clearContent() => $_clearField(4);

  /// When the server accepted it; the timeline is ordered by this.
  @$pb.TagNumber(5)
  $1.Timestamp get sentAt => $_getN(4);
  @$pb.TagNumber(5)
  set sentAt($1.Timestamp value) => $_setField(5, value);
  @$pb.TagNumber(5)
  $core.bool hasSentAt() => $_has(4);
  @$pb.TagNumber(5)
  void clearSentAt() => $_clearField(5);
  @$pb.TagNumber(5)
  $1.Timestamp ensureSentAt() => $_ensure(4);

  @$pb.TagNumber(6)
  $core.bool get deleted => $_getBF(5);
  @$pb.TagNumber(6)
  set deleted($core.bool value) => $_setBool(5, value);
  @$pb.TagNumber(6)
  $core.bool hasDeleted() => $_has(5);
  @$pb.TagNumber(6)
  void clearDeleted() => $_clearField(6);

  @$pb.TagNumber(7)
  $1.Timestamp get deletedAt => $_getN(6);
  @$pb.TagNumber(7)
  set deletedAt($1.Timestamp value) => $_setField(7, value);
  @$pb.TagNumber(7)
  $core.bool hasDeletedAt() => $_has(6);
  @$pb.TagNumber(7)
  void clearDeletedAt() => $_clearField(7);
  @$pb.TagNumber(7)
  $1.Timestamp ensureDeletedAt() => $_ensure(6);

  @$pb.TagNumber(8)
  $core.String get deletedBy => $_getSZ(7);
  @$pb.TagNumber(8)
  set deletedBy($core.String value) => $_setString(7, value);
  @$pb.TagNumber(8)
  $core.bool hasDeletedBy() => $_has(7);
  @$pb.TagNumber(8)
  void clearDeletedBy() => $_clearField(8);

  /// Encrypted messages only: the MLS application message for the channel's group.
  @$pb.TagNumber(9)
  $core.List<$core.int> get ciphertext => $_getN(8);
  @$pb.TagNumber(9)
  set ciphertext($core.List<$core.int> value) => $_setBytes(8, value);
  @$pb.TagNumber(9)
  $core.bool hasCiphertext() => $_has(8);
  @$pb.TagNumber(9)
  void clearCiphertext() => $_clearField(9);

  /// Encrypted messages only: the epoch it was sent in.
  @$pb.TagNumber(10)
  $fixnum.Int64 get epoch => $_getI64(9);
  @$pb.TagNumber(10)
  set epoch($fixnum.Int64 value) => $_setInt64(9, value);
  @$pb.TagNumber(10)
  $core.bool hasEpoch() => $_has(9);
  @$pb.TagNumber(10)
  void clearEpoch() => $_clearField(10);

  /// Encrypted messages only: the device that sent it.
  @$pb.TagNumber(11)
  $core.String get senderDeviceId => $_getSZ(10);
  @$pb.TagNumber(11)
  set senderDeviceId($core.String value) => $_setString(10, value);
  @$pb.TagNumber(11)
  $core.bool hasSenderDeviceId() => $_has(10);
  @$pb.TagNumber(11)
  void clearSenderDeviceId() => $_clearField(11);

  /// The encrypted files it carries, by id; their names, types and keys are inside the ciphertext.
  @$pb.TagNumber(12)
  $pb.PbList<MessageAttachment> get attachments => $_getList(11);

  /// The updates to it, oldest first: in history, and empty in events. None once deleted.
  @$pb.TagNumber(13)
  $pb.PbList<MessageUpdate> get updates => $_getList(12);

  /// When it disappears, in a channel whose messages do (Channel.disappear_after_seconds); absent when it
  /// stays. The server removes it, its updates, files and pin soon after; clients erase their copy then.
  @$pb.TagNumber(14)
  $1.Timestamp get expiresAt => $_getN(13);
  @$pb.TagNumber(14)
  set expiresAt($1.Timestamp value) => $_setField(14, value);
  @$pb.TagNumber(14)
  $core.bool hasExpiresAt() => $_has(13);
  @$pb.TagNumber(14)
  void clearExpiresAt() => $_clearField(14);
  @$pb.TagNumber(14)
  $1.Timestamp ensureExpiresAt() => $_ensure(13);
}

/// An update to a message: an edit or a reaction, which only the channel's members can tell apart. It is
/// not a message: it takes no place in the timeline, pushes nothing and makes nothing unread.
class MessageUpdate extends $pb.GeneratedMessage {
  factory MessageUpdate({
    $core.String? updateId,
    $core.String? messageId,
    $core.String? channelId,
    $core.String? authorId,
    $1.Timestamp? sentAt,
    $core.List<$core.int>? ciphertext,
    $fixnum.Int64? epoch,
    $core.String? senderDeviceId,
    $1.Timestamp? expiresAt,
  }) {
    final result = MessageUpdate._();
    if (updateId != null) result.updateId = updateId;
    if (messageId != null) result.messageId = messageId;
    if (channelId != null) result.channelId = channelId;
    if (authorId != null) result.authorId = authorId;
    if (sentAt != null) result.sentAt = sentAt;
    if (ciphertext != null) result.ciphertext = ciphertext;
    if (epoch != null) result.epoch = epoch;
    if (senderDeviceId != null) result.senderDeviceId = senderDeviceId;
    if (expiresAt != null) result.expiresAt = expiresAt;
    return result;
  }

  MessageUpdate._();

  factory MessageUpdate.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      MessageUpdate()..mergeFromBuffer(data, registry);
  factory MessageUpdate.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      MessageUpdate()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'MessageUpdate',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: MessageUpdate.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'updateId')
    ..aOS(2, _omitFieldNames ? '' : 'messageId')
    ..aOS(3, _omitFieldNames ? '' : 'channelId')
    ..aOS(4, _omitFieldNames ? '' : 'authorId')
    ..aOM<$1.Timestamp>(5, _omitFieldNames ? '' : 'sentAt',
        subBuilder: $1.Timestamp.$_createMessage)
    ..a<$core.List<$core.int>>(
        6, _omitFieldNames ? '' : 'ciphertext', $pb.PbFieldType.OY)
    ..aInt64(7, _omitFieldNames ? '' : 'epoch')
    ..aOS(8, _omitFieldNames ? '' : 'senderDeviceId')
    ..aOM<$1.Timestamp>(9, _omitFieldNames ? '' : 'expiresAt',
        subBuilder: $1.Timestamp.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  MessageUpdate clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  MessageUpdate copyWith(void Function(MessageUpdate) updates) =>
      super.copyWith((message) => updates(message as MessageUpdate))
          as MessageUpdate;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use MessageUpdate() / MessageUpdate.new instead')
  static MessageUpdate create() => MessageUpdate._();
  static $pb.GeneratedMessage $_createMessage() => MessageUpdate._();
  @$core.override
  MessageUpdate createEmptyInstance() => MessageUpdate._();
  @$core.pragma('dart2js:noInline')
  static MessageUpdate getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<MessageUpdate>(
          MessageUpdate.$_createMessage);
  static MessageUpdate? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get updateId => $_getSZ(0);
  @$pb.TagNumber(1)
  set updateId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasUpdateId() => $_has(0);
  @$pb.TagNumber(1)
  void clearUpdateId() => $_clearField(1);

  /// The message it updates.
  @$pb.TagNumber(2)
  $core.String get messageId => $_getSZ(1);
  @$pb.TagNumber(2)
  set messageId($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasMessageId() => $_has(1);
  @$pb.TagNumber(2)
  void clearMessageId() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.String get channelId => $_getSZ(2);
  @$pb.TagNumber(3)
  set channelId($core.String value) => $_setString(2, value);
  @$pb.TagNumber(3)
  $core.bool hasChannelId() => $_has(2);
  @$pb.TagNumber(3)
  void clearChannelId() => $_clearField(3);

  /// Who sent it. Only the encryption proves it, and only the message's own author can edit it: clients
  /// check both.
  @$pb.TagNumber(4)
  $core.String get authorId => $_getSZ(3);
  @$pb.TagNumber(4)
  set authorId($core.String value) => $_setString(3, value);
  @$pb.TagNumber(4)
  $core.bool hasAuthorId() => $_has(3);
  @$pb.TagNumber(4)
  void clearAuthorId() => $_clearField(4);

  /// When the server accepted it; updates to a message apply in this order.
  @$pb.TagNumber(5)
  $1.Timestamp get sentAt => $_getN(4);
  @$pb.TagNumber(5)
  set sentAt($1.Timestamp value) => $_setField(5, value);
  @$pb.TagNumber(5)
  $core.bool hasSentAt() => $_has(4);
  @$pb.TagNumber(5)
  void clearSentAt() => $_clearField(5);
  @$pb.TagNumber(5)
  $1.Timestamp ensureSentAt() => $_ensure(4);

  /// The MLS application message for the channel's group: a MessagePayload.
  @$pb.TagNumber(6)
  $core.List<$core.int> get ciphertext => $_getN(5);
  @$pb.TagNumber(6)
  set ciphertext($core.List<$core.int> value) => $_setBytes(5, value);
  @$pb.TagNumber(6)
  $core.bool hasCiphertext() => $_has(5);
  @$pb.TagNumber(6)
  void clearCiphertext() => $_clearField(6);

  @$pb.TagNumber(7)
  $fixnum.Int64 get epoch => $_getI64(6);
  @$pb.TagNumber(7)
  set epoch($fixnum.Int64 value) => $_setInt64(6, value);
  @$pb.TagNumber(7)
  $core.bool hasEpoch() => $_has(6);
  @$pb.TagNumber(7)
  void clearEpoch() => $_clearField(7);

  @$pb.TagNumber(8)
  $core.String get senderDeviceId => $_getSZ(7);
  @$pb.TagNumber(8)
  set senderDeviceId($core.String value) => $_setString(7, value);
  @$pb.TagNumber(8)
  $core.bool hasSenderDeviceId() => $_has(7);
  @$pb.TagNumber(8)
  void clearSenderDeviceId() => $_clearField(8);

  /// Its message's expires_at: it disappears with it.
  @$pb.TagNumber(9)
  $1.Timestamp get expiresAt => $_getN(8);
  @$pb.TagNumber(9)
  set expiresAt($1.Timestamp value) => $_setField(9, value);
  @$pb.TagNumber(9)
  $core.bool hasExpiresAt() => $_has(8);
  @$pb.TagNumber(9)
  void clearExpiresAt() => $_clearField(9);
  @$pb.TagNumber(9)
  $1.Timestamp ensureExpiresAt() => $_ensure(8);
}

/// An encrypted file a message carries, as far as the server can describe it.
class MessageAttachment extends $pb.GeneratedMessage {
  factory MessageAttachment({
    $core.String? attachmentId,
    $2.AttachmentKind? kind,
    $core.String? extension_3,
    $fixnum.Int64? ciphertextSize,
    $core.List<$core.int>? ciphertextSha256,
  }) {
    final result = MessageAttachment._();
    if (attachmentId != null) result.attachmentId = attachmentId;
    if (kind != null) result.kind = kind;
    if (extension_3 != null) result.extension_3 = extension_3;
    if (ciphertextSize != null) result.ciphertextSize = ciphertextSize;
    if (ciphertextSha256 != null) result.ciphertextSha256 = ciphertextSha256;
    return result;
  }

  MessageAttachment._();

  factory MessageAttachment.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      MessageAttachment()..mergeFromBuffer(data, registry);
  factory MessageAttachment.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      MessageAttachment()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'MessageAttachment',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: MessageAttachment.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'attachmentId')
    ..aE<$2.AttachmentKind>(2, _omitFieldNames ? '' : 'kind',
        enumValues: $2.AttachmentKind.values)
    ..aOS(3, _omitFieldNames ? '' : 'extension')
    ..aInt64(4, _omitFieldNames ? '' : 'ciphertextSize')
    ..a<$core.List<$core.int>>(
        5, _omitFieldNames ? '' : 'ciphertextSha256', $pb.PbFieldType.OY)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  MessageAttachment clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  MessageAttachment copyWith(void Function(MessageAttachment) updates) =>
      super.copyWith((message) => updates(message as MessageAttachment))
          as MessageAttachment;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use MessageAttachment() / MessageAttachment.new instead')
  static MessageAttachment create() => MessageAttachment._();
  static $pb.GeneratedMessage $_createMessage() => MessageAttachment._();
  @$core.override
  MessageAttachment createEmptyInstance() => MessageAttachment._();
  @$core.pragma('dart2js:noInline')
  static MessageAttachment getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<MessageAttachment>(
          MessageAttachment.$_createMessage);
  static MessageAttachment? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get attachmentId => $_getSZ(0);
  @$pb.TagNumber(1)
  set attachmentId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasAttachmentId() => $_has(0);
  @$pb.TagNumber(1)
  void clearAttachmentId() => $_clearField(1);

  @$pb.TagNumber(2)
  $2.AttachmentKind get kind => $_getN(1);
  @$pb.TagNumber(2)
  set kind($2.AttachmentKind value) => $_setField(2, value);
  @$pb.TagNumber(2)
  $core.bool hasKind() => $_has(1);
  @$pb.TagNumber(2)
  void clearKind() => $_clearField(2);

  /// As the sender declared it: lower case, no dot, empty for none.
  @$pb.TagNumber(3)
  $core.String get extension_3 => $_getSZ(2);
  @$pb.TagNumber(3)
  set extension_3($core.String value) => $_setString(2, value);
  @$pb.TagNumber(3)
  $core.bool hasExtension_3() => $_has(2);
  @$pb.TagNumber(3)
  void clearExtension_3() => $_clearField(3);

  @$pb.TagNumber(4)
  $fixnum.Int64 get ciphertextSize => $_getI64(3);
  @$pb.TagNumber(4)
  set ciphertextSize($fixnum.Int64 value) => $_setInt64(3, value);
  @$pb.TagNumber(4)
  $core.bool hasCiphertextSize() => $_has(3);
  @$pb.TagNumber(4)
  void clearCiphertextSize() => $_clearField(4);

  /// For checking a download early; the hash that counts is the one inside the encrypted message.
  @$pb.TagNumber(5)
  $core.List<$core.int> get ciphertextSha256 => $_getN(4);
  @$pb.TagNumber(5)
  set ciphertextSha256($core.List<$core.int> value) => $_setBytes(4, value);
  @$pb.TagNumber(5)
  $core.bool hasCiphertextSha256() => $_has(4);
  @$pb.TagNumber(5)
  void clearCiphertextSha256() => $_clearField(5);
}

/// A file named in a report's attestation.
class AttestedAttachment extends $pb.GeneratedMessage {
  factory AttestedAttachment({
    $core.String? attachmentId,
    $core.List<$core.int>? ciphertextSha256,
  }) {
    final result = AttestedAttachment._();
    if (attachmentId != null) result.attachmentId = attachmentId;
    if (ciphertextSha256 != null) result.ciphertextSha256 = ciphertextSha256;
    return result;
  }

  AttestedAttachment._();

  factory AttestedAttachment.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      AttestedAttachment()..mergeFromBuffer(data, registry);
  factory AttestedAttachment.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      AttestedAttachment()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'AttestedAttachment',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: AttestedAttachment.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'attachmentId')
    ..a<$core.List<$core.int>>(
        2, _omitFieldNames ? '' : 'ciphertextSha256', $pb.PbFieldType.OY)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  AttestedAttachment clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  AttestedAttachment copyWith(void Function(AttestedAttachment) updates) =>
      super.copyWith((message) => updates(message as AttestedAttachment))
          as AttestedAttachment;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use AttestedAttachment() / AttestedAttachment.new instead')
  static AttestedAttachment create() => AttestedAttachment._();
  static $pb.GeneratedMessage $_createMessage() => AttestedAttachment._();
  @$core.override
  AttestedAttachment createEmptyInstance() => AttestedAttachment._();
  @$core.pragma('dart2js:noInline')
  static AttestedAttachment getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<AttestedAttachment>(
          AttestedAttachment.$_createMessage);
  static AttestedAttachment? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get attachmentId => $_getSZ(0);
  @$pb.TagNumber(1)
  set attachmentId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasAttachmentId() => $_has(0);
  @$pb.TagNumber(1)
  void clearAttachmentId() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.List<$core.int> get ciphertextSha256 => $_getN(1);
  @$pb.TagNumber(2)
  set ciphertextSha256($core.List<$core.int> value) => $_setBytes(1, value);
  @$pb.TagNumber(2)
  $core.bool hasCiphertextSha256() => $_has(1);
  @$pb.TagNumber(2)
  void clearCiphertextSha256() => $_clearField(2);
}

/// The files a v2 attestation signs. Its presence is what selects v2
/// (raindrop/message-attestation/v2), so it is a message rather than a bare repeated field.
class AttestedFiles extends $pb.GeneratedMessage {
  factory AttestedFiles({
    $core.Iterable<AttestedAttachment>? attachments,
  }) {
    final result = AttestedFiles._();
    if (attachments != null) result.attachments.addAll(attachments);
    return result;
  }

  AttestedFiles._();

  factory AttestedFiles.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      AttestedFiles()..mergeFromBuffer(data, registry);
  factory AttestedFiles.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      AttestedFiles()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'AttestedFiles',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: AttestedFiles.$_createMessage)
    ..pPM<AttestedAttachment>(1, _omitFieldNames ? '' : 'attachments',
        subBuilder: AttestedAttachment.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  AttestedFiles clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  AttestedFiles copyWith(void Function(AttestedFiles) updates) =>
      super.copyWith((message) => updates(message as AttestedFiles))
          as AttestedFiles;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use AttestedFiles() / AttestedFiles.new instead')
  static AttestedFiles create() => AttestedFiles._();
  static $pb.GeneratedMessage $_createMessage() => AttestedFiles._();
  @$core.override
  AttestedFiles createEmptyInstance() => AttestedFiles._();
  @$core.pragma('dart2js:noInline')
  static AttestedFiles getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<AttestedFiles>(
          AttestedFiles.$_createMessage);
  static AttestedFiles? _defaultInstance;

  @$pb.TagNumber(1)
  $pb.PbList<AttestedAttachment> get attachments => $_getList(0);
}

/// A stored report: the only encrypted-message text the server ever holds.
class MessageReport extends $pb.GeneratedMessage {
  factory MessageReport({
    $core.String? reportId,
    $core.String? messageId,
    $core.String? channelId,
    $core.String? authorId,
    $core.String? senderDeviceId,
    $core.String? reporterId,
    $core.String? body,
    $core.String? reason,
    $1.Timestamp? messageSentAt,
    $1.Timestamp? reportedAt,
    ReportStatus? status,
    $core.String? resolvedBy,
    $1.Timestamp? resolvedAt,
    $core.String? resolutionNote,
    $core.bool? direct,
    $core.Iterable<ReportedFile>? files,
  }) {
    final result = MessageReport._();
    if (reportId != null) result.reportId = reportId;
    if (messageId != null) result.messageId = messageId;
    if (channelId != null) result.channelId = channelId;
    if (authorId != null) result.authorId = authorId;
    if (senderDeviceId != null) result.senderDeviceId = senderDeviceId;
    if (reporterId != null) result.reporterId = reporterId;
    if (body != null) result.body = body;
    if (reason != null) result.reason = reason;
    if (messageSentAt != null) result.messageSentAt = messageSentAt;
    if (reportedAt != null) result.reportedAt = reportedAt;
    if (status != null) result.status = status;
    if (resolvedBy != null) result.resolvedBy = resolvedBy;
    if (resolvedAt != null) result.resolvedAt = resolvedAt;
    if (resolutionNote != null) result.resolutionNote = resolutionNote;
    if (direct != null) result.direct = direct;
    if (files != null) result.files.addAll(files);
    return result;
  }

  MessageReport._();

  factory MessageReport.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      MessageReport()..mergeFromBuffer(data, registry);
  factory MessageReport.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      MessageReport()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'MessageReport',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: MessageReport.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'reportId')
    ..aOS(2, _omitFieldNames ? '' : 'messageId')
    ..aOS(3, _omitFieldNames ? '' : 'channelId')
    ..aOS(4, _omitFieldNames ? '' : 'authorId')
    ..aOS(5, _omitFieldNames ? '' : 'senderDeviceId')
    ..aOS(6, _omitFieldNames ? '' : 'reporterId')
    ..aOS(7, _omitFieldNames ? '' : 'body')
    ..aOS(8, _omitFieldNames ? '' : 'reason')
    ..aOM<$1.Timestamp>(9, _omitFieldNames ? '' : 'messageSentAt',
        subBuilder: $1.Timestamp.$_createMessage)
    ..aOM<$1.Timestamp>(10, _omitFieldNames ? '' : 'reportedAt',
        subBuilder: $1.Timestamp.$_createMessage)
    ..aE<ReportStatus>(11, _omitFieldNames ? '' : 'status',
        enumValues: ReportStatus.values)
    ..aOS(12, _omitFieldNames ? '' : 'resolvedBy')
    ..aOM<$1.Timestamp>(13, _omitFieldNames ? '' : 'resolvedAt',
        subBuilder: $1.Timestamp.$_createMessage)
    ..aOS(14, _omitFieldNames ? '' : 'resolutionNote')
    ..aOB(15, _omitFieldNames ? '' : 'direct')
    ..pPM<ReportedFile>(16, _omitFieldNames ? '' : 'files',
        subBuilder: ReportedFile.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  MessageReport clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  MessageReport copyWith(void Function(MessageReport) updates) =>
      super.copyWith((message) => updates(message as MessageReport))
          as MessageReport;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use MessageReport() / MessageReport.new instead')
  static MessageReport create() => MessageReport._();
  static $pb.GeneratedMessage $_createMessage() => MessageReport._();
  @$core.override
  MessageReport createEmptyInstance() => MessageReport._();
  @$core.pragma('dart2js:noInline')
  static MessageReport getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<MessageReport>(
          MessageReport.$_createMessage);
  static MessageReport? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get reportId => $_getSZ(0);
  @$pb.TagNumber(1)
  set reportId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasReportId() => $_has(0);
  @$pb.TagNumber(1)
  void clearReportId() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.String get messageId => $_getSZ(1);
  @$pb.TagNumber(2)
  set messageId($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasMessageId() => $_has(1);
  @$pb.TagNumber(2)
  void clearMessageId() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.String get channelId => $_getSZ(2);
  @$pb.TagNumber(3)
  set channelId($core.String value) => $_setString(2, value);
  @$pb.TagNumber(3)
  $core.bool hasChannelId() => $_has(2);
  @$pb.TagNumber(3)
  void clearChannelId() => $_clearField(3);

  @$pb.TagNumber(4)
  $core.String get authorId => $_getSZ(3);
  @$pb.TagNumber(4)
  set authorId($core.String value) => $_setString(3, value);
  @$pb.TagNumber(4)
  $core.bool hasAuthorId() => $_has(3);
  @$pb.TagNumber(4)
  void clearAuthorId() => $_clearField(4);

  @$pb.TagNumber(5)
  $core.String get senderDeviceId => $_getSZ(4);
  @$pb.TagNumber(5)
  set senderDeviceId($core.String value) => $_setString(4, value);
  @$pb.TagNumber(5)
  $core.bool hasSenderDeviceId() => $_has(4);
  @$pb.TagNumber(5)
  void clearSenderDeviceId() => $_clearField(5);

  @$pb.TagNumber(6)
  $core.String get reporterId => $_getSZ(5);
  @$pb.TagNumber(6)
  set reporterId($core.String value) => $_setString(5, value);
  @$pb.TagNumber(6)
  $core.bool hasReporterId() => $_has(5);
  @$pb.TagNumber(6)
  void clearReporterId() => $_clearField(6);

  @$pb.TagNumber(7)
  $core.String get body => $_getSZ(6);
  @$pb.TagNumber(7)
  set body($core.String value) => $_setString(6, value);
  @$pb.TagNumber(7)
  $core.bool hasBody() => $_has(6);
  @$pb.TagNumber(7)
  void clearBody() => $_clearField(7);

  @$pb.TagNumber(8)
  $core.String get reason => $_getSZ(7);
  @$pb.TagNumber(8)
  set reason($core.String value) => $_setString(7, value);
  @$pb.TagNumber(8)
  $core.bool hasReason() => $_has(7);
  @$pb.TagNumber(8)
  void clearReason() => $_clearField(8);

  @$pb.TagNumber(9)
  $1.Timestamp get messageSentAt => $_getN(8);
  @$pb.TagNumber(9)
  set messageSentAt($1.Timestamp value) => $_setField(9, value);
  @$pb.TagNumber(9)
  $core.bool hasMessageSentAt() => $_has(8);
  @$pb.TagNumber(9)
  void clearMessageSentAt() => $_clearField(9);
  @$pb.TagNumber(9)
  $1.Timestamp ensureMessageSentAt() => $_ensure(8);

  @$pb.TagNumber(10)
  $1.Timestamp get reportedAt => $_getN(9);
  @$pb.TagNumber(10)
  set reportedAt($1.Timestamp value) => $_setField(10, value);
  @$pb.TagNumber(10)
  $core.bool hasReportedAt() => $_has(9);
  @$pb.TagNumber(10)
  void clearReportedAt() => $_clearField(10);
  @$pb.TagNumber(10)
  $1.Timestamp ensureReportedAt() => $_ensure(9);

  /// Where the report stands. UNSPECIFIED (an older server) reads as open.
  @$pb.TagNumber(11)
  ReportStatus get status => $_getN(10);
  @$pb.TagNumber(11)
  set status(ReportStatus value) => $_setField(11, value);
  @$pb.TagNumber(11)
  $core.bool hasStatus() => $_has(10);
  @$pb.TagNumber(11)
  void clearStatus() => $_clearField(11);

  /// Who resolved or dismissed it; absent while open, or when the server owner closed it at the console.
  @$pb.TagNumber(12)
  $core.String get resolvedBy => $_getSZ(11);
  @$pb.TagNumber(12)
  set resolvedBy($core.String value) => $_setString(11, value);
  @$pb.TagNumber(12)
  $core.bool hasResolvedBy() => $_has(11);
  @$pb.TagNumber(12)
  void clearResolvedBy() => $_clearField(12);

  /// When it was resolved or dismissed; absent while open.
  @$pb.TagNumber(13)
  $1.Timestamp get resolvedAt => $_getN(12);
  @$pb.TagNumber(13)
  set resolvedAt($1.Timestamp value) => $_setField(13, value);
  @$pb.TagNumber(13)
  $core.bool hasResolvedAt() => $_has(12);
  @$pb.TagNumber(13)
  void clearResolvedAt() => $_clearField(13);
  @$pb.TagNumber(13)
  $1.Timestamp ensureResolvedAt() => $_ensure(12);

  /// What the administrator who closed it wrote, at most 500 characters.
  @$pb.TagNumber(14)
  $core.String get resolutionNote => $_getSZ(13);
  @$pb.TagNumber(14)
  set resolutionNote($core.String value) => $_setString(13, value);
  @$pb.TagNumber(14)
  $core.bool hasResolutionNote() => $_has(13);
  @$pb.TagNumber(14)
  void clearResolutionNote() => $_clearField(14);

  /// The message was in a direct channel, whose members are its author and the reporter.
  @$pb.TagNumber(15)
  $core.bool get direct => $_getBF(14);
  @$pb.TagNumber(15)
  set direct($core.bool value) => $_setBool(14, value);
  @$pb.TagNumber(15)
  $core.bool hasDirect() => $_has(14);
  @$pb.TagNumber(15)
  void clearDirect() => $_clearField(15);

  /// The files the reported message carried, and each one's preview, in the message's order. Empty for a
  /// message with none, and from a server without moderation.report_files.v1.
  @$pb.TagNumber(16)
  $pb.PbList<ReportedFile> get files => $_getList(15);
}

/// A file of a reported message, as the server knows it: everything here but the key is what the server
/// stored when the file was sent, so a reporter cannot change it. The file's name is not here, because
/// nothing proves it. Download it with DownloadRequest.report_id.
class ReportedFile extends $pb.GeneratedMessage {
  factory ReportedFile({
    $core.String? attachmentId,
    $2.AttachmentKind? kind,
    $core.String? extension_3,
    $fixnum.Int64? ciphertextSize,
    $core.List<$core.int>? ciphertextSha256,
    $core.List<$core.int>? key,
  }) {
    final result = ReportedFile._();
    if (attachmentId != null) result.attachmentId = attachmentId;
    if (kind != null) result.kind = kind;
    if (extension_3 != null) result.extension_3 = extension_3;
    if (ciphertextSize != null) result.ciphertextSize = ciphertextSize;
    if (ciphertextSha256 != null) result.ciphertextSha256 = ciphertextSha256;
    if (key != null) result.key = key;
    return result;
  }

  ReportedFile._();

  factory ReportedFile.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ReportedFile()..mergeFromBuffer(data, registry);
  factory ReportedFile.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ReportedFile()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ReportedFile',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: ReportedFile.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'attachmentId')
    ..aE<$2.AttachmentKind>(2, _omitFieldNames ? '' : 'kind',
        enumValues: $2.AttachmentKind.values)
    ..aOS(3, _omitFieldNames ? '' : 'extension')
    ..aInt64(4, _omitFieldNames ? '' : 'ciphertextSize')
    ..a<$core.List<$core.int>>(
        5, _omitFieldNames ? '' : 'ciphertextSha256', $pb.PbFieldType.OY)
    ..a<$core.List<$core.int>>(
        6, _omitFieldNames ? '' : 'key', $pb.PbFieldType.OY)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ReportedFile clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ReportedFile copyWith(void Function(ReportedFile) updates) =>
      super.copyWith((message) => updates(message as ReportedFile))
          as ReportedFile;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use ReportedFile() / ReportedFile.new instead')
  static ReportedFile create() => ReportedFile._();
  static $pb.GeneratedMessage $_createMessage() => ReportedFile._();
  @$core.override
  ReportedFile createEmptyInstance() => ReportedFile._();
  @$core.pragma('dart2js:noInline')
  static ReportedFile getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<ReportedFile>(
          ReportedFile.$_createMessage);
  static ReportedFile? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get attachmentId => $_getSZ(0);
  @$pb.TagNumber(1)
  set attachmentId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasAttachmentId() => $_has(0);
  @$pb.TagNumber(1)
  void clearAttachmentId() => $_clearField(1);

  @$pb.TagNumber(2)
  $2.AttachmentKind get kind => $_getN(1);
  @$pb.TagNumber(2)
  set kind($2.AttachmentKind value) => $_setField(2, value);
  @$pb.TagNumber(2)
  $core.bool hasKind() => $_has(1);
  @$pb.TagNumber(2)
  void clearKind() => $_clearField(2);

  /// As declared when it was uploaded; empty for a file without one.
  @$pb.TagNumber(3)
  $core.String get extension_3 => $_getSZ(2);
  @$pb.TagNumber(3)
  set extension_3($core.String value) => $_setString(2, value);
  @$pb.TagNumber(3)
  $core.bool hasExtension_3() => $_has(2);
  @$pb.TagNumber(3)
  void clearExtension_3() => $_clearField(3);

  @$pb.TagNumber(4)
  $fixnum.Int64 get ciphertextSize => $_getI64(3);
  @$pb.TagNumber(4)
  set ciphertextSize($fixnum.Int64 value) => $_setInt64(3, value);
  @$pb.TagNumber(4)
  $core.bool hasCiphertextSize() => $_has(3);
  @$pb.TagNumber(4)
  void clearCiphertextSize() => $_clearField(4);

  /// 32 bytes. What the downloaded ciphertext must hash to before it is opened.
  @$pb.TagNumber(5)
  $core.List<$core.int> get ciphertextSha256 => $_getN(4);
  @$pb.TagNumber(5)
  set ciphertextSha256($core.List<$core.int> value) => $_setBytes(4, value);
  @$pb.TagNumber(5)
  $core.bool hasCiphertextSha256() => $_has(4);
  @$pb.TagNumber(5)
  void clearCiphertextSha256() => $_clearField(5);

  /// The file's raindrop/attachment/v1 key, 32 bytes, as the reporter revealed it; the server does not
  /// check that it opens the file. Absent when the reporter's client sent none, and once the server has
  /// erased it (a while after the report was closed): the file cannot be opened from the report then.
  @$pb.TagNumber(6)
  $core.List<$core.int> get key => $_getN(5);
  @$pb.TagNumber(6)
  set key($core.List<$core.int> value) => $_setBytes(5, value);
  @$pb.TagNumber(6)
  $core.bool hasKey() => $_has(5);
  @$pb.TagNumber(6)
  void clearKey() => $_clearField(6);
}

/// The key of one of the reported message's files, which the reporter reveals.
class RevealedFile extends $pb.GeneratedMessage {
  factory RevealedFile({
    $core.String? attachmentId,
    $core.List<$core.int>? key,
  }) {
    final result = RevealedFile._();
    if (attachmentId != null) result.attachmentId = attachmentId;
    if (key != null) result.key = key;
    return result;
  }

  RevealedFile._();

  factory RevealedFile.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RevealedFile()..mergeFromBuffer(data, registry);
  factory RevealedFile.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RevealedFile()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'RevealedFile',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: RevealedFile.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'attachmentId')
    ..a<$core.List<$core.int>>(
        2, _omitFieldNames ? '' : 'key', $pb.PbFieldType.OY)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RevealedFile clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RevealedFile copyWith(void Function(RevealedFile) updates) =>
      super.copyWith((message) => updates(message as RevealedFile))
          as RevealedFile;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use RevealedFile() / RevealedFile.new instead')
  static RevealedFile create() => RevealedFile._();
  static $pb.GeneratedMessage $_createMessage() => RevealedFile._();
  @$core.override
  RevealedFile createEmptyInstance() => RevealedFile._();
  @$core.pragma('dart2js:noInline')
  static RevealedFile getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<RevealedFile>(
          RevealedFile.$_createMessage);
  static RevealedFile? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get attachmentId => $_getSZ(0);
  @$pb.TagNumber(1)
  set attachmentId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasAttachmentId() => $_has(0);
  @$pb.TagNumber(1)
  void clearAttachmentId() => $_clearField(1);

  /// The file's raindrop/attachment/v1 key, 32 bytes.
  @$pb.TagNumber(2)
  $core.List<$core.int> get key => $_getN(1);
  @$pb.TagNumber(2)
  set key($core.List<$core.int> value) => $_setBytes(1, value);
  @$pb.TagNumber(2)
  $core.bool hasKey() => $_has(1);
  @$pb.TagNumber(2)
  void clearKey() => $_clearField(2);
}

/// Posts a plaintext message.
class SendMessageRequest extends $pb.GeneratedMessage {
  factory SendMessageRequest({
    $core.String? channelId,
    $core.String? content,
  }) {
    final result = SendMessageRequest._();
    if (channelId != null) result.channelId = channelId;
    if (content != null) result.content = content;
    return result;
  }

  SendMessageRequest._();

  factory SendMessageRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SendMessageRequest()..mergeFromBuffer(data, registry);
  factory SendMessageRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SendMessageRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SendMessageRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: SendMessageRequest.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'channelId')
    ..aOS(2, _omitFieldNames ? '' : 'content')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SendMessageRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SendMessageRequest copyWith(void Function(SendMessageRequest) updates) =>
      super.copyWith((message) => updates(message as SendMessageRequest))
          as SendMessageRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use SendMessageRequest() / SendMessageRequest.new instead')
  static SendMessageRequest create() => SendMessageRequest._();
  static $pb.GeneratedMessage $_createMessage() => SendMessageRequest._();
  @$core.override
  SendMessageRequest createEmptyInstance() => SendMessageRequest._();
  @$core.pragma('dart2js:noInline')
  static SendMessageRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<SendMessageRequest>(
          SendMessageRequest.$_createMessage);
  static SendMessageRequest? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get channelId => $_getSZ(0);
  @$pb.TagNumber(1)
  set channelId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasChannelId() => $_has(0);
  @$pb.TagNumber(1)
  void clearChannelId() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.String get content => $_getSZ(1);
  @$pb.TagNumber(2)
  set content($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasContent() => $_has(1);
  @$pb.TagNumber(2)
  void clearContent() => $_clearField(2);
}

/// The stored message, with its real id and time.
class SendMessageResponse extends $pb.GeneratedMessage {
  factory SendMessageResponse({
    ChannelMessage? message,
  }) {
    final result = SendMessageResponse._();
    if (message != null) result.message = message;
    return result;
  }

  SendMessageResponse._();

  factory SendMessageResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SendMessageResponse()..mergeFromBuffer(data, registry);
  factory SendMessageResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SendMessageResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SendMessageResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: SendMessageResponse.$_createMessage)
    ..aOM<ChannelMessage>(1, _omitFieldNames ? '' : 'message',
        subBuilder: ChannelMessage.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SendMessageResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SendMessageResponse copyWith(void Function(SendMessageResponse) updates) =>
      super.copyWith((message) => updates(message as SendMessageResponse))
          as SendMessageResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core
      .Deprecated('Use SendMessageResponse() / SendMessageResponse.new instead')
  static SendMessageResponse create() => SendMessageResponse._();
  static $pb.GeneratedMessage $_createMessage() => SendMessageResponse._();
  @$core.override
  SendMessageResponse createEmptyInstance() => SendMessageResponse._();
  @$core.pragma('dart2js:noInline')
  static SendMessageResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<SendMessageResponse>(
          SendMessageResponse.$_createMessage);
  static SendMessageResponse? _defaultInstance;

  @$pb.TagNumber(1)
  ChannelMessage get message => $_getN(0);
  @$pb.TagNumber(1)
  set message(ChannelMessage value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasMessage() => $_has(0);
  @$pb.TagNumber(1)
  void clearMessage() => $_clearField(1);
  @$pb.TagNumber(1)
  ChannelMessage ensureMessage() => $_ensure(0);
}

/// Posts an encrypted message.
class SendEncryptedMessageRequest extends $pb.GeneratedMessage {
  factory SendEncryptedMessageRequest({
    $core.String? channelId,
    $core.List<$core.int>? message,
    $core.Iterable<$core.String>? attachmentIds,
  }) {
    final result = SendEncryptedMessageRequest._();
    if (channelId != null) result.channelId = channelId;
    if (message != null) result.message = message;
    if (attachmentIds != null) result.attachmentIds.addAll(attachmentIds);
    return result;
  }

  SendEncryptedMessageRequest._();

  factory SendEncryptedMessageRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SendEncryptedMessageRequest()..mergeFromBuffer(data, registry);
  factory SendEncryptedMessageRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SendEncryptedMessageRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SendEncryptedMessageRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: SendEncryptedMessageRequest.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'channelId')
    ..a<$core.List<$core.int>>(
        2, _omitFieldNames ? '' : 'message', $pb.PbFieldType.OY)
    ..pPS(3, _omitFieldNames ? '' : 'attachmentIds')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SendEncryptedMessageRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SendEncryptedMessageRequest copyWith(
          void Function(SendEncryptedMessageRequest) updates) =>
      super.copyWith(
              (message) => updates(message as SendEncryptedMessageRequest))
          as SendEncryptedMessageRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use SendEncryptedMessageRequest() / SendEncryptedMessageRequest.new instead')
  static SendEncryptedMessageRequest create() =>
      SendEncryptedMessageRequest._();
  static $pb.GeneratedMessage $_createMessage() =>
      SendEncryptedMessageRequest._();
  @$core.override
  SendEncryptedMessageRequest createEmptyInstance() =>
      SendEncryptedMessageRequest._();
  @$core.pragma('dart2js:noInline')
  static SendEncryptedMessageRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<SendEncryptedMessageRequest>(
          SendEncryptedMessageRequest.$_createMessage);
  static SendEncryptedMessageRequest? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get channelId => $_getSZ(0);
  @$pb.TagNumber(1)
  set channelId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasChannelId() => $_has(0);
  @$pb.TagNumber(1)
  void clearChannelId() => $_clearField(1);

  /// The MLS application message the sender's device encrypted in the group's current epoch.
  @$pb.TagNumber(2)
  $core.List<$core.int> get message => $_getN(1);
  @$pb.TagNumber(2)
  set message($core.List<$core.int> value) => $_setBytes(1, value);
  @$pb.TagNumber(2)
  $core.bool hasMessage() => $_has(1);
  @$pb.TagNumber(2)
  void clearMessage() => $_clearField(2);

  /// Finished uploads to send with it, in the order the message lists them.
  @$pb.TagNumber(3)
  $pb.PbList<$core.String> get attachmentIds => $_getList(2);
}

/// The stored message, with its real id and time.
class SendEncryptedMessageResponse extends $pb.GeneratedMessage {
  factory SendEncryptedMessageResponse({
    ChannelMessage? message,
  }) {
    final result = SendEncryptedMessageResponse._();
    if (message != null) result.message = message;
    return result;
  }

  SendEncryptedMessageResponse._();

  factory SendEncryptedMessageResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SendEncryptedMessageResponse()..mergeFromBuffer(data, registry);
  factory SendEncryptedMessageResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SendEncryptedMessageResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SendEncryptedMessageResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: SendEncryptedMessageResponse.$_createMessage)
    ..aOM<ChannelMessage>(1, _omitFieldNames ? '' : 'message',
        subBuilder: ChannelMessage.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SendEncryptedMessageResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SendEncryptedMessageResponse copyWith(
          void Function(SendEncryptedMessageResponse) updates) =>
      super.copyWith(
              (message) => updates(message as SendEncryptedMessageResponse))
          as SendEncryptedMessageResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use SendEncryptedMessageResponse() / SendEncryptedMessageResponse.new instead')
  static SendEncryptedMessageResponse create() =>
      SendEncryptedMessageResponse._();
  static $pb.GeneratedMessage $_createMessage() =>
      SendEncryptedMessageResponse._();
  @$core.override
  SendEncryptedMessageResponse createEmptyInstance() =>
      SendEncryptedMessageResponse._();
  @$core.pragma('dart2js:noInline')
  static SendEncryptedMessageResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<SendEncryptedMessageResponse>(
          SendEncryptedMessageResponse.$_createMessage);
  static SendEncryptedMessageResponse? _defaultInstance;

  @$pb.TagNumber(1)
  ChannelMessage get message => $_getN(0);
  @$pb.TagNumber(1)
  set message(ChannelMessage value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasMessage() => $_has(0);
  @$pb.TagNumber(1)
  void clearMessage() => $_clearField(1);
  @$pb.TagNumber(1)
  ChannelMessage ensureMessage() => $_ensure(0);
}

/// Reads one page of a channel.
class GetHistoryRequest extends $pb.GeneratedMessage {
  factory GetHistoryRequest({
    $core.String? channelId,
    $core.String? before,
    $core.int? limit,
    $core.String? aroundMessageId,
    $core.String? after,
  }) {
    final result = GetHistoryRequest._();
    if (channelId != null) result.channelId = channelId;
    if (before != null) result.before = before;
    if (limit != null) result.limit = limit;
    if (aroundMessageId != null) result.aroundMessageId = aroundMessageId;
    if (after != null) result.after = after;
    return result;
  }

  GetHistoryRequest._();

  factory GetHistoryRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GetHistoryRequest()..mergeFromBuffer(data, registry);
  factory GetHistoryRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GetHistoryRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'GetHistoryRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: GetHistoryRequest.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'channelId')
    ..aOS(2, _omitFieldNames ? '' : 'before')
    ..aI(3, _omitFieldNames ? '' : 'limit')
    ..aOS(4, _omitFieldNames ? '' : 'aroundMessageId')
    ..aOS(5, _omitFieldNames ? '' : 'after')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GetHistoryRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GetHistoryRequest copyWith(void Function(GetHistoryRequest) updates) =>
      super.copyWith((message) => updates(message as GetHistoryRequest))
          as GetHistoryRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use GetHistoryRequest() / GetHistoryRequest.new instead')
  static GetHistoryRequest create() => GetHistoryRequest._();
  static $pb.GeneratedMessage $_createMessage() => GetHistoryRequest._();
  @$core.override
  GetHistoryRequest createEmptyInstance() => GetHistoryRequest._();
  @$core.pragma('dart2js:noInline')
  static GetHistoryRequest getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<GetHistoryRequest>(
          GetHistoryRequest.$_createMessage);
  static GetHistoryRequest? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get channelId => $_getSZ(0);
  @$pb.TagNumber(1)
  set channelId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasChannelId() => $_has(0);
  @$pb.TagNumber(1)
  void clearChannelId() => $_clearField(1);

  /// next_cursor from the previous page, passed back untouched; absent for the newest messages.
  @$pb.TagNumber(2)
  $core.String get before => $_getSZ(1);
  @$pb.TagNumber(2)
  set before($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasBefore() => $_has(1);
  @$pb.TagNumber(2)
  void clearBefore() => $_clearField(2);

  /// Absent: the server's default page size. More than its maximum is trimmed, and so is a page too big
  /// for one response: follow the cursors rather than counting messages.
  @$pb.TagNumber(3)
  $core.int get limit => $_getIZ(2);
  @$pb.TagNumber(3)
  set limit($core.int value) => $_setSignedInt32(2, value);
  @$pb.TagNumber(3)
  $core.bool hasLimit() => $_has(2);
  @$pb.TagNumber(3)
  void clearLimit() => $_clearField(3);

  /// The page centred on this message (about half the limit on each side). Refused with
  /// message_not_found when it is not in the channel. Not with before or after. Needs the capability
  /// "history.around.v1".
  @$pb.TagNumber(4)
  $core.String get aroundMessageId => $_getSZ(3);
  @$pb.TagNumber(4)
  set aroundMessageId($core.String value) => $_setString(3, value);
  @$pb.TagNumber(4)
  $core.bool hasAroundMessageId() => $_has(3);
  @$pb.TagNumber(4)
  void clearAroundMessageId() => $_clearField(4);

  /// newer_cursor from a previous page: the page just after it, towards the present. Not with before.
  /// Needs the capability "history.around.v1".
  @$pb.TagNumber(5)
  $core.String get after => $_getSZ(4);
  @$pb.TagNumber(5)
  set after($core.String value) => $_setString(4, value);
  @$pb.TagNumber(5)
  $core.bool hasAfter() => $_has(4);
  @$pb.TagNumber(5)
  void clearAfter() => $_clearField(5);
}

/// One page, oldest first as it is rendered.
class GetHistoryResponse extends $pb.GeneratedMessage {
  factory GetHistoryResponse({
    $core.String? channelId,
    $core.Iterable<ChannelMessage>? messages,
    $core.String? nextCursor,
    $core.String? newerCursor,
  }) {
    final result = GetHistoryResponse._();
    if (channelId != null) result.channelId = channelId;
    if (messages != null) result.messages.addAll(messages);
    if (nextCursor != null) result.nextCursor = nextCursor;
    if (newerCursor != null) result.newerCursor = newerCursor;
    return result;
  }

  GetHistoryResponse._();

  factory GetHistoryResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GetHistoryResponse()..mergeFromBuffer(data, registry);
  factory GetHistoryResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      GetHistoryResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'GetHistoryResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: GetHistoryResponse.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'channelId')
    ..pPM<ChannelMessage>(2, _omitFieldNames ? '' : 'messages',
        subBuilder: ChannelMessage.$_createMessage)
    ..aOS(3, _omitFieldNames ? '' : 'nextCursor')
    ..aOS(4, _omitFieldNames ? '' : 'newerCursor')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GetHistoryResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  GetHistoryResponse copyWith(void Function(GetHistoryResponse) updates) =>
      super.copyWith((message) => updates(message as GetHistoryResponse))
          as GetHistoryResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use GetHistoryResponse() / GetHistoryResponse.new instead')
  static GetHistoryResponse create() => GetHistoryResponse._();
  static $pb.GeneratedMessage $_createMessage() => GetHistoryResponse._();
  @$core.override
  GetHistoryResponse createEmptyInstance() => GetHistoryResponse._();
  @$core.pragma('dart2js:noInline')
  static GetHistoryResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<GetHistoryResponse>(
          GetHistoryResponse.$_createMessage);
  static GetHistoryResponse? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get channelId => $_getSZ(0);
  @$pb.TagNumber(1)
  set channelId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasChannelId() => $_has(0);
  @$pb.TagNumber(1)
  void clearChannelId() => $_clearField(1);

  @$pb.TagNumber(2)
  $pb.PbList<ChannelMessage> get messages => $_getList(1);

  /// For the page before this one; absent at the beginning of the channel.
  @$pb.TagNumber(3)
  $core.String get nextCursor => $_getSZ(2);
  @$pb.TagNumber(3)
  set nextCursor($core.String value) => $_setString(2, value);
  @$pb.TagNumber(3)
  $core.bool hasNextCursor() => $_has(2);
  @$pb.TagNumber(3)
  void clearNextCursor() => $_clearField(3);

  /// For the page after this one, passed as after; absent when this page ends at the newest message.
  /// Only set for a page read with around_message_id or after.
  @$pb.TagNumber(4)
  $core.String get newerCursor => $_getSZ(3);
  @$pb.TagNumber(4)
  set newerCursor($core.String value) => $_setString(3, value);
  @$pb.TagNumber(4)
  $core.bool hasNewerCursor() => $_has(3);
  @$pb.TagNumber(4)
  void clearNewerCursor() => $_clearField(4);
}

/// Deletes a message.
class DeleteMessageRequest extends $pb.GeneratedMessage {
  factory DeleteMessageRequest({
    $core.String? messageId,
  }) {
    final result = DeleteMessageRequest._();
    if (messageId != null) result.messageId = messageId;
    return result;
  }

  DeleteMessageRequest._();

  factory DeleteMessageRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      DeleteMessageRequest()..mergeFromBuffer(data, registry);
  factory DeleteMessageRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      DeleteMessageRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'DeleteMessageRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: DeleteMessageRequest.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'messageId')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  DeleteMessageRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  DeleteMessageRequest copyWith(void Function(DeleteMessageRequest) updates) =>
      super.copyWith((message) => updates(message as DeleteMessageRequest))
          as DeleteMessageRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use DeleteMessageRequest() / DeleteMessageRequest.new instead')
  static DeleteMessageRequest create() => DeleteMessageRequest._();
  static $pb.GeneratedMessage $_createMessage() => DeleteMessageRequest._();
  @$core.override
  DeleteMessageRequest createEmptyInstance() => DeleteMessageRequest._();
  @$core.pragma('dart2js:noInline')
  static DeleteMessageRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<DeleteMessageRequest>(
          DeleteMessageRequest.$_createMessage);
  static DeleteMessageRequest? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get messageId => $_getSZ(0);
  @$pb.TagNumber(1)
  set messageId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasMessageId() => $_has(0);
  @$pb.TagNumber(1)
  void clearMessageId() => $_clearField(1);
}

/// The tombstone.
class DeleteMessageResponse extends $pb.GeneratedMessage {
  factory DeleteMessageResponse({
    ChannelMessage? message,
  }) {
    final result = DeleteMessageResponse._();
    if (message != null) result.message = message;
    return result;
  }

  DeleteMessageResponse._();

  factory DeleteMessageResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      DeleteMessageResponse()..mergeFromBuffer(data, registry);
  factory DeleteMessageResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      DeleteMessageResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'DeleteMessageResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: DeleteMessageResponse.$_createMessage)
    ..aOM<ChannelMessage>(1, _omitFieldNames ? '' : 'message',
        subBuilder: ChannelMessage.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  DeleteMessageResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  DeleteMessageResponse copyWith(
          void Function(DeleteMessageResponse) updates) =>
      super.copyWith((message) => updates(message as DeleteMessageResponse))
          as DeleteMessageResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use DeleteMessageResponse() / DeleteMessageResponse.new instead')
  static DeleteMessageResponse create() => DeleteMessageResponse._();
  static $pb.GeneratedMessage $_createMessage() => DeleteMessageResponse._();
  @$core.override
  DeleteMessageResponse createEmptyInstance() => DeleteMessageResponse._();
  @$core.pragma('dart2js:noInline')
  static DeleteMessageResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<DeleteMessageResponse>(
          DeleteMessageResponse.$_createMessage);
  static DeleteMessageResponse? _defaultInstance;

  @$pb.TagNumber(1)
  ChannelMessage get message => $_getN(0);
  @$pb.TagNumber(1)
  set message(ChannelMessage value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasMessage() => $_has(0);
  @$pb.TagNumber(1)
  void clearMessage() => $_clearField(1);
  @$pb.TagNumber(1)
  ChannelMessage ensureMessage() => $_ensure(0);
}

/// Reports an encrypted message. Every signed field is exactly as the sender signed it.
class ReportMessageRequest extends $pb.GeneratedMessage {
  factory ReportMessageRequest({
    $core.String? messageId,
    $core.String? body,
    $core.String? clientMessageId,
    $fixnum.Int64? clientSentAtUnixMs,
    $core.String? type,
    $core.List<$core.int>? attestation,
    $core.String? reason,
    AttestedFiles? attestedFiles,
    $core.String? updateId,
    $core.Iterable<RevealedFile>? revealedFiles,
    $core.List<$core.int>? senderCertificate,
  }) {
    final result = ReportMessageRequest._();
    if (messageId != null) result.messageId = messageId;
    if (body != null) result.body = body;
    if (clientMessageId != null) result.clientMessageId = clientMessageId;
    if (clientSentAtUnixMs != null)
      result.clientSentAtUnixMs = clientSentAtUnixMs;
    if (type != null) result.type = type;
    if (attestation != null) result.attestation = attestation;
    if (reason != null) result.reason = reason;
    if (attestedFiles != null) result.attestedFiles = attestedFiles;
    if (updateId != null) result.updateId = updateId;
    if (revealedFiles != null) result.revealedFiles.addAll(revealedFiles);
    if (senderCertificate != null) result.senderCertificate = senderCertificate;
    return result;
  }

  ReportMessageRequest._();

  factory ReportMessageRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ReportMessageRequest()..mergeFromBuffer(data, registry);
  factory ReportMessageRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ReportMessageRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ReportMessageRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: ReportMessageRequest.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'messageId')
    ..aOS(2, _omitFieldNames ? '' : 'body')
    ..aOS(3, _omitFieldNames ? '' : 'clientMessageId')
    ..aInt64(4, _omitFieldNames ? '' : 'clientSentAtUnixMs')
    ..aOS(5, _omitFieldNames ? '' : 'type')
    ..a<$core.List<$core.int>>(
        6, _omitFieldNames ? '' : 'attestation', $pb.PbFieldType.OY)
    ..aOS(7, _omitFieldNames ? '' : 'reason')
    ..aOM<AttestedFiles>(8, _omitFieldNames ? '' : 'attestedFiles',
        subBuilder: AttestedFiles.$_createMessage)
    ..aOS(9, _omitFieldNames ? '' : 'updateId')
    ..pPM<RevealedFile>(10, _omitFieldNames ? '' : 'revealedFiles',
        subBuilder: RevealedFile.$_createMessage)
    ..a<$core.List<$core.int>>(
        11, _omitFieldNames ? '' : 'senderCertificate', $pb.PbFieldType.OY)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ReportMessageRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ReportMessageRequest copyWith(void Function(ReportMessageRequest) updates) =>
      super.copyWith((message) => updates(message as ReportMessageRequest))
          as ReportMessageRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use ReportMessageRequest() / ReportMessageRequest.new instead')
  static ReportMessageRequest create() => ReportMessageRequest._();
  static $pb.GeneratedMessage $_createMessage() => ReportMessageRequest._();
  @$core.override
  ReportMessageRequest createEmptyInstance() => ReportMessageRequest._();
  @$core.pragma('dart2js:noInline')
  static ReportMessageRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<ReportMessageRequest>(
          ReportMessageRequest.$_createMessage);
  static ReportMessageRequest? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get messageId => $_getSZ(0);
  @$pb.TagNumber(1)
  set messageId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasMessageId() => $_has(0);
  @$pb.TagNumber(1)
  void clearMessageId() => $_clearField(1);

  /// The decrypted text the reporter reveals. Empty only for a message that carries files and has no
  /// caption (moderation.report_files.v1; an older server refuses that as invalid_message).
  @$pb.TagNumber(2)
  $core.String get body => $_getSZ(1);
  @$pb.TagNumber(2)
  set body($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasBody() => $_has(1);
  @$pb.TagNumber(2)
  void clearBody() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.String get clientMessageId => $_getSZ(2);
  @$pb.TagNumber(3)
  set clientMessageId($core.String value) => $_setString(2, value);
  @$pb.TagNumber(3)
  $core.bool hasClientMessageId() => $_has(2);
  @$pb.TagNumber(3)
  void clearClientMessageId() => $_clearField(3);

  @$pb.TagNumber(4)
  $fixnum.Int64 get clientSentAtUnixMs => $_getI64(3);
  @$pb.TagNumber(4)
  set clientSentAtUnixMs($fixnum.Int64 value) => $_setInt64(3, value);
  @$pb.TagNumber(4)
  $core.bool hasClientSentAtUnixMs() => $_has(3);
  @$pb.TagNumber(4)
  void clearClientSentAtUnixMs() => $_clearField(4);

  /// The payload type, e.g. "text" or "files".
  @$pb.TagNumber(5)
  $core.String get type => $_getSZ(4);
  @$pb.TagNumber(5)
  set type($core.String value) => $_setString(4, value);
  @$pb.TagNumber(5)
  $core.bool hasType() => $_has(4);
  @$pb.TagNumber(5)
  void clearType() => $_clearField(5);

  /// The sender device's Ed25519 signature.
  @$pb.TagNumber(6)
  $core.List<$core.int> get attestation => $_getN(5);
  @$pb.TagNumber(6)
  set attestation($core.List<$core.int> value) => $_setBytes(5, value);
  @$pb.TagNumber(6)
  $core.bool hasAttestation() => $_has(5);
  @$pb.TagNumber(6)
  void clearAttestation() => $_clearField(6);

  /// At most 500 characters.
  @$pb.TagNumber(7)
  $core.String get reason => $_getSZ(6);
  @$pb.TagNumber(7)
  set reason($core.String value) => $_setString(6, value);
  @$pb.TagNumber(7)
  $core.bool hasReason() => $_has(6);
  @$pb.TagNumber(7)
  void clearReason() => $_clearField(7);

  /// Present for a message that carries files: the attestation is then a v2 one.
  @$pb.TagNumber(8)
  AttestedFiles get attestedFiles => $_getN(7);
  @$pb.TagNumber(8)
  set attestedFiles(AttestedFiles value) => $_setField(8, value);
  @$pb.TagNumber(8)
  $core.bool hasAttestedFiles() => $_has(7);
  @$pb.TagNumber(8)
  void clearAttestedFiles() => $_clearField(8);
  @$pb.TagNumber(8)
  AttestedFiles ensureAttestedFiles() => $_ensure(7);

  /// When the text reported is an edit's: the update that made it. Every signed field is then the
  /// edit's, and the signature its device's.
  @$pb.TagNumber(9)
  $core.String get updateId => $_getSZ(8);
  @$pb.TagNumber(9)
  set updateId($core.String value) => $_setString(8, value);
  @$pb.TagNumber(9)
  $core.bool hasUpdateId() => $_has(8);
  @$pb.TagNumber(9)
  void clearUpdateId() => $_clearField(9);

  /// The keys of the message's files and their previews, so administrators can open them. One the
  /// message does not carry is ignored. Sent with an edit too, whose attestation covers no files.
  /// Capability moderation.report_files.v1; an older server ignores it.
  @$pb.TagNumber(10)
  $pb.PbList<RevealedFile> get revealedFiles => $_getList(9);

  /// The device certificate the encryption proved the sender had. Decides only when the attestation is not
  /// by the key registered for that device: an account can certify two keys for one device and join a
  /// group with the one the server does not know. It counts if the same identity key certified both.
  /// An older server ignores it.
  @$pb.TagNumber(11)
  $core.List<$core.int> get senderCertificate => $_getN(10);
  @$pb.TagNumber(11)
  set senderCertificate($core.List<$core.int> value) => $_setBytes(10, value);
  @$pb.TagNumber(11)
  $core.bool hasSenderCertificate() => $_has(10);
  @$pb.TagNumber(11)
  void clearSenderCertificate() => $_clearField(11);
}

/// Updates a message.
class SendMessageUpdateRequest extends $pb.GeneratedMessage {
  factory SendMessageUpdateRequest({
    $core.String? messageId,
    $core.List<$core.int>? update,
  }) {
    final result = SendMessageUpdateRequest._();
    if (messageId != null) result.messageId = messageId;
    if (update != null) result.update = update;
    return result;
  }

  SendMessageUpdateRequest._();

  factory SendMessageUpdateRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SendMessageUpdateRequest()..mergeFromBuffer(data, registry);
  factory SendMessageUpdateRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SendMessageUpdateRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SendMessageUpdateRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: SendMessageUpdateRequest.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'messageId')
    ..a<$core.List<$core.int>>(
        2, _omitFieldNames ? '' : 'update', $pb.PbFieldType.OY)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SendMessageUpdateRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SendMessageUpdateRequest copyWith(
          void Function(SendMessageUpdateRequest) updates) =>
      super.copyWith((message) => updates(message as SendMessageUpdateRequest))
          as SendMessageUpdateRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use SendMessageUpdateRequest() / SendMessageUpdateRequest.new instead')
  static SendMessageUpdateRequest create() => SendMessageUpdateRequest._();
  static $pb.GeneratedMessage $_createMessage() => SendMessageUpdateRequest._();
  @$core.override
  SendMessageUpdateRequest createEmptyInstance() =>
      SendMessageUpdateRequest._();
  @$core.pragma('dart2js:noInline')
  static SendMessageUpdateRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<SendMessageUpdateRequest>(
          SendMessageUpdateRequest.$_createMessage);
  static SendMessageUpdateRequest? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get messageId => $_getSZ(0);
  @$pb.TagNumber(1)
  set messageId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasMessageId() => $_has(0);
  @$pb.TagNumber(1)
  void clearMessageId() => $_clearField(1);

  /// The MLS application message the sender's device encrypted in the group's current epoch.
  @$pb.TagNumber(2)
  $core.List<$core.int> get update => $_getN(1);
  @$pb.TagNumber(2)
  set update($core.List<$core.int> value) => $_setBytes(1, value);
  @$pb.TagNumber(2)
  $core.bool hasUpdate() => $_has(1);
  @$pb.TagNumber(2)
  void clearUpdate() => $_clearField(2);
}

/// The stored update, with its real id and time.
class SendMessageUpdateResponse extends $pb.GeneratedMessage {
  factory SendMessageUpdateResponse({
    MessageUpdate? update,
  }) {
    final result = SendMessageUpdateResponse._();
    if (update != null) result.update = update;
    return result;
  }

  SendMessageUpdateResponse._();

  factory SendMessageUpdateResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SendMessageUpdateResponse()..mergeFromBuffer(data, registry);
  factory SendMessageUpdateResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SendMessageUpdateResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SendMessageUpdateResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: SendMessageUpdateResponse.$_createMessage)
    ..aOM<MessageUpdate>(1, _omitFieldNames ? '' : 'update',
        subBuilder: MessageUpdate.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SendMessageUpdateResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SendMessageUpdateResponse copyWith(
          void Function(SendMessageUpdateResponse) updates) =>
      super.copyWith((message) => updates(message as SendMessageUpdateResponse))
          as SendMessageUpdateResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use SendMessageUpdateResponse() / SendMessageUpdateResponse.new instead')
  static SendMessageUpdateResponse create() => SendMessageUpdateResponse._();
  static $pb.GeneratedMessage $_createMessage() =>
      SendMessageUpdateResponse._();
  @$core.override
  SendMessageUpdateResponse createEmptyInstance() =>
      SendMessageUpdateResponse._();
  @$core.pragma('dart2js:noInline')
  static SendMessageUpdateResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<SendMessageUpdateResponse>(
          SendMessageUpdateResponse.$_createMessage);
  static SendMessageUpdateResponse? _defaultInstance;

  @$pb.TagNumber(1)
  MessageUpdate get update => $_getN(0);
  @$pb.TagNumber(1)
  set update(MessageUpdate value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasUpdate() => $_has(0);
  @$pb.TagNumber(1)
  void clearUpdate() => $_clearField(1);
  @$pb.TagNumber(1)
  MessageUpdate ensureUpdate() => $_ensure(0);
}

/// Takes an update back.
class DeleteMessageUpdateRequest extends $pb.GeneratedMessage {
  factory DeleteMessageUpdateRequest({
    $core.String? updateId,
  }) {
    final result = DeleteMessageUpdateRequest._();
    if (updateId != null) result.updateId = updateId;
    return result;
  }

  DeleteMessageUpdateRequest._();

  factory DeleteMessageUpdateRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      DeleteMessageUpdateRequest()..mergeFromBuffer(data, registry);
  factory DeleteMessageUpdateRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      DeleteMessageUpdateRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'DeleteMessageUpdateRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: DeleteMessageUpdateRequest.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'updateId')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  DeleteMessageUpdateRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  DeleteMessageUpdateRequest copyWith(
          void Function(DeleteMessageUpdateRequest) updates) =>
      super.copyWith(
              (message) => updates(message as DeleteMessageUpdateRequest))
          as DeleteMessageUpdateRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use DeleteMessageUpdateRequest() / DeleteMessageUpdateRequest.new instead')
  static DeleteMessageUpdateRequest create() => DeleteMessageUpdateRequest._();
  static $pb.GeneratedMessage $_createMessage() =>
      DeleteMessageUpdateRequest._();
  @$core.override
  DeleteMessageUpdateRequest createEmptyInstance() =>
      DeleteMessageUpdateRequest._();
  @$core.pragma('dart2js:noInline')
  static DeleteMessageUpdateRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<DeleteMessageUpdateRequest>(
          DeleteMessageUpdateRequest.$_createMessage);
  static DeleteMessageUpdateRequest? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get updateId => $_getSZ(0);
  @$pb.TagNumber(1)
  set updateId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasUpdateId() => $_has(0);
  @$pb.TagNumber(1)
  void clearUpdateId() => $_clearField(1);
}

/// changed is false when it was already gone.
class DeleteMessageUpdateResponse extends $pb.GeneratedMessage {
  factory DeleteMessageUpdateResponse({
    $core.bool? changed,
  }) {
    final result = DeleteMessageUpdateResponse._();
    if (changed != null) result.changed = changed;
    return result;
  }

  DeleteMessageUpdateResponse._();

  factory DeleteMessageUpdateResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      DeleteMessageUpdateResponse()..mergeFromBuffer(data, registry);
  factory DeleteMessageUpdateResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      DeleteMessageUpdateResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'DeleteMessageUpdateResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: DeleteMessageUpdateResponse.$_createMessage)
    ..aOB(1, _omitFieldNames ? '' : 'changed')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  DeleteMessageUpdateResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  DeleteMessageUpdateResponse copyWith(
          void Function(DeleteMessageUpdateResponse) updates) =>
      super.copyWith(
              (message) => updates(message as DeleteMessageUpdateResponse))
          as DeleteMessageUpdateResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use DeleteMessageUpdateResponse() / DeleteMessageUpdateResponse.new instead')
  static DeleteMessageUpdateResponse create() =>
      DeleteMessageUpdateResponse._();
  static $pb.GeneratedMessage $_createMessage() =>
      DeleteMessageUpdateResponse._();
  @$core.override
  DeleteMessageUpdateResponse createEmptyInstance() =>
      DeleteMessageUpdateResponse._();
  @$core.pragma('dart2js:noInline')
  static DeleteMessageUpdateResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<DeleteMessageUpdateResponse>(
          DeleteMessageUpdateResponse.$_createMessage);
  static DeleteMessageUpdateResponse? _defaultInstance;

  @$pb.TagNumber(1)
  $core.bool get changed => $_getBF(0);
  @$pb.TagNumber(1)
  set changed($core.bool value) => $_setBool(0, value);
  @$pb.TagNumber(1)
  $core.bool hasChanged() => $_has(0);
  @$pb.TagNumber(1)
  void clearChanged() => $_clearField(1);
}

/// Reads one page of a channel's updates.
class ListMessageUpdatesRequest extends $pb.GeneratedMessage {
  factory ListMessageUpdatesRequest({
    $core.String? channelId,
    $core.String? before,
    $core.int? limit,
  }) {
    final result = ListMessageUpdatesRequest._();
    if (channelId != null) result.channelId = channelId;
    if (before != null) result.before = before;
    if (limit != null) result.limit = limit;
    return result;
  }

  ListMessageUpdatesRequest._();

  factory ListMessageUpdatesRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ListMessageUpdatesRequest()..mergeFromBuffer(data, registry);
  factory ListMessageUpdatesRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ListMessageUpdatesRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ListMessageUpdatesRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: ListMessageUpdatesRequest.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'channelId')
    ..aOS(2, _omitFieldNames ? '' : 'before')
    ..aI(3, _omitFieldNames ? '' : 'limit')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ListMessageUpdatesRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ListMessageUpdatesRequest copyWith(
          void Function(ListMessageUpdatesRequest) updates) =>
      super.copyWith((message) => updates(message as ListMessageUpdatesRequest))
          as ListMessageUpdatesRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use ListMessageUpdatesRequest() / ListMessageUpdatesRequest.new instead')
  static ListMessageUpdatesRequest create() => ListMessageUpdatesRequest._();
  static $pb.GeneratedMessage $_createMessage() =>
      ListMessageUpdatesRequest._();
  @$core.override
  ListMessageUpdatesRequest createEmptyInstance() =>
      ListMessageUpdatesRequest._();
  @$core.pragma('dart2js:noInline')
  static ListMessageUpdatesRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<ListMessageUpdatesRequest>(
          ListMessageUpdatesRequest.$_createMessage);
  static ListMessageUpdatesRequest? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get channelId => $_getSZ(0);
  @$pb.TagNumber(1)
  set channelId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasChannelId() => $_has(0);
  @$pb.TagNumber(1)
  void clearChannelId() => $_clearField(1);

  /// next_cursor from the previous page, passed back untouched; absent for the newest updates.
  @$pb.TagNumber(2)
  $core.String get before => $_getSZ(1);
  @$pb.TagNumber(2)
  set before($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasBefore() => $_has(1);
  @$pb.TagNumber(2)
  void clearBefore() => $_clearField(2);

  /// Absent: the server's default page size. More than its maximum is trimmed.
  @$pb.TagNumber(3)
  $core.int get limit => $_getIZ(2);
  @$pb.TagNumber(3)
  set limit($core.int value) => $_setSignedInt32(2, value);
  @$pb.TagNumber(3)
  $core.bool hasLimit() => $_has(2);
  @$pb.TagNumber(3)
  void clearLimit() => $_clearField(3);
}

/// One page, oldest first.
class ListMessageUpdatesResponse extends $pb.GeneratedMessage {
  factory ListMessageUpdatesResponse({
    $core.Iterable<MessageUpdate>? updates,
    $core.String? nextCursor,
  }) {
    final result = ListMessageUpdatesResponse._();
    if (updates != null) result.updates.addAll(updates);
    if (nextCursor != null) result.nextCursor = nextCursor;
    return result;
  }

  ListMessageUpdatesResponse._();

  factory ListMessageUpdatesResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ListMessageUpdatesResponse()..mergeFromBuffer(data, registry);
  factory ListMessageUpdatesResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ListMessageUpdatesResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ListMessageUpdatesResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: ListMessageUpdatesResponse.$_createMessage)
    ..pPM<MessageUpdate>(1, _omitFieldNames ? '' : 'updates',
        subBuilder: MessageUpdate.$_createMessage)
    ..aOS(2, _omitFieldNames ? '' : 'nextCursor')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ListMessageUpdatesResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ListMessageUpdatesResponse copyWith(
          void Function(ListMessageUpdatesResponse) updates) =>
      super.copyWith(
              (message) => updates(message as ListMessageUpdatesResponse))
          as ListMessageUpdatesResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use ListMessageUpdatesResponse() / ListMessageUpdatesResponse.new instead')
  static ListMessageUpdatesResponse create() => ListMessageUpdatesResponse._();
  static $pb.GeneratedMessage $_createMessage() =>
      ListMessageUpdatesResponse._();
  @$core.override
  ListMessageUpdatesResponse createEmptyInstance() =>
      ListMessageUpdatesResponse._();
  @$core.pragma('dart2js:noInline')
  static ListMessageUpdatesResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<ListMessageUpdatesResponse>(
          ListMessageUpdatesResponse.$_createMessage);
  static ListMessageUpdatesResponse? _defaultInstance;

  @$pb.TagNumber(1)
  $pb.PbList<MessageUpdate> get updates => $_getList(0);

  /// For the page before this one; absent at the first update in the channel.
  @$pb.TagNumber(2)
  $core.String get nextCursor => $_getSZ(1);
  @$pb.TagNumber(2)
  set nextCursor($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasNextCursor() => $_has(1);
  @$pb.TagNumber(2)
  void clearNextCursor() => $_clearField(2);
}

/// Says the caller is writing in a channel.
class NotifyTypingRequest extends $pb.GeneratedMessage {
  factory NotifyTypingRequest({
    $core.String? channelId,
  }) {
    final result = NotifyTypingRequest._();
    if (channelId != null) result.channelId = channelId;
    return result;
  }

  NotifyTypingRequest._();

  factory NotifyTypingRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      NotifyTypingRequest()..mergeFromBuffer(data, registry);
  factory NotifyTypingRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      NotifyTypingRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'NotifyTypingRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: NotifyTypingRequest.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'channelId')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  NotifyTypingRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  NotifyTypingRequest copyWith(void Function(NotifyTypingRequest) updates) =>
      super.copyWith((message) => updates(message as NotifyTypingRequest))
          as NotifyTypingRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core
      .Deprecated('Use NotifyTypingRequest() / NotifyTypingRequest.new instead')
  static NotifyTypingRequest create() => NotifyTypingRequest._();
  static $pb.GeneratedMessage $_createMessage() => NotifyTypingRequest._();
  @$core.override
  NotifyTypingRequest createEmptyInstance() => NotifyTypingRequest._();
  @$core.pragma('dart2js:noInline')
  static NotifyTypingRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<NotifyTypingRequest>(
          NotifyTypingRequest.$_createMessage);
  static NotifyTypingRequest? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get channelId => $_getSZ(0);
  @$pb.TagNumber(1)
  set channelId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasChannelId() => $_has(0);
  @$pb.TagNumber(1)
  void clearChannelId() => $_clearField(1);
}

/// Said, or ignored.
class NotifyTypingResponse extends $pb.GeneratedMessage {
  factory NotifyTypingResponse() => NotifyTypingResponse._();

  NotifyTypingResponse._();

  factory NotifyTypingResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      NotifyTypingResponse()..mergeFromBuffer(data, registry);
  factory NotifyTypingResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      NotifyTypingResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'NotifyTypingResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: NotifyTypingResponse.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  NotifyTypingResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  NotifyTypingResponse copyWith(void Function(NotifyTypingResponse) updates) =>
      super.copyWith((message) => updates(message as NotifyTypingResponse))
          as NotifyTypingResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use NotifyTypingResponse() / NotifyTypingResponse.new instead')
  static NotifyTypingResponse create() => NotifyTypingResponse._();
  static $pb.GeneratedMessage $_createMessage() => NotifyTypingResponse._();
  @$core.override
  NotifyTypingResponse createEmptyInstance() => NotifyTypingResponse._();
  @$core.pragma('dart2js:noInline')
  static NotifyTypingResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<NotifyTypingResponse>(
          NotifyTypingResponse.$_createMessage);
  static NotifyTypingResponse? _defaultInstance;
}

/// The stored report.
class ReportMessageResponse extends $pb.GeneratedMessage {
  factory ReportMessageResponse({
    MessageReport? report,
  }) {
    final result = ReportMessageResponse._();
    if (report != null) result.report = report;
    return result;
  }

  ReportMessageResponse._();

  factory ReportMessageResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ReportMessageResponse()..mergeFromBuffer(data, registry);
  factory ReportMessageResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ReportMessageResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ReportMessageResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: ReportMessageResponse.$_createMessage)
    ..aOM<MessageReport>(1, _omitFieldNames ? '' : 'report',
        subBuilder: MessageReport.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ReportMessageResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ReportMessageResponse copyWith(
          void Function(ReportMessageResponse) updates) =>
      super.copyWith((message) => updates(message as ReportMessageResponse))
          as ReportMessageResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use ReportMessageResponse() / ReportMessageResponse.new instead')
  static ReportMessageResponse create() => ReportMessageResponse._();
  static $pb.GeneratedMessage $_createMessage() => ReportMessageResponse._();
  @$core.override
  ReportMessageResponse createEmptyInstance() => ReportMessageResponse._();
  @$core.pragma('dart2js:noInline')
  static ReportMessageResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<ReportMessageResponse>(
          ReportMessageResponse.$_createMessage);
  static ReportMessageResponse? _defaultInstance;

  @$pb.TagNumber(1)
  MessageReport get report => $_getN(0);
  @$pb.TagNumber(1)
  set report(MessageReport value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasReport() => $_has(0);
  @$pb.TagNumber(1)
  void clearReport() => $_clearField(1);
  @$pb.TagNumber(1)
  MessageReport ensureReport() => $_ensure(0);
}

/// Asks for one page of reports.
class ListReportsRequest extends $pb.GeneratedMessage {
  factory ListReportsRequest({
    $core.String? channelId,
    $core.Iterable<ReportStatus>? statuses,
    $core.String? before,
    $core.int? limit,
  }) {
    final result = ListReportsRequest._();
    if (channelId != null) result.channelId = channelId;
    if (statuses != null) result.statuses.addAll(statuses);
    if (before != null) result.before = before;
    if (limit != null) result.limit = limit;
    return result;
  }

  ListReportsRequest._();

  factory ListReportsRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ListReportsRequest()..mergeFromBuffer(data, registry);
  factory ListReportsRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ListReportsRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ListReportsRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: ListReportsRequest.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'channelId')
    ..pc<ReportStatus>(2, _omitFieldNames ? '' : 'statuses', $pb.PbFieldType.KE,
        valueOf: ReportStatus.valueOf,
        enumValues: ReportStatus.values,
        defaultEnumValue: ReportStatus.REPORT_STATUS_UNSPECIFIED)
    ..aOS(3, _omitFieldNames ? '' : 'before')
    ..aI(4, _omitFieldNames ? '' : 'limit')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ListReportsRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ListReportsRequest copyWith(void Function(ListReportsRequest) updates) =>
      super.copyWith((message) => updates(message as ListReportsRequest))
          as ListReportsRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use ListReportsRequest() / ListReportsRequest.new instead')
  static ListReportsRequest create() => ListReportsRequest._();
  static $pb.GeneratedMessage $_createMessage() => ListReportsRequest._();
  @$core.override
  ListReportsRequest createEmptyInstance() => ListReportsRequest._();
  @$core.pragma('dart2js:noInline')
  static ListReportsRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<ListReportsRequest>(
          ListReportsRequest.$_createMessage);
  static ListReportsRequest? _defaultInstance;

  /// A channel's reports; empty for every channel's.
  @$pb.TagNumber(1)
  $core.String get channelId => $_getSZ(0);
  @$pb.TagNumber(1)
  set channelId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasChannelId() => $_has(0);
  @$pb.TagNumber(1)
  void clearChannelId() => $_clearField(1);

  /// Only reports in one of these; empty for every status.
  @$pb.TagNumber(2)
  $pb.PbList<ReportStatus> get statuses => $_getList(1);

  /// next_cursor from the previous page, passed back untouched; absent for the newest reports.
  @$pb.TagNumber(3)
  $core.String get before => $_getSZ(2);
  @$pb.TagNumber(3)
  set before($core.String value) => $_setString(2, value);
  @$pb.TagNumber(3)
  $core.bool hasBefore() => $_has(2);
  @$pb.TagNumber(3)
  void clearBefore() => $_clearField(3);

  /// Absent: the server's default page size. More than its maximum is trimmed.
  @$pb.TagNumber(4)
  $core.int get limit => $_getIZ(3);
  @$pb.TagNumber(4)
  set limit($core.int value) => $_setSignedInt32(3, value);
  @$pb.TagNumber(4)
  $core.bool hasLimit() => $_has(3);
  @$pb.TagNumber(4)
  void clearLimit() => $_clearField(4);
}

/// One page of reports, newest reported first.
class ListReportsResponse extends $pb.GeneratedMessage {
  factory ListReportsResponse({
    $core.Iterable<MessageReport>? reports,
    $core.String? nextCursor,
  }) {
    final result = ListReportsResponse._();
    if (reports != null) result.reports.addAll(reports);
    if (nextCursor != null) result.nextCursor = nextCursor;
    return result;
  }

  ListReportsResponse._();

  factory ListReportsResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ListReportsResponse()..mergeFromBuffer(data, registry);
  factory ListReportsResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ListReportsResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ListReportsResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: ListReportsResponse.$_createMessage)
    ..pPM<MessageReport>(1, _omitFieldNames ? '' : 'reports',
        subBuilder: MessageReport.$_createMessage)
    ..aOS(2, _omitFieldNames ? '' : 'nextCursor')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ListReportsResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ListReportsResponse copyWith(void Function(ListReportsResponse) updates) =>
      super.copyWith((message) => updates(message as ListReportsResponse))
          as ListReportsResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core
      .Deprecated('Use ListReportsResponse() / ListReportsResponse.new instead')
  static ListReportsResponse create() => ListReportsResponse._();
  static $pb.GeneratedMessage $_createMessage() => ListReportsResponse._();
  @$core.override
  ListReportsResponse createEmptyInstance() => ListReportsResponse._();
  @$core.pragma('dart2js:noInline')
  static ListReportsResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<ListReportsResponse>(
          ListReportsResponse.$_createMessage);
  static ListReportsResponse? _defaultInstance;

  @$pb.TagNumber(1)
  $pb.PbList<MessageReport> get reports => $_getList(0);

  /// For the page after this one; absent on the last page.
  @$pb.TagNumber(2)
  $core.String get nextCursor => $_getSZ(1);
  @$pb.TagNumber(2)
  set nextCursor($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasNextCursor() => $_has(1);
  @$pb.TagNumber(2)
  void clearNextCursor() => $_clearField(2);
}

/// Resolves, dismisses or reopens a report.
class ResolveReportRequest extends $pb.GeneratedMessage {
  factory ResolveReportRequest({
    $core.String? reportId,
    ReportStatus? status,
    $core.String? note,
  }) {
    final result = ResolveReportRequest._();
    if (reportId != null) result.reportId = reportId;
    if (status != null) result.status = status;
    if (note != null) result.note = note;
    return result;
  }

  ResolveReportRequest._();

  factory ResolveReportRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ResolveReportRequest()..mergeFromBuffer(data, registry);
  factory ResolveReportRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ResolveReportRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ResolveReportRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: ResolveReportRequest.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'reportId')
    ..aE<ReportStatus>(2, _omitFieldNames ? '' : 'status',
        enumValues: ReportStatus.values)
    ..aOS(3, _omitFieldNames ? '' : 'note')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ResolveReportRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ResolveReportRequest copyWith(void Function(ResolveReportRequest) updates) =>
      super.copyWith((message) => updates(message as ResolveReportRequest))
          as ResolveReportRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use ResolveReportRequest() / ResolveReportRequest.new instead')
  static ResolveReportRequest create() => ResolveReportRequest._();
  static $pb.GeneratedMessage $_createMessage() => ResolveReportRequest._();
  @$core.override
  ResolveReportRequest createEmptyInstance() => ResolveReportRequest._();
  @$core.pragma('dart2js:noInline')
  static ResolveReportRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<ResolveReportRequest>(
          ResolveReportRequest.$_createMessage);
  static ResolveReportRequest? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get reportId => $_getSZ(0);
  @$pb.TagNumber(1)
  set reportId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasReportId() => $_has(0);
  @$pb.TagNumber(1)
  void clearReportId() => $_clearField(1);

  /// RESOLVED or DISMISSED closes it; OPEN opens it again and forgets who closed it. UNSPECIFIED is refused.
  @$pb.TagNumber(2)
  ReportStatus get status => $_getN(1);
  @$pb.TagNumber(2)
  set status(ReportStatus value) => $_setField(2, value);
  @$pb.TagNumber(2)
  $core.bool hasStatus() => $_has(1);
  @$pb.TagNumber(2)
  void clearStatus() => $_clearField(2);

  /// At most 500 characters; ignored when reopening.
  @$pb.TagNumber(3)
  $core.String get note => $_getSZ(2);
  @$pb.TagNumber(3)
  set note($core.String value) => $_setString(2, value);
  @$pb.TagNumber(3)
  $core.bool hasNote() => $_has(2);
  @$pb.TagNumber(3)
  void clearNote() => $_clearField(3);
}

/// The report as it now stands.
class ResolveReportResponse extends $pb.GeneratedMessage {
  factory ResolveReportResponse({
    MessageReport? report,
  }) {
    final result = ResolveReportResponse._();
    if (report != null) result.report = report;
    return result;
  }

  ResolveReportResponse._();

  factory ResolveReportResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ResolveReportResponse()..mergeFromBuffer(data, registry);
  factory ResolveReportResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ResolveReportResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ResolveReportResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: ResolveReportResponse.$_createMessage)
    ..aOM<MessageReport>(1, _omitFieldNames ? '' : 'report',
        subBuilder: MessageReport.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ResolveReportResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ResolveReportResponse copyWith(
          void Function(ResolveReportResponse) updates) =>
      super.copyWith((message) => updates(message as ResolveReportResponse))
          as ResolveReportResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use ResolveReportResponse() / ResolveReportResponse.new instead')
  static ResolveReportResponse create() => ResolveReportResponse._();
  static $pb.GeneratedMessage $_createMessage() => ResolveReportResponse._();
  @$core.override
  ResolveReportResponse createEmptyInstance() => ResolveReportResponse._();
  @$core.pragma('dart2js:noInline')
  static ResolveReportResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<ResolveReportResponse>(
          ResolveReportResponse.$_createMessage);
  static ResolveReportResponse? _defaultInstance;

  @$pb.TagNumber(1)
  MessageReport get report => $_getN(0);
  @$pb.TagNumber(1)
  set report(MessageReport value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasReport() => $_has(0);
  @$pb.TagNumber(1)
  void clearReport() => $_clearField(1);
  @$pb.TagNumber(1)
  MessageReport ensureReport() => $_ensure(0);
}

/// A message pinned to its channel. Deleting the message unpins it.
class MessagePin extends $pb.GeneratedMessage {
  factory MessagePin({
    $core.String? messageId,
    $core.String? channelId,
    $core.String? pinnedBy,
    $1.Timestamp? pinnedAt,
  }) {
    final result = MessagePin._();
    if (messageId != null) result.messageId = messageId;
    if (channelId != null) result.channelId = channelId;
    if (pinnedBy != null) result.pinnedBy = pinnedBy;
    if (pinnedAt != null) result.pinnedAt = pinnedAt;
    return result;
  }

  MessagePin._();

  factory MessagePin.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      MessagePin()..mergeFromBuffer(data, registry);
  factory MessagePin.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      MessagePin()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'MessagePin',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: MessagePin.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'messageId')
    ..aOS(2, _omitFieldNames ? '' : 'channelId')
    ..aOS(3, _omitFieldNames ? '' : 'pinnedBy')
    ..aOM<$1.Timestamp>(4, _omitFieldNames ? '' : 'pinnedAt',
        subBuilder: $1.Timestamp.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  MessagePin clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  MessagePin copyWith(void Function(MessagePin) updates) =>
      super.copyWith((message) => updates(message as MessagePin)) as MessagePin;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use MessagePin() / MessagePin.new instead')
  static MessagePin create() => MessagePin._();
  static $pb.GeneratedMessage $_createMessage() => MessagePin._();
  @$core.override
  MessagePin createEmptyInstance() => MessagePin._();
  @$core.pragma('dart2js:noInline')
  static MessagePin getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<MessagePin>(MessagePin.$_createMessage);
  static MessagePin? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get messageId => $_getSZ(0);
  @$pb.TagNumber(1)
  set messageId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasMessageId() => $_has(0);
  @$pb.TagNumber(1)
  void clearMessageId() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.String get channelId => $_getSZ(1);
  @$pb.TagNumber(2)
  set channelId($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasChannelId() => $_has(1);
  @$pb.TagNumber(2)
  void clearChannelId() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.String get pinnedBy => $_getSZ(2);
  @$pb.TagNumber(3)
  set pinnedBy($core.String value) => $_setString(2, value);
  @$pb.TagNumber(3)
  $core.bool hasPinnedBy() => $_has(2);
  @$pb.TagNumber(3)
  void clearPinnedBy() => $_clearField(3);

  @$pb.TagNumber(4)
  $1.Timestamp get pinnedAt => $_getN(3);
  @$pb.TagNumber(4)
  set pinnedAt($1.Timestamp value) => $_setField(4, value);
  @$pb.TagNumber(4)
  $core.bool hasPinnedAt() => $_has(3);
  @$pb.TagNumber(4)
  void clearPinnedAt() => $_clearField(4);
  @$pb.TagNumber(4)
  $1.Timestamp ensurePinnedAt() => $_ensure(3);
}

/// A pin and its message, as history gives it (with its files and updates).
class PinnedMessage extends $pb.GeneratedMessage {
  factory PinnedMessage({
    MessagePin? pin,
    ChannelMessage? message,
  }) {
    final result = PinnedMessage._();
    if (pin != null) result.pin = pin;
    if (message != null) result.message = message;
    return result;
  }

  PinnedMessage._();

  factory PinnedMessage.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      PinnedMessage()..mergeFromBuffer(data, registry);
  factory PinnedMessage.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      PinnedMessage()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'PinnedMessage',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: PinnedMessage.$_createMessage)
    ..aOM<MessagePin>(1, _omitFieldNames ? '' : 'pin',
        subBuilder: MessagePin.$_createMessage)
    ..aOM<ChannelMessage>(2, _omitFieldNames ? '' : 'message',
        subBuilder: ChannelMessage.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PinnedMessage clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PinnedMessage copyWith(void Function(PinnedMessage) updates) =>
      super.copyWith((message) => updates(message as PinnedMessage))
          as PinnedMessage;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use PinnedMessage() / PinnedMessage.new instead')
  static PinnedMessage create() => PinnedMessage._();
  static $pb.GeneratedMessage $_createMessage() => PinnedMessage._();
  @$core.override
  PinnedMessage createEmptyInstance() => PinnedMessage._();
  @$core.pragma('dart2js:noInline')
  static PinnedMessage getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<PinnedMessage>(
          PinnedMessage.$_createMessage);
  static PinnedMessage? _defaultInstance;

  @$pb.TagNumber(1)
  MessagePin get pin => $_getN(0);
  @$pb.TagNumber(1)
  set pin(MessagePin value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasPin() => $_has(0);
  @$pb.TagNumber(1)
  void clearPin() => $_clearField(1);
  @$pb.TagNumber(1)
  MessagePin ensurePin() => $_ensure(0);

  @$pb.TagNumber(2)
  ChannelMessage get message => $_getN(1);
  @$pb.TagNumber(2)
  set message(ChannelMessage value) => $_setField(2, value);
  @$pb.TagNumber(2)
  $core.bool hasMessage() => $_has(1);
  @$pb.TagNumber(2)
  void clearMessage() => $_clearField(2);
  @$pb.TagNumber(2)
  ChannelMessage ensureMessage() => $_ensure(1);
}

/// Pins a message.
class PinMessageRequest extends $pb.GeneratedMessage {
  factory PinMessageRequest({
    $core.String? messageId,
  }) {
    final result = PinMessageRequest._();
    if (messageId != null) result.messageId = messageId;
    return result;
  }

  PinMessageRequest._();

  factory PinMessageRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      PinMessageRequest()..mergeFromBuffer(data, registry);
  factory PinMessageRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      PinMessageRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'PinMessageRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: PinMessageRequest.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'messageId')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PinMessageRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PinMessageRequest copyWith(void Function(PinMessageRequest) updates) =>
      super.copyWith((message) => updates(message as PinMessageRequest))
          as PinMessageRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use PinMessageRequest() / PinMessageRequest.new instead')
  static PinMessageRequest create() => PinMessageRequest._();
  static $pb.GeneratedMessage $_createMessage() => PinMessageRequest._();
  @$core.override
  PinMessageRequest createEmptyInstance() => PinMessageRequest._();
  @$core.pragma('dart2js:noInline')
  static PinMessageRequest getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<PinMessageRequest>(
          PinMessageRequest.$_createMessage);
  static PinMessageRequest? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get messageId => $_getSZ(0);
  @$pb.TagNumber(1)
  set messageId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasMessageId() => $_has(0);
  @$pb.TagNumber(1)
  void clearMessageId() => $_clearField(1);
}

/// The pin.
class PinMessageResponse extends $pb.GeneratedMessage {
  factory PinMessageResponse({
    MessagePin? pin,
  }) {
    final result = PinMessageResponse._();
    if (pin != null) result.pin = pin;
    return result;
  }

  PinMessageResponse._();

  factory PinMessageResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      PinMessageResponse()..mergeFromBuffer(data, registry);
  factory PinMessageResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      PinMessageResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'PinMessageResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: PinMessageResponse.$_createMessage)
    ..aOM<MessagePin>(1, _omitFieldNames ? '' : 'pin',
        subBuilder: MessagePin.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PinMessageResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PinMessageResponse copyWith(void Function(PinMessageResponse) updates) =>
      super.copyWith((message) => updates(message as PinMessageResponse))
          as PinMessageResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use PinMessageResponse() / PinMessageResponse.new instead')
  static PinMessageResponse create() => PinMessageResponse._();
  static $pb.GeneratedMessage $_createMessage() => PinMessageResponse._();
  @$core.override
  PinMessageResponse createEmptyInstance() => PinMessageResponse._();
  @$core.pragma('dart2js:noInline')
  static PinMessageResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<PinMessageResponse>(
          PinMessageResponse.$_createMessage);
  static PinMessageResponse? _defaultInstance;

  @$pb.TagNumber(1)
  MessagePin get pin => $_getN(0);
  @$pb.TagNumber(1)
  set pin(MessagePin value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasPin() => $_has(0);
  @$pb.TagNumber(1)
  void clearPin() => $_clearField(1);
  @$pb.TagNumber(1)
  MessagePin ensurePin() => $_ensure(0);
}

/// Unpins a message.
class UnpinMessageRequest extends $pb.GeneratedMessage {
  factory UnpinMessageRequest({
    $core.String? messageId,
  }) {
    final result = UnpinMessageRequest._();
    if (messageId != null) result.messageId = messageId;
    return result;
  }

  UnpinMessageRequest._();

  factory UnpinMessageRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      UnpinMessageRequest()..mergeFromBuffer(data, registry);
  factory UnpinMessageRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      UnpinMessageRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'UnpinMessageRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: UnpinMessageRequest.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'messageId')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  UnpinMessageRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  UnpinMessageRequest copyWith(void Function(UnpinMessageRequest) updates) =>
      super.copyWith((message) => updates(message as UnpinMessageRequest))
          as UnpinMessageRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core
      .Deprecated('Use UnpinMessageRequest() / UnpinMessageRequest.new instead')
  static UnpinMessageRequest create() => UnpinMessageRequest._();
  static $pb.GeneratedMessage $_createMessage() => UnpinMessageRequest._();
  @$core.override
  UnpinMessageRequest createEmptyInstance() => UnpinMessageRequest._();
  @$core.pragma('dart2js:noInline')
  static UnpinMessageRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<UnpinMessageRequest>(
          UnpinMessageRequest.$_createMessage);
  static UnpinMessageRequest? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get messageId => $_getSZ(0);
  @$pb.TagNumber(1)
  set messageId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasMessageId() => $_has(0);
  @$pb.TagNumber(1)
  void clearMessageId() => $_clearField(1);
}

/// Whether it was pinned.
class UnpinMessageResponse extends $pb.GeneratedMessage {
  factory UnpinMessageResponse({
    $core.bool? changed,
  }) {
    final result = UnpinMessageResponse._();
    if (changed != null) result.changed = changed;
    return result;
  }

  UnpinMessageResponse._();

  factory UnpinMessageResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      UnpinMessageResponse()..mergeFromBuffer(data, registry);
  factory UnpinMessageResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      UnpinMessageResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'UnpinMessageResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: UnpinMessageResponse.$_createMessage)
    ..aOB(1, _omitFieldNames ? '' : 'changed')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  UnpinMessageResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  UnpinMessageResponse copyWith(void Function(UnpinMessageResponse) updates) =>
      super.copyWith((message) => updates(message as UnpinMessageResponse))
          as UnpinMessageResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use UnpinMessageResponse() / UnpinMessageResponse.new instead')
  static UnpinMessageResponse create() => UnpinMessageResponse._();
  static $pb.GeneratedMessage $_createMessage() => UnpinMessageResponse._();
  @$core.override
  UnpinMessageResponse createEmptyInstance() => UnpinMessageResponse._();
  @$core.pragma('dart2js:noInline')
  static UnpinMessageResponse getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<UnpinMessageResponse>(
          UnpinMessageResponse.$_createMessage);
  static UnpinMessageResponse? _defaultInstance;

  @$pb.TagNumber(1)
  $core.bool get changed => $_getBF(0);
  @$pb.TagNumber(1)
  set changed($core.bool value) => $_setBool(0, value);
  @$pb.TagNumber(1)
  $core.bool hasChanged() => $_has(0);
  @$pb.TagNumber(1)
  void clearChanged() => $_clearField(1);
}

/// Asks for a channel's pins.
class ListPinsRequest extends $pb.GeneratedMessage {
  factory ListPinsRequest({
    $core.String? channelId,
  }) {
    final result = ListPinsRequest._();
    if (channelId != null) result.channelId = channelId;
    return result;
  }

  ListPinsRequest._();

  factory ListPinsRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ListPinsRequest()..mergeFromBuffer(data, registry);
  factory ListPinsRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ListPinsRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ListPinsRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: ListPinsRequest.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'channelId')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ListPinsRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ListPinsRequest copyWith(void Function(ListPinsRequest) updates) =>
      super.copyWith((message) => updates(message as ListPinsRequest))
          as ListPinsRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use ListPinsRequest() / ListPinsRequest.new instead')
  static ListPinsRequest create() => ListPinsRequest._();
  static $pb.GeneratedMessage $_createMessage() => ListPinsRequest._();
  @$core.override
  ListPinsRequest createEmptyInstance() => ListPinsRequest._();
  @$core.pragma('dart2js:noInline')
  static ListPinsRequest getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<ListPinsRequest>(
          ListPinsRequest.$_createMessage);
  static ListPinsRequest? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get channelId => $_getSZ(0);
  @$pb.TagNumber(1)
  set channelId($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasChannelId() => $_has(0);
  @$pb.TagNumber(1)
  void clearChannelId() => $_clearField(1);
}

/// The channel's pins.
class ListPinsResponse extends $pb.GeneratedMessage {
  factory ListPinsResponse({
    $core.Iterable<PinnedMessage>? pins,
  }) {
    final result = ListPinsResponse._();
    if (pins != null) result.pins.addAll(pins);
    return result;
  }

  ListPinsResponse._();

  factory ListPinsResponse.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ListPinsResponse()..mergeFromBuffer(data, registry);
  factory ListPinsResponse.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ListPinsResponse()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ListPinsResponse',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'raindrop.v1'),
      createEmptyInstance: ListPinsResponse.$_createMessage)
    ..pPM<PinnedMessage>(1, _omitFieldNames ? '' : 'pins',
        subBuilder: PinnedMessage.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ListPinsResponse clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ListPinsResponse copyWith(void Function(ListPinsResponse) updates) =>
      super.copyWith((message) => updates(message as ListPinsResponse))
          as ListPinsResponse;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use ListPinsResponse() / ListPinsResponse.new instead')
  static ListPinsResponse create() => ListPinsResponse._();
  static $pb.GeneratedMessage $_createMessage() => ListPinsResponse._();
  @$core.override
  ListPinsResponse createEmptyInstance() => ListPinsResponse._();
  @$core.pragma('dart2js:noInline')
  static ListPinsResponse getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<ListPinsResponse>(
          ListPinsResponse.$_createMessage);
  static ListPinsResponse? _defaultInstance;

  @$pb.TagNumber(1)
  $pb.PbList<PinnedMessage> get pins => $_getList(0);
}

const $core.bool _omitFieldNames =
    $core.bool.fromEnvironment('protobuf.omit_field_names');
const $core.bool _omitMessageNames =
    $core.bool.fromEnvironment('protobuf.omit_message_names');
