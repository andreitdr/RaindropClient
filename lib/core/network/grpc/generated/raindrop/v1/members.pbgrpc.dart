// This is a generated file - do not edit.
//
// Generated from raindrop/v1/members.proto.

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

import 'members.pb.dart' as $0;

export 'members.pb.dart';

/// The roster: who is on this server and whether each of them is around. A member is an active user.
@$pb.GrpcServiceName('raindrop.v1.MemberService')
class MemberServiceClient extends $grpc.Client {
  /// The hostname for this service.
  static const $core.String defaultHost = '';

  /// OAuth scopes needed for the client.
  static const $core.List<$core.String> oauthScopes = [
    '',
  ];

  MemberServiceClient(super.channel, {super.options, super.interceptors});

  /// Every active member, ordered by presence and then by username.
  $grpc.ResponseFuture<$0.ListMembersResponse> listMembers(
    $0.ListMembersRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$listMembers, request, options: options);
  }

  /// Removes a member from the server now: their sessions end, they leave every channel's encrypted
  /// group, and they cannot sign in again until the removal ends. A kick lasts until `until` and needs
  /// kick_members; a ban lasts until it is lifted and needs ban_members. Nobody may remove themselves, an
  /// owner, or a member holding a permission the caller does not. The account and its messages are kept.
  $grpc.ResponseFuture<$0.RemoveMemberResponse> removeMember(
    $0.RemoveMemberRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$removeMember, request, options: options);
  }

  /// Lifts a kick or a ban early. Needs the permission that removing that way needs.
  $grpc.ResponseFuture<$0.UnbanMemberResponse> unbanMember(
    $0.UnbanMemberRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$unbanMember, request, options: options);
  }

  /// Every kick and ban still in force. Needs kick_members or ban_members.
  $grpc.ResponseFuture<$0.ListBansResponse> listBans(
    $0.ListBansRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$listBans, request, options: options);
  }

  /// Makes an invite code: on a server whose registration is "invite", the only way a new account
  /// gets in. The code is returned once and never again — the server keeps only its hash. Needs
  /// create_invites.
  $grpc.ResponseFuture<$0.CreateInviteResponse> createInvite(
    $0.CreateInviteRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$createInvite, request, options: options);
  }

  /// Every invite not yet revoked, used up or expired. Needs create_invites.
  $grpc.ResponseFuture<$0.ListInvitesResponse> listInvites(
    $0.ListInvitesRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$listInvites, request, options: options);
  }

  /// Withdraws an invite; nobody can join with it afterwards. Needs create_invites.
  $grpc.ResponseFuture<$0.RevokeInviteResponse> revokeInvite(
    $0.RevokeInviteRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$revokeInvite, request, options: options);
  }

  /// Stores the caller's profile, sealed on their device so the server cannot read it, or removes it.
  /// Every member is told (member_profile). Capability members.profiles.v1.
  $grpc.ResponseFuture<$0.SetProfileResponse> setProfile(
    $0.SetProfileRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$setProfile, request, options: options);
  }

  /// Some members' sealed profiles. Only members' own keys open them, and a member's key reaches others
  /// inside the messages they send.
  $grpc.ResponseFuture<$0.GetProfilesResponse> getProfiles(
    $0.GetProfilesRequest request, {
    $grpc.CallOptions? options,
  }) {
    return $createUnaryCall(_$getProfiles, request, options: options);
  }

  // method descriptors

  static final _$listMembers =
      $grpc.ClientMethod<$0.ListMembersRequest, $0.ListMembersResponse>(
          '/raindrop.v1.MemberService/ListMembers',
          ($0.ListMembersRequest value) => value.writeToBuffer(),
          $0.ListMembersResponse.fromBuffer);
  static final _$removeMember =
      $grpc.ClientMethod<$0.RemoveMemberRequest, $0.RemoveMemberResponse>(
          '/raindrop.v1.MemberService/RemoveMember',
          ($0.RemoveMemberRequest value) => value.writeToBuffer(),
          $0.RemoveMemberResponse.fromBuffer);
  static final _$unbanMember =
      $grpc.ClientMethod<$0.UnbanMemberRequest, $0.UnbanMemberResponse>(
          '/raindrop.v1.MemberService/UnbanMember',
          ($0.UnbanMemberRequest value) => value.writeToBuffer(),
          $0.UnbanMemberResponse.fromBuffer);
  static final _$listBans =
      $grpc.ClientMethod<$0.ListBansRequest, $0.ListBansResponse>(
          '/raindrop.v1.MemberService/ListBans',
          ($0.ListBansRequest value) => value.writeToBuffer(),
          $0.ListBansResponse.fromBuffer);
  static final _$createInvite =
      $grpc.ClientMethod<$0.CreateInviteRequest, $0.CreateInviteResponse>(
          '/raindrop.v1.MemberService/CreateInvite',
          ($0.CreateInviteRequest value) => value.writeToBuffer(),
          $0.CreateInviteResponse.fromBuffer);
  static final _$listInvites =
      $grpc.ClientMethod<$0.ListInvitesRequest, $0.ListInvitesResponse>(
          '/raindrop.v1.MemberService/ListInvites',
          ($0.ListInvitesRequest value) => value.writeToBuffer(),
          $0.ListInvitesResponse.fromBuffer);
  static final _$revokeInvite =
      $grpc.ClientMethod<$0.RevokeInviteRequest, $0.RevokeInviteResponse>(
          '/raindrop.v1.MemberService/RevokeInvite',
          ($0.RevokeInviteRequest value) => value.writeToBuffer(),
          $0.RevokeInviteResponse.fromBuffer);
  static final _$setProfile =
      $grpc.ClientMethod<$0.SetProfileRequest, $0.SetProfileResponse>(
          '/raindrop.v1.MemberService/SetProfile',
          ($0.SetProfileRequest value) => value.writeToBuffer(),
          $0.SetProfileResponse.fromBuffer);
  static final _$getProfiles =
      $grpc.ClientMethod<$0.GetProfilesRequest, $0.GetProfilesResponse>(
          '/raindrop.v1.MemberService/GetProfiles',
          ($0.GetProfilesRequest value) => value.writeToBuffer(),
          $0.GetProfilesResponse.fromBuffer);
}

@$pb.GrpcServiceName('raindrop.v1.MemberService')
abstract class MemberServiceBase extends $grpc.Service {
  $core.String get $name => 'raindrop.v1.MemberService';

  MemberServiceBase() {
    $addMethod(
        $grpc.ServiceMethod<$0.ListMembersRequest, $0.ListMembersResponse>(
            'ListMembers',
            listMembers_Pre,
            false,
            false,
            ($core.List<$core.int> value) =>
                $0.ListMembersRequest.fromBuffer(value),
            ($0.ListMembersResponse value) => value.writeToBuffer()));
    $addMethod(
        $grpc.ServiceMethod<$0.RemoveMemberRequest, $0.RemoveMemberResponse>(
            'RemoveMember',
            removeMember_Pre,
            false,
            false,
            ($core.List<$core.int> value) =>
                $0.RemoveMemberRequest.fromBuffer(value),
            ($0.RemoveMemberResponse value) => value.writeToBuffer()));
    $addMethod(
        $grpc.ServiceMethod<$0.UnbanMemberRequest, $0.UnbanMemberResponse>(
            'UnbanMember',
            unbanMember_Pre,
            false,
            false,
            ($core.List<$core.int> value) =>
                $0.UnbanMemberRequest.fromBuffer(value),
            ($0.UnbanMemberResponse value) => value.writeToBuffer()));
    $addMethod($grpc.ServiceMethod<$0.ListBansRequest, $0.ListBansResponse>(
        'ListBans',
        listBans_Pre,
        false,
        false,
        ($core.List<$core.int> value) => $0.ListBansRequest.fromBuffer(value),
        ($0.ListBansResponse value) => value.writeToBuffer()));
    $addMethod(
        $grpc.ServiceMethod<$0.CreateInviteRequest, $0.CreateInviteResponse>(
            'CreateInvite',
            createInvite_Pre,
            false,
            false,
            ($core.List<$core.int> value) =>
                $0.CreateInviteRequest.fromBuffer(value),
            ($0.CreateInviteResponse value) => value.writeToBuffer()));
    $addMethod(
        $grpc.ServiceMethod<$0.ListInvitesRequest, $0.ListInvitesResponse>(
            'ListInvites',
            listInvites_Pre,
            false,
            false,
            ($core.List<$core.int> value) =>
                $0.ListInvitesRequest.fromBuffer(value),
            ($0.ListInvitesResponse value) => value.writeToBuffer()));
    $addMethod(
        $grpc.ServiceMethod<$0.RevokeInviteRequest, $0.RevokeInviteResponse>(
            'RevokeInvite',
            revokeInvite_Pre,
            false,
            false,
            ($core.List<$core.int> value) =>
                $0.RevokeInviteRequest.fromBuffer(value),
            ($0.RevokeInviteResponse value) => value.writeToBuffer()));
    $addMethod($grpc.ServiceMethod<$0.SetProfileRequest, $0.SetProfileResponse>(
        'SetProfile',
        setProfile_Pre,
        false,
        false,
        ($core.List<$core.int> value) => $0.SetProfileRequest.fromBuffer(value),
        ($0.SetProfileResponse value) => value.writeToBuffer()));
    $addMethod(
        $grpc.ServiceMethod<$0.GetProfilesRequest, $0.GetProfilesResponse>(
            'GetProfiles',
            getProfiles_Pre,
            false,
            false,
            ($core.List<$core.int> value) =>
                $0.GetProfilesRequest.fromBuffer(value),
            ($0.GetProfilesResponse value) => value.writeToBuffer()));
  }

  $async.Future<$0.ListMembersResponse> listMembers_Pre($grpc.ServiceCall $call,
      $async.Future<$0.ListMembersRequest> $request) async {
    return listMembers($call, await $request);
  }

  $async.Future<$0.ListMembersResponse> listMembers(
      $grpc.ServiceCall call, $0.ListMembersRequest request);

  $async.Future<$0.RemoveMemberResponse> removeMember_Pre(
      $grpc.ServiceCall $call,
      $async.Future<$0.RemoveMemberRequest> $request) async {
    return removeMember($call, await $request);
  }

  $async.Future<$0.RemoveMemberResponse> removeMember(
      $grpc.ServiceCall call, $0.RemoveMemberRequest request);

  $async.Future<$0.UnbanMemberResponse> unbanMember_Pre($grpc.ServiceCall $call,
      $async.Future<$0.UnbanMemberRequest> $request) async {
    return unbanMember($call, await $request);
  }

  $async.Future<$0.UnbanMemberResponse> unbanMember(
      $grpc.ServiceCall call, $0.UnbanMemberRequest request);

  $async.Future<$0.ListBansResponse> listBans_Pre($grpc.ServiceCall $call,
      $async.Future<$0.ListBansRequest> $request) async {
    return listBans($call, await $request);
  }

  $async.Future<$0.ListBansResponse> listBans(
      $grpc.ServiceCall call, $0.ListBansRequest request);

  $async.Future<$0.CreateInviteResponse> createInvite_Pre(
      $grpc.ServiceCall $call,
      $async.Future<$0.CreateInviteRequest> $request) async {
    return createInvite($call, await $request);
  }

  $async.Future<$0.CreateInviteResponse> createInvite(
      $grpc.ServiceCall call, $0.CreateInviteRequest request);

  $async.Future<$0.ListInvitesResponse> listInvites_Pre($grpc.ServiceCall $call,
      $async.Future<$0.ListInvitesRequest> $request) async {
    return listInvites($call, await $request);
  }

  $async.Future<$0.ListInvitesResponse> listInvites(
      $grpc.ServiceCall call, $0.ListInvitesRequest request);

  $async.Future<$0.RevokeInviteResponse> revokeInvite_Pre(
      $grpc.ServiceCall $call,
      $async.Future<$0.RevokeInviteRequest> $request) async {
    return revokeInvite($call, await $request);
  }

  $async.Future<$0.RevokeInviteResponse> revokeInvite(
      $grpc.ServiceCall call, $0.RevokeInviteRequest request);

  $async.Future<$0.SetProfileResponse> setProfile_Pre($grpc.ServiceCall $call,
      $async.Future<$0.SetProfileRequest> $request) async {
    return setProfile($call, await $request);
  }

  $async.Future<$0.SetProfileResponse> setProfile(
      $grpc.ServiceCall call, $0.SetProfileRequest request);

  $async.Future<$0.GetProfilesResponse> getProfiles_Pre($grpc.ServiceCall $call,
      $async.Future<$0.GetProfilesRequest> $request) async {
    return getProfiles($call, await $request);
  }

  $async.Future<$0.GetProfilesResponse> getProfiles(
      $grpc.ServiceCall call, $0.GetProfilesRequest request);
}
