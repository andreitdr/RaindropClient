// This is a generated file - do not edit.
//
// Generated from raindrop/v1/channels.proto.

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

import 'channels.pb.dart' as $0;

export 'channels.pb.dart';

/// What every channel has in common: create, list, read, rename, delete. A channel the caller may not
/// see is reported as channel_not_found, never as forbidden.
@$pb.GrpcServiceName('raindrop.v1.ChannelService')
class ChannelServiceClient extends $grpc.Client {
  /// The hostname for this service.
  static const $core.String defaultHost = '';

  /// OAuth scopes needed for the client.
  static const $core.List<$core.String> oauthScopes = [
    '',
  ];

  ChannelServiceClient(super.channel, {super.options, super.interceptors});

  /// Every channel the caller may see, in the server's arrangement, with what they may do in each, and
  /// the server's categories.
  $grpc.ResponseFuture<$0.ListChannelsResponse> listChannels(
    $0.ListChannelsRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$listChannels, request, options: options);
  }

  /// One channel, and what the caller may do in it.
  $grpc.ResponseFuture<$0.GetChannelResponse> getChannel(
    $0.GetChannelRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$getChannel, request, options: options);
  }

  /// Create a channel of a given type.
  $grpc.ResponseFuture<$0.CreateChannelResponse> createChannel(
    $0.CreateChannelRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$createChannel, request, options: options);
  }

  /// Rename it: needs rename_channels.
  $grpc.ResponseFuture<$0.RenameChannelResponse> renameChannel(
    $0.RenameChannelRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$renameChannel, request, options: options);
  }

  /// Delete it and everything in it: needs delete_channels.
  $grpc.ResponseFuture<$0.DeleteChannelResponse> deleteChannel(
    $0.DeleteChannelRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$deleteChannel, request, options: options);
  }

  /// Set or clear what a channel is about: needs rename_channels. Capability channels.layout.v1, as for the
  /// calls below.
  $grpc.ResponseFuture<$0.SetChannelTopicResponse> setChannelTopic(
    $0.SetChannelTopicRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$setChannelTopic, request, options: options);
  }

  /// Put channels and categories in order, and channels in categories: needs rename_channels. Only what
  /// is named moves; the rest keeps its place.
  $grpc.ResponseFuture<$0.ArrangeChannelsResponse> arrangeChannels(
    $0.ArrangeChannelsRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$arrangeChannels, request, options: options);
  }

  /// Add a category, at the end: needs rename_channels.
  $grpc.ResponseFuture<$0.CreateCategoryResponse> createCategory(
    $0.CreateCategoryRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$createCategory, request, options: options);
  }

  /// Rename a category: needs rename_channels.
  $grpc.ResponseFuture<$0.RenameCategoryResponse> renameCategory(
    $0.RenameCategoryRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$renameCategory, request, options: options);
  }

  /// Remove a category: needs rename_channels. Its channels stay, outside any category.
  $grpc.ResponseFuture<$0.DeleteCategoryResponse> deleteCategory(
    $0.DeleteCategoryRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$deleteCategory, request, options: options);
  }

  /// The direct channel between the caller and another member, made the first time it is asked for: one
  /// per pair. Needs send_messages, and the capability channels.direct.v1, which a server whose owner turned
  /// direct messages off does not offer (direct_messages_disabled). Only its two members can see it, read it
  /// or join its encryption group; holding administrator or owning the server does not let anybody else in.
  $grpc.ResponseFuture<$0.OpenDirectResponse> openDirect(
    $0.OpenDirectRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$openDirect, request, options: options);
  }

  /// Stop a member writing to the caller in direct messages, and the caller to them. Their direct channel
  /// stays, readable; neither can post in it while either has blocked the other. Says nothing to them.
  $grpc.ResponseFuture<$0.BlockMemberResponse> blockMember(
    $0.BlockMemberRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$blockMember, request, options: options);
  }

  /// Lift a block. Lifting one that is not there is not an error.
  $grpc.ResponseFuture<$0.UnblockMemberResponse> unblockMember(
    $0.UnblockMemberRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$unblockMember, request, options: options);
  }

  /// Whom the caller has blocked.
  $grpc.ResponseFuture<$0.ListBlockedResponse> listBlocked(
    $0.ListBlockedRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$listBlocked, request, options: options);
  }

  /// Make a text channel's messages disappear a while after they are sent, or stop: needs manage_messages
  /// there, or for a direct channel being one of its two members. It applies to messages sent afterwards;
  /// each carries its expires_at. Everyone who can see the channel is told (channel_updated). Capability
  /// messages.disappearing.v1.
  $grpc.ResponseFuture<$0.SetDisappearingMessagesResponse>
      setDisappearingMessages(
    $0.SetDisappearingMessagesRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$setDisappearingMessages, request,
        options: options);
  }

  // method descriptors

  static final _$listChannels =
      $grpc.ClientMethod<$0.ListChannelsRequest, $0.ListChannelsResponse>(
          '/raindrop.v1.ChannelService/ListChannels',
          ($0.ListChannelsRequest value) => value.writeToBuffer(),
          $0.ListChannelsResponse.fromBuffer);
  static final _$getChannel =
      $grpc.ClientMethod<$0.GetChannelRequest, $0.GetChannelResponse>(
          '/raindrop.v1.ChannelService/GetChannel',
          ($0.GetChannelRequest value) => value.writeToBuffer(),
          $0.GetChannelResponse.fromBuffer);
  static final _$createChannel =
      $grpc.ClientMethod<$0.CreateChannelRequest, $0.CreateChannelResponse>(
          '/raindrop.v1.ChannelService/CreateChannel',
          ($0.CreateChannelRequest value) => value.writeToBuffer(),
          $0.CreateChannelResponse.fromBuffer);
  static final _$renameChannel =
      $grpc.ClientMethod<$0.RenameChannelRequest, $0.RenameChannelResponse>(
          '/raindrop.v1.ChannelService/RenameChannel',
          ($0.RenameChannelRequest value) => value.writeToBuffer(),
          $0.RenameChannelResponse.fromBuffer);
  static final _$deleteChannel =
      $grpc.ClientMethod<$0.DeleteChannelRequest, $0.DeleteChannelResponse>(
          '/raindrop.v1.ChannelService/DeleteChannel',
          ($0.DeleteChannelRequest value) => value.writeToBuffer(),
          $0.DeleteChannelResponse.fromBuffer);
  static final _$setChannelTopic =
      $grpc.ClientMethod<$0.SetChannelTopicRequest, $0.SetChannelTopicResponse>(
          '/raindrop.v1.ChannelService/SetChannelTopic',
          ($0.SetChannelTopicRequest value) => value.writeToBuffer(),
          $0.SetChannelTopicResponse.fromBuffer);
  static final _$arrangeChannels =
      $grpc.ClientMethod<$0.ArrangeChannelsRequest, $0.ArrangeChannelsResponse>(
          '/raindrop.v1.ChannelService/ArrangeChannels',
          ($0.ArrangeChannelsRequest value) => value.writeToBuffer(),
          $0.ArrangeChannelsResponse.fromBuffer);
  static final _$createCategory =
      $grpc.ClientMethod<$0.CreateCategoryRequest, $0.CreateCategoryResponse>(
          '/raindrop.v1.ChannelService/CreateCategory',
          ($0.CreateCategoryRequest value) => value.writeToBuffer(),
          $0.CreateCategoryResponse.fromBuffer);
  static final _$renameCategory =
      $grpc.ClientMethod<$0.RenameCategoryRequest, $0.RenameCategoryResponse>(
          '/raindrop.v1.ChannelService/RenameCategory',
          ($0.RenameCategoryRequest value) => value.writeToBuffer(),
          $0.RenameCategoryResponse.fromBuffer);
  static final _$deleteCategory =
      $grpc.ClientMethod<$0.DeleteCategoryRequest, $0.DeleteCategoryResponse>(
          '/raindrop.v1.ChannelService/DeleteCategory',
          ($0.DeleteCategoryRequest value) => value.writeToBuffer(),
          $0.DeleteCategoryResponse.fromBuffer);
  static final _$openDirect =
      $grpc.ClientMethod<$0.OpenDirectRequest, $0.OpenDirectResponse>(
          '/raindrop.v1.ChannelService/OpenDirect',
          ($0.OpenDirectRequest value) => value.writeToBuffer(),
          $0.OpenDirectResponse.fromBuffer);
  static final _$blockMember =
      $grpc.ClientMethod<$0.BlockMemberRequest, $0.BlockMemberResponse>(
          '/raindrop.v1.ChannelService/BlockMember',
          ($0.BlockMemberRequest value) => value.writeToBuffer(),
          $0.BlockMemberResponse.fromBuffer);
  static final _$unblockMember =
      $grpc.ClientMethod<$0.UnblockMemberRequest, $0.UnblockMemberResponse>(
          '/raindrop.v1.ChannelService/UnblockMember',
          ($0.UnblockMemberRequest value) => value.writeToBuffer(),
          $0.UnblockMemberResponse.fromBuffer);
  static final _$listBlocked =
      $grpc.ClientMethod<$0.ListBlockedRequest, $0.ListBlockedResponse>(
          '/raindrop.v1.ChannelService/ListBlocked',
          ($0.ListBlockedRequest value) => value.writeToBuffer(),
          $0.ListBlockedResponse.fromBuffer);
  static final _$setDisappearingMessages = $grpc.ClientMethod<
          $0.SetDisappearingMessagesRequest,
          $0.SetDisappearingMessagesResponse>(
      '/raindrop.v1.ChannelService/SetDisappearingMessages',
      ($0.SetDisappearingMessagesRequest value) => value.writeToBuffer(),
      $0.SetDisappearingMessagesResponse.fromBuffer);
}

@$pb.GrpcServiceName('raindrop.v1.ChannelService')
abstract class ChannelServiceBase extends $grpc.Service {
  $core.String get $name => 'raindrop.v1.ChannelService';

  ChannelServiceBase() {
    $addMethod(
        $grpc.ServiceMethod<$0.ListChannelsRequest, $0.ListChannelsResponse>(
            'ListChannels',
            listChannels_Pre,
            false,
            false,
            ($core.List<$core.int> value) =>
                $0.ListChannelsRequest.fromBuffer(value),
            ($0.ListChannelsResponse value) => value.writeToBuffer()));
    $addMethod($grpc.ServiceMethod<$0.GetChannelRequest, $0.GetChannelResponse>(
        'GetChannel',
        getChannel_Pre,
        false,
        false,
        ($core.List<$core.int> value) => $0.GetChannelRequest.fromBuffer(value),
        ($0.GetChannelResponse value) => value.writeToBuffer()));
    $addMethod(
        $grpc.ServiceMethod<$0.CreateChannelRequest, $0.CreateChannelResponse>(
            'CreateChannel',
            createChannel_Pre,
            false,
            false,
            ($core.List<$core.int> value) =>
                $0.CreateChannelRequest.fromBuffer(value),
            ($0.CreateChannelResponse value) => value.writeToBuffer()));
    $addMethod(
        $grpc.ServiceMethod<$0.RenameChannelRequest, $0.RenameChannelResponse>(
            'RenameChannel',
            renameChannel_Pre,
            false,
            false,
            ($core.List<$core.int> value) =>
                $0.RenameChannelRequest.fromBuffer(value),
            ($0.RenameChannelResponse value) => value.writeToBuffer()));
    $addMethod(
        $grpc.ServiceMethod<$0.DeleteChannelRequest, $0.DeleteChannelResponse>(
            'DeleteChannel',
            deleteChannel_Pre,
            false,
            false,
            ($core.List<$core.int> value) =>
                $0.DeleteChannelRequest.fromBuffer(value),
            ($0.DeleteChannelResponse value) => value.writeToBuffer()));
    $addMethod($grpc.ServiceMethod<$0.SetChannelTopicRequest,
            $0.SetChannelTopicResponse>(
        'SetChannelTopic',
        setChannelTopic_Pre,
        false,
        false,
        ($core.List<$core.int> value) =>
            $0.SetChannelTopicRequest.fromBuffer(value),
        ($0.SetChannelTopicResponse value) => value.writeToBuffer()));
    $addMethod($grpc.ServiceMethod<$0.ArrangeChannelsRequest,
            $0.ArrangeChannelsResponse>(
        'ArrangeChannels',
        arrangeChannels_Pre,
        false,
        false,
        ($core.List<$core.int> value) =>
            $0.ArrangeChannelsRequest.fromBuffer(value),
        ($0.ArrangeChannelsResponse value) => value.writeToBuffer()));
    $addMethod($grpc.ServiceMethod<$0.CreateCategoryRequest,
            $0.CreateCategoryResponse>(
        'CreateCategory',
        createCategory_Pre,
        false,
        false,
        ($core.List<$core.int> value) =>
            $0.CreateCategoryRequest.fromBuffer(value),
        ($0.CreateCategoryResponse value) => value.writeToBuffer()));
    $addMethod($grpc.ServiceMethod<$0.RenameCategoryRequest,
            $0.RenameCategoryResponse>(
        'RenameCategory',
        renameCategory_Pre,
        false,
        false,
        ($core.List<$core.int> value) =>
            $0.RenameCategoryRequest.fromBuffer(value),
        ($0.RenameCategoryResponse value) => value.writeToBuffer()));
    $addMethod($grpc.ServiceMethod<$0.DeleteCategoryRequest,
            $0.DeleteCategoryResponse>(
        'DeleteCategory',
        deleteCategory_Pre,
        false,
        false,
        ($core.List<$core.int> value) =>
            $0.DeleteCategoryRequest.fromBuffer(value),
        ($0.DeleteCategoryResponse value) => value.writeToBuffer()));
    $addMethod($grpc.ServiceMethod<$0.OpenDirectRequest, $0.OpenDirectResponse>(
        'OpenDirect',
        openDirect_Pre,
        false,
        false,
        ($core.List<$core.int> value) => $0.OpenDirectRequest.fromBuffer(value),
        ($0.OpenDirectResponse value) => value.writeToBuffer()));
    $addMethod(
        $grpc.ServiceMethod<$0.BlockMemberRequest, $0.BlockMemberResponse>(
            'BlockMember',
            blockMember_Pre,
            false,
            false,
            ($core.List<$core.int> value) =>
                $0.BlockMemberRequest.fromBuffer(value),
            ($0.BlockMemberResponse value) => value.writeToBuffer()));
    $addMethod(
        $grpc.ServiceMethod<$0.UnblockMemberRequest, $0.UnblockMemberResponse>(
            'UnblockMember',
            unblockMember_Pre,
            false,
            false,
            ($core.List<$core.int> value) =>
                $0.UnblockMemberRequest.fromBuffer(value),
            ($0.UnblockMemberResponse value) => value.writeToBuffer()));
    $addMethod(
        $grpc.ServiceMethod<$0.ListBlockedRequest, $0.ListBlockedResponse>(
            'ListBlocked',
            listBlocked_Pre,
            false,
            false,
            ($core.List<$core.int> value) =>
                $0.ListBlockedRequest.fromBuffer(value),
            ($0.ListBlockedResponse value) => value.writeToBuffer()));
    $addMethod($grpc.ServiceMethod<$0.SetDisappearingMessagesRequest,
            $0.SetDisappearingMessagesResponse>(
        'SetDisappearingMessages',
        setDisappearingMessages_Pre,
        false,
        false,
        ($core.List<$core.int> value) =>
            $0.SetDisappearingMessagesRequest.fromBuffer(value),
        ($0.SetDisappearingMessagesResponse value) => value.writeToBuffer()));
  }

  $async.Future<$0.ListChannelsResponse> listChannels_Pre(
      $grpc.ServiceCall $call,
      $async.Future<$0.ListChannelsRequest> $request) async {
    return listChannels($call, await $request);
  }

  $async.Future<$0.ListChannelsResponse> listChannels(
      $grpc.ServiceCall call, $0.ListChannelsRequest request);

  $async.Future<$0.GetChannelResponse> getChannel_Pre($grpc.ServiceCall $call,
      $async.Future<$0.GetChannelRequest> $request) async {
    return getChannel($call, await $request);
  }

  $async.Future<$0.GetChannelResponse> getChannel(
      $grpc.ServiceCall call, $0.GetChannelRequest request);

  $async.Future<$0.CreateChannelResponse> createChannel_Pre(
      $grpc.ServiceCall $call,
      $async.Future<$0.CreateChannelRequest> $request) async {
    return createChannel($call, await $request);
  }

  $async.Future<$0.CreateChannelResponse> createChannel(
      $grpc.ServiceCall call, $0.CreateChannelRequest request);

  $async.Future<$0.RenameChannelResponse> renameChannel_Pre(
      $grpc.ServiceCall $call,
      $async.Future<$0.RenameChannelRequest> $request) async {
    return renameChannel($call, await $request);
  }

  $async.Future<$0.RenameChannelResponse> renameChannel(
      $grpc.ServiceCall call, $0.RenameChannelRequest request);

  $async.Future<$0.DeleteChannelResponse> deleteChannel_Pre(
      $grpc.ServiceCall $call,
      $async.Future<$0.DeleteChannelRequest> $request) async {
    return deleteChannel($call, await $request);
  }

  $async.Future<$0.DeleteChannelResponse> deleteChannel(
      $grpc.ServiceCall call, $0.DeleteChannelRequest request);

  $async.Future<$0.SetChannelTopicResponse> setChannelTopic_Pre(
      $grpc.ServiceCall $call,
      $async.Future<$0.SetChannelTopicRequest> $request) async {
    return setChannelTopic($call, await $request);
  }

  $async.Future<$0.SetChannelTopicResponse> setChannelTopic(
      $grpc.ServiceCall call, $0.SetChannelTopicRequest request);

  $async.Future<$0.ArrangeChannelsResponse> arrangeChannels_Pre(
      $grpc.ServiceCall $call,
      $async.Future<$0.ArrangeChannelsRequest> $request) async {
    return arrangeChannels($call, await $request);
  }

  $async.Future<$0.ArrangeChannelsResponse> arrangeChannels(
      $grpc.ServiceCall call, $0.ArrangeChannelsRequest request);

  $async.Future<$0.CreateCategoryResponse> createCategory_Pre(
      $grpc.ServiceCall $call,
      $async.Future<$0.CreateCategoryRequest> $request) async {
    return createCategory($call, await $request);
  }

  $async.Future<$0.CreateCategoryResponse> createCategory(
      $grpc.ServiceCall call, $0.CreateCategoryRequest request);

  $async.Future<$0.RenameCategoryResponse> renameCategory_Pre(
      $grpc.ServiceCall $call,
      $async.Future<$0.RenameCategoryRequest> $request) async {
    return renameCategory($call, await $request);
  }

  $async.Future<$0.RenameCategoryResponse> renameCategory(
      $grpc.ServiceCall call, $0.RenameCategoryRequest request);

  $async.Future<$0.DeleteCategoryResponse> deleteCategory_Pre(
      $grpc.ServiceCall $call,
      $async.Future<$0.DeleteCategoryRequest> $request) async {
    return deleteCategory($call, await $request);
  }

  $async.Future<$0.DeleteCategoryResponse> deleteCategory(
      $grpc.ServiceCall call, $0.DeleteCategoryRequest request);

  $async.Future<$0.OpenDirectResponse> openDirect_Pre($grpc.ServiceCall $call,
      $async.Future<$0.OpenDirectRequest> $request) async {
    return openDirect($call, await $request);
  }

  $async.Future<$0.OpenDirectResponse> openDirect(
      $grpc.ServiceCall call, $0.OpenDirectRequest request);

  $async.Future<$0.BlockMemberResponse> blockMember_Pre($grpc.ServiceCall $call,
      $async.Future<$0.BlockMemberRequest> $request) async {
    return blockMember($call, await $request);
  }

  $async.Future<$0.BlockMemberResponse> blockMember(
      $grpc.ServiceCall call, $0.BlockMemberRequest request);

  $async.Future<$0.UnblockMemberResponse> unblockMember_Pre(
      $grpc.ServiceCall $call,
      $async.Future<$0.UnblockMemberRequest> $request) async {
    return unblockMember($call, await $request);
  }

  $async.Future<$0.UnblockMemberResponse> unblockMember(
      $grpc.ServiceCall call, $0.UnblockMemberRequest request);

  $async.Future<$0.ListBlockedResponse> listBlocked_Pre($grpc.ServiceCall $call,
      $async.Future<$0.ListBlockedRequest> $request) async {
    return listBlocked($call, await $request);
  }

  $async.Future<$0.ListBlockedResponse> listBlocked(
      $grpc.ServiceCall call, $0.ListBlockedRequest request);

  $async.Future<$0.SetDisappearingMessagesResponse> setDisappearingMessages_Pre(
      $grpc.ServiceCall $call,
      $async.Future<$0.SetDisappearingMessagesRequest> $request) async {
    return setDisappearingMessages($call, await $request);
  }

  $async.Future<$0.SetDisappearingMessagesResponse> setDisappearingMessages(
      $grpc.ServiceCall call, $0.SetDisappearingMessagesRequest request);
}
