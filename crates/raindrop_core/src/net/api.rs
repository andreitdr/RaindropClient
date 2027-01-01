//! Every call a server answers with one message, as RaindropProto names them. What each does is written there.

use std::sync::Arc;

use raindrop_proto::v1::*;

use super::ServerChannel;
use crate::error::ApiResult;

/// A page of history or a group's commits can be larger than the 4 MB gRPC takes by default.
const MAX_MESSAGE: usize = 64 * 1024 * 1024;

/// One server's calls, made as nobody or with a session. Cloning it shares the connection.
#[derive(Clone, Debug)]
pub struct Api {
    channel: ServerChannel,
    token: Option<Arc<str>>,
    #[cfg(test)]
    pub(crate) faults: Arc<Faults>,
}

impl Api {
    pub fn anonymous(channel: ServerChannel) -> Self {
        Self {
            channel,
            token: None,
            #[cfg(test)]
            faults: Arc::default(),
        }
    }

    /// The same connection with a session's token.
    pub fn signed_in(&self, token: &str) -> Self {
        Self {
            token: Some(token.into()),
            ..self.clone()
        }
    }

    pub fn channel(&self) -> &ServerChannel {
        &self.channel
    }

    pub fn token(&self) -> Option<&str> {
        self.token.as_deref()
    }
}

/// What the network loses in a test, once each and one after the other.
#[cfg(test)]
#[derive(Debug, Default)]
pub(crate) struct Faults(parking_lot::Mutex<Vec<(&'static str, Lost)>>);

#[cfg(test)]
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum Lost {
    /// The server never hears of it.
    Request,
    /// The server has done it, and nobody is told.
    Answer,
    /// Only time: the server hears of it a while later.
    Time,
}

#[cfg(test)]
impl Faults {
    pub fn lose(&self, call: &'static str, lost: Lost) {
        self.0.lock().push((call, lost));
    }

    /// Those that have not struck yet.
    pub fn left(&self) -> usize {
        self.0.lock().len()
    }

    fn strike(&self, call: &'static str, lost: Lost) -> ApiResult<()> {
        if self.is_next(call, lost) {
            return Err(crate::error::ApiError::network("lost in a test"));
        }
        Ok(())
    }

    async fn hold_up(&self, call: &'static str) {
        if self.is_next(call, Lost::Time) {
            tokio::time::sleep(std::time::Duration::from_millis(300)).await;
        }
    }

    fn is_next(&self, call: &'static str, lost: Lost) -> bool {
        let mut faults = self.0.lock();
        let is_next = faults.first() == Some(&(call, lost));
        if is_next {
            faults.remove(0);
        }
        is_next
    }
}

macro_rules! calls {
    ($($module:ident :: $client:ident { $($name:ident($request:ty) -> $response:ty;)* })*) => {
        impl Api {
            $($(
                pub async fn $name(&self, message: $request) -> ApiResult<$response> {
                    let mut client = $module::$client::new(self.channel.transport()).max_decoding_message_size(MAX_MESSAGE);
                    let request = self.channel.request(message, self.token());
                    #[cfg(test)]
                    {
                        self.faults.strike(stringify!($name), Lost::Request)?;
                        self.faults.hold_up(stringify!($name)).await;
                    }
                    let answer = self.channel.call(client.$name(request)).await;
                    #[cfg(test)]
                    self.faults.strike(stringify!($name), Lost::Answer)?;
                    answer
                }
            )*)*
        }
    };
}

calls! {
    server_service_client::ServerServiceClient {
        get_server_info(GetServerInfoRequest) -> GetServerInfoResponse;
    }
    user_service_client::UserServiceClient {
        get_user_status(GetUserStatusRequest) -> GetUserStatusResponse;
        check_username(CheckUsernameRequest) -> CheckUsernameResponse;
        begin_auth(BeginAuthRequest) -> BeginAuthResponse;
        complete_auth(CompleteAuthRequest) -> CompleteAuthResponse;
        request_recovery(RequestRecoveryRequest) -> RequestRecoveryResponse;
        logout(LogoutRequest) -> LogoutResponse;
        get_me(GetMeRequest) -> GetMeResponse;
        lookup_user(LookupUserRequest) -> LookupUserResponse;
        change_username(ChangeUsernameRequest) -> ChangeUsernameResponse;
        leave_server(LeaveServerRequest) -> LeaveServerResponse;
    }
    device_service_client::DeviceServiceClient {
        register_device(RegisterDeviceRequest) -> RegisterDeviceResponse;
        list_devices(ListDevicesRequest) -> ListDevicesResponse;
        revoke_device(RevokeDeviceRequest) -> RevokeDeviceResponse;
        create_session_challenge(CreateSessionChallengeRequest) -> CreateSessionChallengeResponse;
        bind_session(BindSessionRequest) -> BindSessionResponse;
        put_identity_vault(PutIdentityVaultRequest) -> PutIdentityVaultResponse;
        get_identity_vault(GetIdentityVaultRequest) -> GetIdentityVaultResponse;
        get_sealed_root(GetSealedRootRequest) -> GetSealedRootResponse;
        put_recovery_authority(PutRecoveryAuthorityRequest) -> PutRecoveryAuthorityResponse;
        rotate_recovery_authority(RotateRecoveryAuthorityRequest) -> RotateRecoveryAuthorityResponse;
        get_recovery_authority_status(GetRecoveryAuthorityStatusRequest) -> GetRecoveryAuthorityStatusResponse;
        get_recovery_authority(GetRecoveryAuthorityRequest) -> GetRecoveryAuthorityResponse;
        enroll_authenticator(EnrollAuthenticatorRequest) -> EnrollAuthenticatorResponse;
        disable_authenticator(DisableAuthenticatorRequest) -> DisableAuthenticatorResponse;
        get_authenticator_status(GetAuthenticatorStatusRequest) -> GetAuthenticatorStatusResponse;
        get_recovery_status(GetRecoveryStatusRequest) -> GetRecoveryStatusResponse;
        cancel_recovery(CancelRecoveryRequest) -> CancelRecoveryResponse;
        start_pairing(StartPairingRequest) -> StartPairingResponse;
        get_pairing_offer(GetPairingOfferRequest) -> GetPairingOfferResponse;
        approve_pairing(ApprovePairingRequest) -> ApprovePairingResponse;
        take_pairing_approval(TakePairingApprovalRequest) -> TakePairingApprovalResponse;
    }
    delivery_service_client::DeliveryServiceClient {
        create_group(CreateGroupRequest) -> CreateGroupResponse;
        get_group_state(GetGroupStateRequest) -> GetGroupStateResponse;
        submit_commit(SubmitCommitRequest) -> SubmitCommitResponse;
        put_group_info(PutGroupInfoRequest) -> PutGroupInfoResponse;
        sync_group(SyncGroupRequest) -> SyncGroupResponse;
        get_group_roster(GetGroupRosterRequest) -> GetGroupRosterResponse;
        upload_key_packages(UploadKeyPackagesRequest) -> UploadKeyPackagesResponse;
        claim_key_packages(ClaimKeyPackagesRequest) -> ClaimKeyPackagesResponse;
        get_key_package_count(GetKeyPackageCountRequest) -> GetKeyPackageCountResponse;
        list_welcomes(ListWelcomesRequest) -> ListWelcomesResponse;
        ack_welcomes(AckWelcomesRequest) -> AckWelcomesResponse;
        get_group_generation(GetGroupGenerationRequest) -> GetGroupGenerationResponse;
        reset_group(ResetGroupRequest) -> ResetGroupResponse;
        list_group_resets(ListGroupResetsRequest) -> ListGroupResetsResponse;
        ban_from_group(BanFromGroupRequest) -> BanFromGroupResponse;
        unban_from_group(UnbanFromGroupRequest) -> UnbanFromGroupResponse;
        list_group_bans(ListGroupBansRequest) -> ListGroupBansResponse;
    }
    channel_service_client::ChannelServiceClient {
        list_channels(ListChannelsRequest) -> ListChannelsResponse;
        get_channel(GetChannelRequest) -> GetChannelResponse;
        create_channel(CreateChannelRequest) -> CreateChannelResponse;
        rename_channel(RenameChannelRequest) -> RenameChannelResponse;
        delete_channel(DeleteChannelRequest) -> DeleteChannelResponse;
        set_channel_topic(SetChannelTopicRequest) -> SetChannelTopicResponse;
        arrange_channels(ArrangeChannelsRequest) -> ArrangeChannelsResponse;
        create_category(CreateCategoryRequest) -> CreateCategoryResponse;
        rename_category(RenameCategoryRequest) -> RenameCategoryResponse;
        delete_category(DeleteCategoryRequest) -> DeleteCategoryResponse;
        open_direct(OpenDirectRequest) -> OpenDirectResponse;
        block_member(BlockMemberRequest) -> BlockMemberResponse;
        unblock_member(UnblockMemberRequest) -> UnblockMemberResponse;
        list_blocked(ListBlockedRequest) -> ListBlockedResponse;
        set_disappearing_messages(SetDisappearingMessagesRequest) -> SetDisappearingMessagesResponse;
    }
    text_channel_service_client::TextChannelServiceClient {
        send_message(SendMessageRequest) -> SendMessageResponse;
        send_encrypted_message(SendEncryptedMessageRequest) -> SendEncryptedMessageResponse;
        get_history(GetHistoryRequest) -> GetHistoryResponse;
        delete_message(DeleteMessageRequest) -> DeleteMessageResponse;
        send_message_update(SendMessageUpdateRequest) -> SendMessageUpdateResponse;
        delete_message_update(DeleteMessageUpdateRequest) -> DeleteMessageUpdateResponse;
        list_message_updates(ListMessageUpdatesRequest) -> ListMessageUpdatesResponse;
        notify_typing(NotifyTypingRequest) -> NotifyTypingResponse;
        report_message(ReportMessageRequest) -> ReportMessageResponse;
        pin_message(PinMessageRequest) -> PinMessageResponse;
        unpin_message(UnpinMessageRequest) -> UnpinMessageResponse;
        list_pins(ListPinsRequest) -> ListPinsResponse;
        list_reports(ListReportsRequest) -> ListReportsResponse;
        resolve_report(ResolveReportRequest) -> ResolveReportResponse;
    }
    attachment_service_client::AttachmentServiceClient {
        get_attachment_policy(GetAttachmentPolicyRequest) -> GetAttachmentPolicyResponse;
        create_upload(CreateUploadRequest) -> CreateUploadResponse;
        get_upload_status(GetUploadStatusRequest) -> GetUploadStatusResponse;
        complete_upload(CompleteUploadRequest) -> CompleteUploadResponse;
        cancel_upload(CancelUploadRequest) -> CancelUploadResponse;
    }
    member_service_client::MemberServiceClient {
        list_members(ListMembersRequest) -> ListMembersResponse;
        remove_member(RemoveMemberRequest) -> RemoveMemberResponse;
        unban_member(UnbanMemberRequest) -> UnbanMemberResponse;
        list_bans(ListBansRequest) -> ListBansResponse;
        create_invite(CreateInviteRequest) -> CreateInviteResponse;
        list_invites(ListInvitesRequest) -> ListInvitesResponse;
        revoke_invite(RevokeInviteRequest) -> RevokeInviteResponse;
        set_profile(SetProfileRequest) -> SetProfileResponse;
        get_profiles(GetProfilesRequest) -> GetProfilesResponse;
    }
    role_service_client::RoleServiceClient {
        list_roles(ListRolesRequest) -> ListRolesResponse;
        get_my_roles(GetMyRolesRequest) -> GetMyRolesResponse;
        list_permissions(ListPermissionsRequest) -> ListPermissionsResponse;
        get_role(GetRoleRequest) -> GetRoleResponse;
        create_role(CreateRoleRequest) -> CreateRoleResponse;
        update_role(UpdateRoleRequest) -> UpdateRoleResponse;
        delete_role(DeleteRoleRequest) -> DeleteRoleResponse;
        get_member_roles(GetMemberRolesRequest) -> GetMemberRolesResponse;
        assign_role(AssignRoleRequest) -> AssignRoleResponse;
        unassign_role(UnassignRoleRequest) -> UnassignRoleResponse;
    }
    voice_service_client::VoiceServiceClient {
        get_voice_status(GetVoiceStatusRequest) -> GetVoiceStatusResponse;
        join_voice(JoinVoiceRequest) -> JoinVoiceResponse;
        leave_voice(LeaveVoiceRequest) -> LeaveVoiceResponse;
        set_voice_self_state(SetVoiceSelfStateRequest) -> SetVoiceSelfStateResponse;
        mute_voice_member(MuteVoiceMemberRequest) -> MuteVoiceMemberResponse;
    }
    notification_service_client::NotificationServiceClient {
        get_notification_state(GetNotificationStateRequest) -> GetNotificationStateResponse;
        mark_channel_read(MarkChannelReadRequest) -> MarkChannelReadResponse;
        mark_server_read(MarkServerReadRequest) -> MarkServerReadResponse;
        set_mute(SetMuteRequest) -> SetMuteResponse;
        register_push_target(RegisterPushTargetRequest) -> RegisterPushTargetResponse;
        unregister_push_target(UnregisterPushTargetRequest) -> UnregisterPushTargetResponse;
    }
}
