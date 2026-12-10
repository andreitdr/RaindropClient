// This is a generated file - do not edit.
//
// Generated from raindrop/v1/text.proto.

// @dart = 3.3

// ignore_for_file: annotate_overrides, camel_case_types, comment_references
// ignore_for_file: constant_identifier_names
// ignore_for_file: curly_braces_in_flow_control_structures
// ignore_for_file: deprecated_member_use_from_same_package, library_prefixes
// ignore_for_file: non_constant_identifier_names, prefer_relative_imports

import 'dart:async' as $async;
import 'dart:core' as $core;

import 'package:grpc/service_api.dart' as $grpc;
import 'package:protobuf/protobuf.dart' as $pb;

import 'text.pb.dart' as $0;

export 'text.pb.dart';

/// Messages in text channels. Posting and reading are calls; everything that changes afterwards
/// arrives on the event stream.
@$pb.GrpcServiceName('raindrop.v1.TextChannelService')
class TextChannelServiceClient extends $grpc.Client {
  /// The hostname for this service.
  static const $core.String defaultHost = '';

  /// OAuth scopes needed for the client.
  static const $core.List<$core.String> oauthScopes = [
    '',
  ];

  TextChannelServiceClient(super.channel, {super.options, super.interceptors});

  /// Post a plaintext message. Refused with encryption_required unless the server allows plaintext.
  $grpc.ResponseFuture<$0.SendMessageResponse> sendMessage(
    $0.SendMessageRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$sendMessage, request, options: options);
  }

  /// Post an end-to-end encrypted message: needs send_messages, a bound session, and attach_files for
  /// any attachment_ids.
  $grpc.ResponseFuture<$0.SendEncryptedMessageResponse> sendEncryptedMessage(
    $0.SendEncryptedMessageRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$sendEncryptedMessage, request, options: options);
  }

  /// One page of history, newest page first; follow next_cursor further into the past. With
  /// around_message_id, the page around that message instead; follow newer_cursor (as after) back
  /// towards the present.
  $grpc.ResponseFuture<$0.GetHistoryResponse> getHistory(
    $0.GetHistoryRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$getHistory, request, options: options);
  }

  /// Delete a message: your own always, anyone else's with manage_messages. The row stays as a tombstone.
  $grpc.ResponseFuture<$0.DeleteMessageResponse> deleteMessage(
    $0.DeleteMessageRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$deleteMessage, request, options: options);
  }

  /// Change a message without posting one: an edit by its author, or anyone's reaction. Which of the two,
  /// and what it says, is inside the encryption; the server sees only who updated which message. Needs
  /// send_messages and a bound session, and the capability "messages.updates.v1".
  $grpc.ResponseFuture<$0.SendMessageUpdateResponse> sendMessageUpdate(
    $0.SendMessageUpdateRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$sendMessageUpdate, request, options: options);
  }

  /// Take an update back: your own always, anyone else's with manage_messages. Nothing of it is kept.
  $grpc.ResponseFuture<$0.DeleteMessageUpdateResponse> deleteMessageUpdate(
    $0.DeleteMessageUpdateRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$deleteMessageUpdate, request, options: options);
  }

  /// One page of a channel's updates by when they were sent, newest page first, whichever messages they
  /// are to. A device that was away reads them in order with the messages it missed, since each uses up
  /// one of its sender's keys.
  $grpc.ResponseFuture<$0.ListMessageUpdatesResponse> listMessageUpdates(
    $0.ListMessageUpdatesRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$listMessageUpdates, request, options: options);
  }

  /// Say that the caller is writing a message, to everyone else who can see the channel. Needs
  /// send_messages, and the capability "typing.v1". Nothing is stored; repeat it every few seconds while it
  /// stays true. Calls closer together than the server cares for are ignored, not refused.
  $grpc.ResponseFuture<$0.NotifyTypingResponse> notifyTyping(
    $0.NotifyTypingRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$notifyTyping, request, options: options);
  }

  /// Report an encrypted message, revealing its text together with the author device's attestation.
  $grpc.ResponseFuture<$0.ReportMessageResponse> reportMessage(
    $0.ReportMessageRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$reportMessage, request, options: options);
  }

  /// Pin a message to its channel: needs manage_messages there. At most 50 in a channel; pinning one that
  /// is already pinned changes nothing. Capability messages.pins.v1, as for the two calls below.
  $grpc.ResponseFuture<$0.PinMessageResponse> pinMessage(
    $0.PinMessageRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$pinMessage, request, options: options);
  }

  /// Unpin it: needs manage_messages. Unpinning one that is not pinned is not an error.
  $grpc.ResponseFuture<$0.UnpinMessageResponse> unpinMessage(
    $0.UnpinMessageRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$unpinMessage, request, options: options);
  }

  /// A channel's pinned messages, most recently pinned first, each with the message itself.
  $grpc.ResponseFuture<$0.ListPinsResponse> listPins(
    $0.ListPinsRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$listPins, request, options: options);
  }

  /// Reports, newest reported first, one page at a time. With a channel_id, that channel's: needs
  /// manage_messages there. Without one, every channel's, direct channels' included: needs
  /// manage_messages server-wide. Statuses, paging and the empty channel_id need the capability
  /// "moderation.reports.v1"; an older server answers only a channel's, in full.
  $grpc.ResponseFuture<$0.ListReportsResponse> listReports(
    $0.ListReportsRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$listReports, request, options: options);
  }

  /// Close a report as resolved or dismissed, or open it again. Needs manage_messages where its message
  /// was, or server-wide for a direct channel's or a deleted channel's. Capability "moderation.reports.v1".
  $grpc.ResponseFuture<$0.ResolveReportResponse> resolveReport(
    $0.ResolveReportRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$resolveReport, request, options: options);
  }

  // method descriptors

  static final _$sendMessage =
      $grpc.ClientMethod<$0.SendMessageRequest, $0.SendMessageResponse>(
          '/raindrop.v1.TextChannelService/SendMessage',
          ($0.SendMessageRequest value) => value.writeToBuffer(),
          $0.SendMessageResponse.fromBuffer);
  static final _$sendEncryptedMessage = $grpc.ClientMethod<
          $0.SendEncryptedMessageRequest, $0.SendEncryptedMessageResponse>(
      '/raindrop.v1.TextChannelService/SendEncryptedMessage',
      ($0.SendEncryptedMessageRequest value) => value.writeToBuffer(),
      $0.SendEncryptedMessageResponse.fromBuffer);
  static final _$getHistory =
      $grpc.ClientMethod<$0.GetHistoryRequest, $0.GetHistoryResponse>(
          '/raindrop.v1.TextChannelService/GetHistory',
          ($0.GetHistoryRequest value) => value.writeToBuffer(),
          $0.GetHistoryResponse.fromBuffer);
  static final _$deleteMessage =
      $grpc.ClientMethod<$0.DeleteMessageRequest, $0.DeleteMessageResponse>(
          '/raindrop.v1.TextChannelService/DeleteMessage',
          ($0.DeleteMessageRequest value) => value.writeToBuffer(),
          $0.DeleteMessageResponse.fromBuffer);
  static final _$sendMessageUpdate = $grpc.ClientMethod<
          $0.SendMessageUpdateRequest, $0.SendMessageUpdateResponse>(
      '/raindrop.v1.TextChannelService/SendMessageUpdate',
      ($0.SendMessageUpdateRequest value) => value.writeToBuffer(),
      $0.SendMessageUpdateResponse.fromBuffer);
  static final _$deleteMessageUpdate = $grpc.ClientMethod<
          $0.DeleteMessageUpdateRequest, $0.DeleteMessageUpdateResponse>(
      '/raindrop.v1.TextChannelService/DeleteMessageUpdate',
      ($0.DeleteMessageUpdateRequest value) => value.writeToBuffer(),
      $0.DeleteMessageUpdateResponse.fromBuffer);
  static final _$listMessageUpdates = $grpc.ClientMethod<
          $0.ListMessageUpdatesRequest, $0.ListMessageUpdatesResponse>(
      '/raindrop.v1.TextChannelService/ListMessageUpdates',
      ($0.ListMessageUpdatesRequest value) => value.writeToBuffer(),
      $0.ListMessageUpdatesResponse.fromBuffer);
  static final _$notifyTyping =
      $grpc.ClientMethod<$0.NotifyTypingRequest, $0.NotifyTypingResponse>(
          '/raindrop.v1.TextChannelService/NotifyTyping',
          ($0.NotifyTypingRequest value) => value.writeToBuffer(),
          $0.NotifyTypingResponse.fromBuffer);
  static final _$reportMessage =
      $grpc.ClientMethod<$0.ReportMessageRequest, $0.ReportMessageResponse>(
          '/raindrop.v1.TextChannelService/ReportMessage',
          ($0.ReportMessageRequest value) => value.writeToBuffer(),
          $0.ReportMessageResponse.fromBuffer);
  static final _$pinMessage =
      $grpc.ClientMethod<$0.PinMessageRequest, $0.PinMessageResponse>(
          '/raindrop.v1.TextChannelService/PinMessage',
          ($0.PinMessageRequest value) => value.writeToBuffer(),
          $0.PinMessageResponse.fromBuffer);
  static final _$unpinMessage =
      $grpc.ClientMethod<$0.UnpinMessageRequest, $0.UnpinMessageResponse>(
          '/raindrop.v1.TextChannelService/UnpinMessage',
          ($0.UnpinMessageRequest value) => value.writeToBuffer(),
          $0.UnpinMessageResponse.fromBuffer);
  static final _$listPins =
      $grpc.ClientMethod<$0.ListPinsRequest, $0.ListPinsResponse>(
          '/raindrop.v1.TextChannelService/ListPins',
          ($0.ListPinsRequest value) => value.writeToBuffer(),
          $0.ListPinsResponse.fromBuffer);
  static final _$listReports =
      $grpc.ClientMethod<$0.ListReportsRequest, $0.ListReportsResponse>(
          '/raindrop.v1.TextChannelService/ListReports',
          ($0.ListReportsRequest value) => value.writeToBuffer(),
          $0.ListReportsResponse.fromBuffer);
  static final _$resolveReport =
      $grpc.ClientMethod<$0.ResolveReportRequest, $0.ResolveReportResponse>(
          '/raindrop.v1.TextChannelService/ResolveReport',
          ($0.ResolveReportRequest value) => value.writeToBuffer(),
          $0.ResolveReportResponse.fromBuffer);
}

@$pb.GrpcServiceName('raindrop.v1.TextChannelService')
abstract class TextChannelServiceBase extends $grpc.Service {
  $core.String get $name => 'raindrop.v1.TextChannelService';

  TextChannelServiceBase() {
    $addMethod(
        $grpc.ServiceMethod<$0.SendMessageRequest, $0.SendMessageResponse>(
            'SendMessage',
            sendMessage_Pre,
            false,
            false,
            ($core.List<$core.int> value) =>
                $0.SendMessageRequest.fromBuffer(value),
            ($0.SendMessageResponse value) => value.writeToBuffer()));
    $addMethod($grpc.ServiceMethod<$0.SendEncryptedMessageRequest,
            $0.SendEncryptedMessageResponse>(
        'SendEncryptedMessage',
        sendEncryptedMessage_Pre,
        false,
        false,
        ($core.List<$core.int> value) =>
            $0.SendEncryptedMessageRequest.fromBuffer(value),
        ($0.SendEncryptedMessageResponse value) => value.writeToBuffer()));
    $addMethod($grpc.ServiceMethod<$0.GetHistoryRequest, $0.GetHistoryResponse>(
        'GetHistory',
        getHistory_Pre,
        false,
        false,
        ($core.List<$core.int> value) => $0.GetHistoryRequest.fromBuffer(value),
        ($0.GetHistoryResponse value) => value.writeToBuffer()));
    $addMethod(
        $grpc.ServiceMethod<$0.DeleteMessageRequest, $0.DeleteMessageResponse>(
            'DeleteMessage',
            deleteMessage_Pre,
            false,
            false,
            ($core.List<$core.int> value) =>
                $0.DeleteMessageRequest.fromBuffer(value),
            ($0.DeleteMessageResponse value) => value.writeToBuffer()));
    $addMethod($grpc.ServiceMethod<$0.SendMessageUpdateRequest,
            $0.SendMessageUpdateResponse>(
        'SendMessageUpdate',
        sendMessageUpdate_Pre,
        false,
        false,
        ($core.List<$core.int> value) =>
            $0.SendMessageUpdateRequest.fromBuffer(value),
        ($0.SendMessageUpdateResponse value) => value.writeToBuffer()));
    $addMethod($grpc.ServiceMethod<$0.DeleteMessageUpdateRequest,
            $0.DeleteMessageUpdateResponse>(
        'DeleteMessageUpdate',
        deleteMessageUpdate_Pre,
        false,
        false,
        ($core.List<$core.int> value) =>
            $0.DeleteMessageUpdateRequest.fromBuffer(value),
        ($0.DeleteMessageUpdateResponse value) => value.writeToBuffer()));
    $addMethod($grpc.ServiceMethod<$0.ListMessageUpdatesRequest,
            $0.ListMessageUpdatesResponse>(
        'ListMessageUpdates',
        listMessageUpdates_Pre,
        false,
        false,
        ($core.List<$core.int> value) =>
            $0.ListMessageUpdatesRequest.fromBuffer(value),
        ($0.ListMessageUpdatesResponse value) => value.writeToBuffer()));
    $addMethod(
        $grpc.ServiceMethod<$0.NotifyTypingRequest, $0.NotifyTypingResponse>(
            'NotifyTyping',
            notifyTyping_Pre,
            false,
            false,
            ($core.List<$core.int> value) =>
                $0.NotifyTypingRequest.fromBuffer(value),
            ($0.NotifyTypingResponse value) => value.writeToBuffer()));
    $addMethod(
        $grpc.ServiceMethod<$0.ReportMessageRequest, $0.ReportMessageResponse>(
            'ReportMessage',
            reportMessage_Pre,
            false,
            false,
            ($core.List<$core.int> value) =>
                $0.ReportMessageRequest.fromBuffer(value),
            ($0.ReportMessageResponse value) => value.writeToBuffer()));
    $addMethod($grpc.ServiceMethod<$0.PinMessageRequest, $0.PinMessageResponse>(
        'PinMessage',
        pinMessage_Pre,
        false,
        false,
        ($core.List<$core.int> value) => $0.PinMessageRequest.fromBuffer(value),
        ($0.PinMessageResponse value) => value.writeToBuffer()));
    $addMethod(
        $grpc.ServiceMethod<$0.UnpinMessageRequest, $0.UnpinMessageResponse>(
            'UnpinMessage',
            unpinMessage_Pre,
            false,
            false,
            ($core.List<$core.int> value) =>
                $0.UnpinMessageRequest.fromBuffer(value),
            ($0.UnpinMessageResponse value) => value.writeToBuffer()));
    $addMethod($grpc.ServiceMethod<$0.ListPinsRequest, $0.ListPinsResponse>(
        'ListPins',
        listPins_Pre,
        false,
        false,
        ($core.List<$core.int> value) => $0.ListPinsRequest.fromBuffer(value),
        ($0.ListPinsResponse value) => value.writeToBuffer()));
    $addMethod(
        $grpc.ServiceMethod<$0.ListReportsRequest, $0.ListReportsResponse>(
            'ListReports',
            listReports_Pre,
            false,
            false,
            ($core.List<$core.int> value) =>
                $0.ListReportsRequest.fromBuffer(value),
            ($0.ListReportsResponse value) => value.writeToBuffer()));
    $addMethod(
        $grpc.ServiceMethod<$0.ResolveReportRequest, $0.ResolveReportResponse>(
            'ResolveReport',
            resolveReport_Pre,
            false,
            false,
            ($core.List<$core.int> value) =>
                $0.ResolveReportRequest.fromBuffer(value),
            ($0.ResolveReportResponse value) => value.writeToBuffer()));
  }

  $async.Future<$0.SendMessageResponse> sendMessage_Pre($grpc.ServiceCall $call,
      $async.Future<$0.SendMessageRequest> $request) async {
    return sendMessage($call, await $request);
  }

  $async.Future<$0.SendMessageResponse> sendMessage(
      $grpc.ServiceCall call, $0.SendMessageRequest request);

  $async.Future<$0.SendEncryptedMessageResponse> sendEncryptedMessage_Pre(
      $grpc.ServiceCall $call,
      $async.Future<$0.SendEncryptedMessageRequest> $request) async {
    return sendEncryptedMessage($call, await $request);
  }

  $async.Future<$0.SendEncryptedMessageResponse> sendEncryptedMessage(
      $grpc.ServiceCall call, $0.SendEncryptedMessageRequest request);

  $async.Future<$0.GetHistoryResponse> getHistory_Pre($grpc.ServiceCall $call,
      $async.Future<$0.GetHistoryRequest> $request) async {
    return getHistory($call, await $request);
  }

  $async.Future<$0.GetHistoryResponse> getHistory(
      $grpc.ServiceCall call, $0.GetHistoryRequest request);

  $async.Future<$0.DeleteMessageResponse> deleteMessage_Pre(
      $grpc.ServiceCall $call,
      $async.Future<$0.DeleteMessageRequest> $request) async {
    return deleteMessage($call, await $request);
  }

  $async.Future<$0.DeleteMessageResponse> deleteMessage(
      $grpc.ServiceCall call, $0.DeleteMessageRequest request);

  $async.Future<$0.SendMessageUpdateResponse> sendMessageUpdate_Pre(
      $grpc.ServiceCall $call,
      $async.Future<$0.SendMessageUpdateRequest> $request) async {
    return sendMessageUpdate($call, await $request);
  }

  $async.Future<$0.SendMessageUpdateResponse> sendMessageUpdate(
      $grpc.ServiceCall call, $0.SendMessageUpdateRequest request);

  $async.Future<$0.DeleteMessageUpdateResponse> deleteMessageUpdate_Pre(
      $grpc.ServiceCall $call,
      $async.Future<$0.DeleteMessageUpdateRequest> $request) async {
    return deleteMessageUpdate($call, await $request);
  }

  $async.Future<$0.DeleteMessageUpdateResponse> deleteMessageUpdate(
      $grpc.ServiceCall call, $0.DeleteMessageUpdateRequest request);

  $async.Future<$0.ListMessageUpdatesResponse> listMessageUpdates_Pre(
      $grpc.ServiceCall $call,
      $async.Future<$0.ListMessageUpdatesRequest> $request) async {
    return listMessageUpdates($call, await $request);
  }

  $async.Future<$0.ListMessageUpdatesResponse> listMessageUpdates(
      $grpc.ServiceCall call, $0.ListMessageUpdatesRequest request);

  $async.Future<$0.NotifyTypingResponse> notifyTyping_Pre(
      $grpc.ServiceCall $call,
      $async.Future<$0.NotifyTypingRequest> $request) async {
    return notifyTyping($call, await $request);
  }

  $async.Future<$0.NotifyTypingResponse> notifyTyping(
      $grpc.ServiceCall call, $0.NotifyTypingRequest request);

  $async.Future<$0.ReportMessageResponse> reportMessage_Pre(
      $grpc.ServiceCall $call,
      $async.Future<$0.ReportMessageRequest> $request) async {
    return reportMessage($call, await $request);
  }

  $async.Future<$0.ReportMessageResponse> reportMessage(
      $grpc.ServiceCall call, $0.ReportMessageRequest request);

  $async.Future<$0.PinMessageResponse> pinMessage_Pre($grpc.ServiceCall $call,
      $async.Future<$0.PinMessageRequest> $request) async {
    return pinMessage($call, await $request);
  }

  $async.Future<$0.PinMessageResponse> pinMessage(
      $grpc.ServiceCall call, $0.PinMessageRequest request);

  $async.Future<$0.UnpinMessageResponse> unpinMessage_Pre(
      $grpc.ServiceCall $call,
      $async.Future<$0.UnpinMessageRequest> $request) async {
    return unpinMessage($call, await $request);
  }

  $async.Future<$0.UnpinMessageResponse> unpinMessage(
      $grpc.ServiceCall call, $0.UnpinMessageRequest request);

  $async.Future<$0.ListPinsResponse> listPins_Pre($grpc.ServiceCall $call,
      $async.Future<$0.ListPinsRequest> $request) async {
    return listPins($call, await $request);
  }

  $async.Future<$0.ListPinsResponse> listPins(
      $grpc.ServiceCall call, $0.ListPinsRequest request);

  $async.Future<$0.ListReportsResponse> listReports_Pre($grpc.ServiceCall $call,
      $async.Future<$0.ListReportsRequest> $request) async {
    return listReports($call, await $request);
  }

  $async.Future<$0.ListReportsResponse> listReports(
      $grpc.ServiceCall call, $0.ListReportsRequest request);

  $async.Future<$0.ResolveReportResponse> resolveReport_Pre(
      $grpc.ServiceCall $call,
      $async.Future<$0.ResolveReportRequest> $request) async {
    return resolveReport($call, await $request);
  }

  $async.Future<$0.ResolveReportResponse> resolveReport(
      $grpc.ServiceCall call, $0.ResolveReportRequest request);
}
