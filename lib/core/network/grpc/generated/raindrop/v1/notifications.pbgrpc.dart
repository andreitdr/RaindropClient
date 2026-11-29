// This is a generated file - do not edit.
//
// Generated from raindrop/v1/notifications.proto.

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

import 'notifications.pb.dart' as $0;

export 'notifications.pb.dart';

/// What the caller has read, what they muted, and where to push to their phones. Every piece of it is
/// per account and lives on this server, so each of the account's devices sees the same state, and a
/// change made on one arrives on the others' event streams (read_markers_updated, mute_updated). Needs
/// the capability "notifications.v1".
@$pb.GrpcServiceName('raindrop.v1.NotificationService')
class NotificationServiceClient extends $grpc.Client {
  /// The hostname for this service.
  static const $core.String defaultHost = '';

  /// OAuth scopes needed for the client.
  static const $core.List<$core.String> oauthScopes = [
    '',
  ];

  NotificationServiceClient(super.channel, {super.options, super.interceptors});

  /// The caller's read markers and mutes, for every channel they can see.
  $grpc.ResponseFuture<$0.GetNotificationStateResponse> getNotificationState(
    $0.GetNotificationStateRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$getNotificationState, request, options: options);
  }

  /// Move the caller's read marker in a channel up to a message. A marker never moves back: a message
  /// older than the marker leaves it where it is.
  $grpc.ResponseFuture<$0.MarkChannelReadResponse> markChannelRead(
    $0.MarkChannelReadRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$markChannelRead, request, options: options);
  }

  /// Move the caller's read marker in every channel they can see up to its newest message.
  $grpc.ResponseFuture<$0.MarkServerReadResponse> markServerRead(
    $0.MarkServerReadRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$markServerRead, request, options: options);
  }

  /// Mute or unmute a channel or the whole server, for the caller only.
  $grpc.ResponseFuture<$0.SetMuteResponse> setMute(
    $0.SetMuteRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$setMute, request, options: options);
  }

  /// Push to this device while it has no event stream open: needs a bound session (device_required).
  /// One target per device: registering again replaces it.
  $grpc.ResponseFuture<$0.RegisterPushTargetResponse> registerPushTarget(
    $0.RegisterPushTargetRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$registerPushTarget, request, options: options);
  }

  /// Stop pushing to this device.
  $grpc.ResponseFuture<$0.UnregisterPushTargetResponse> unregisterPushTarget(
    $0.UnregisterPushTargetRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$unregisterPushTarget, request, options: options);
  }

  // method descriptors

  static final _$getNotificationState = $grpc.ClientMethod<
          $0.GetNotificationStateRequest, $0.GetNotificationStateResponse>(
      '/raindrop.v1.NotificationService/GetNotificationState',
      ($0.GetNotificationStateRequest value) => value.writeToBuffer(),
      $0.GetNotificationStateResponse.fromBuffer);
  static final _$markChannelRead =
      $grpc.ClientMethod<$0.MarkChannelReadRequest, $0.MarkChannelReadResponse>(
          '/raindrop.v1.NotificationService/MarkChannelRead',
          ($0.MarkChannelReadRequest value) => value.writeToBuffer(),
          $0.MarkChannelReadResponse.fromBuffer);
  static final _$markServerRead =
      $grpc.ClientMethod<$0.MarkServerReadRequest, $0.MarkServerReadResponse>(
          '/raindrop.v1.NotificationService/MarkServerRead',
          ($0.MarkServerReadRequest value) => value.writeToBuffer(),
          $0.MarkServerReadResponse.fromBuffer);
  static final _$setMute =
      $grpc.ClientMethod<$0.SetMuteRequest, $0.SetMuteResponse>(
          '/raindrop.v1.NotificationService/SetMute',
          ($0.SetMuteRequest value) => value.writeToBuffer(),
          $0.SetMuteResponse.fromBuffer);
  static final _$registerPushTarget = $grpc.ClientMethod<
          $0.RegisterPushTargetRequest, $0.RegisterPushTargetResponse>(
      '/raindrop.v1.NotificationService/RegisterPushTarget',
      ($0.RegisterPushTargetRequest value) => value.writeToBuffer(),
      $0.RegisterPushTargetResponse.fromBuffer);
  static final _$unregisterPushTarget = $grpc.ClientMethod<
          $0.UnregisterPushTargetRequest, $0.UnregisterPushTargetResponse>(
      '/raindrop.v1.NotificationService/UnregisterPushTarget',
      ($0.UnregisterPushTargetRequest value) => value.writeToBuffer(),
      $0.UnregisterPushTargetResponse.fromBuffer);
}

@$pb.GrpcServiceName('raindrop.v1.NotificationService')
abstract class NotificationServiceBase extends $grpc.Service {
  $core.String get $name => 'raindrop.v1.NotificationService';

  NotificationServiceBase() {
    $addMethod($grpc.ServiceMethod<$0.GetNotificationStateRequest,
            $0.GetNotificationStateResponse>(
        'GetNotificationState',
        getNotificationState_Pre,
        false,
        false,
        ($core.List<$core.int> value) =>
            $0.GetNotificationStateRequest.fromBuffer(value),
        ($0.GetNotificationStateResponse value) => value.writeToBuffer()));
    $addMethod($grpc.ServiceMethod<$0.MarkChannelReadRequest,
            $0.MarkChannelReadResponse>(
        'MarkChannelRead',
        markChannelRead_Pre,
        false,
        false,
        ($core.List<$core.int> value) =>
            $0.MarkChannelReadRequest.fromBuffer(value),
        ($0.MarkChannelReadResponse value) => value.writeToBuffer()));
    $addMethod($grpc.ServiceMethod<$0.MarkServerReadRequest,
            $0.MarkServerReadResponse>(
        'MarkServerRead',
        markServerRead_Pre,
        false,
        false,
        ($core.List<$core.int> value) =>
            $0.MarkServerReadRequest.fromBuffer(value),
        ($0.MarkServerReadResponse value) => value.writeToBuffer()));
    $addMethod($grpc.ServiceMethod<$0.SetMuteRequest, $0.SetMuteResponse>(
        'SetMute',
        setMute_Pre,
        false,
        false,
        ($core.List<$core.int> value) => $0.SetMuteRequest.fromBuffer(value),
        ($0.SetMuteResponse value) => value.writeToBuffer()));
    $addMethod($grpc.ServiceMethod<$0.RegisterPushTargetRequest,
            $0.RegisterPushTargetResponse>(
        'RegisterPushTarget',
        registerPushTarget_Pre,
        false,
        false,
        ($core.List<$core.int> value) =>
            $0.RegisterPushTargetRequest.fromBuffer(value),
        ($0.RegisterPushTargetResponse value) => value.writeToBuffer()));
    $addMethod($grpc.ServiceMethod<$0.UnregisterPushTargetRequest,
            $0.UnregisterPushTargetResponse>(
        'UnregisterPushTarget',
        unregisterPushTarget_Pre,
        false,
        false,
        ($core.List<$core.int> value) =>
            $0.UnregisterPushTargetRequest.fromBuffer(value),
        ($0.UnregisterPushTargetResponse value) => value.writeToBuffer()));
  }

  $async.Future<$0.GetNotificationStateResponse> getNotificationState_Pre(
      $grpc.ServiceCall $call,
      $async.Future<$0.GetNotificationStateRequest> $request) async {
    return getNotificationState($call, await $request);
  }

  $async.Future<$0.GetNotificationStateResponse> getNotificationState(
      $grpc.ServiceCall call, $0.GetNotificationStateRequest request);

  $async.Future<$0.MarkChannelReadResponse> markChannelRead_Pre(
      $grpc.ServiceCall $call,
      $async.Future<$0.MarkChannelReadRequest> $request) async {
    return markChannelRead($call, await $request);
  }

  $async.Future<$0.MarkChannelReadResponse> markChannelRead(
      $grpc.ServiceCall call, $0.MarkChannelReadRequest request);

  $async.Future<$0.MarkServerReadResponse> markServerRead_Pre(
      $grpc.ServiceCall $call,
      $async.Future<$0.MarkServerReadRequest> $request) async {
    return markServerRead($call, await $request);
  }

  $async.Future<$0.MarkServerReadResponse> markServerRead(
      $grpc.ServiceCall call, $0.MarkServerReadRequest request);

  $async.Future<$0.SetMuteResponse> setMute_Pre($grpc.ServiceCall $call,
      $async.Future<$0.SetMuteRequest> $request) async {
    return setMute($call, await $request);
  }

  $async.Future<$0.SetMuteResponse> setMute(
      $grpc.ServiceCall call, $0.SetMuteRequest request);

  $async.Future<$0.RegisterPushTargetResponse> registerPushTarget_Pre(
      $grpc.ServiceCall $call,
      $async.Future<$0.RegisterPushTargetRequest> $request) async {
    return registerPushTarget($call, await $request);
  }

  $async.Future<$0.RegisterPushTargetResponse> registerPushTarget(
      $grpc.ServiceCall call, $0.RegisterPushTargetRequest request);

  $async.Future<$0.UnregisterPushTargetResponse> unregisterPushTarget_Pre(
      $grpc.ServiceCall $call,
      $async.Future<$0.UnregisterPushTargetRequest> $request) async {
    return unregisterPushTarget($call, await $request);
  }

  $async.Future<$0.UnregisterPushTargetResponse> unregisterPushTarget(
      $grpc.ServiceCall call, $0.UnregisterPushTargetRequest request);
}
