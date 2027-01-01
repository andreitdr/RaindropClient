//! Getting into a channel's group: added by somebody who is in it, by itself, or as its first member.

use raindrop_crypto::{CryptoError, PendingCommit};
use raindrop_proto::v1::{
    AckWelcomesRequest, CreateGroupRequest, GetGroupStateRequest, GetKeyPackageCountRequest, GroupState,
    ListWelcomesRequest, SubmitCommitRequest, SyncGroupRequest, UploadKeyPackagesRequest,
};

use super::{ATTEMPTS, GroupError, Groups, Result, Submitted, Turn, group_id, pause};
use crate::error::ApiError;

/// Fewer than `LOW` key packages at the server are made up to `ENOUGH`.
const LOW: usize = 20;
const ENOUGH: usize = 50;

#[derive(Clone, Copy)]
pub(super) struct Joining {
    /// Whether to join again when catching up takes this device out of the group. Not while it is doing just that.
    pub rejoin: bool,
    /// Whether to report a group that nobody can join, so that it is replaced. Not where the caller reports what broke.
    pub report: bool,
}

impl Default for Joining {
    fn default() -> Self {
        Self {
            rejoin: true,
            report: true,
        }
    }
}

enum Joined {
    Yes,
    /// The group was broken, and the channel has moved on to another.
    Reported,
}

impl Turn<'_> {
    /// Into the group, up to its last epoch, and alone in it but for who belongs there: the devices the person had
    /// before they replaced their identity go first, so that nothing sent from here reaches one that was stolen.
    pub(super) async fn ensure_joined(&mut self, channel: &str, how: Joining) -> Result<()> {
        self.join(channel, how).await?;
        for _ in 0..ATTEMPTS {
            let group = self.group(channel).await?;
            let removal = self.groups.in_group(&group, |store, group| {
                if !store.has_group(group)? {
                    return Ok(None);
                }
                let retired = store.retired_members(group)?;
                if retired.is_empty() {
                    return Ok(None);
                }
                store.remove_members(group, &retired).map(Some)
            });
            let Some(removal) = removal.await? else {
                return Ok(());
            };
            if self.submit(channel, removal, Vec::new()).await? == Submitted::Merged {
                return Ok(());
            }
            self.catch_up(channel, how.rejoin, None).await?;
        }
        Err(busy("Could not take your old devices out of the channel; try again."))
    }

    async fn join(&mut self, channel: &str, how: Joining) -> Result<()> {
        let mut report = how.report;
        loop {
            if !self.is_in(channel).await? {
                self.take_welcomes().await?;
            }
            if self.is_in(channel).await? {
                self.catch_up(channel, how.rejoin, None).await?;
                if !how.rejoin || self.is_in(channel).await? {
                    return Ok(());
                }
            }
            match self.join_by_itself(channel, how.rejoin, report).await? {
                Joined::Yes => return Ok(()),
                Joined::Reported => report = false,
            }
        }
    }

    async fn join_by_itself(&mut self, channel: &str, rejoin: bool, report: bool) -> Result<Joined> {
        let can_report = report && self.groups.has_generations;
        let mut last = None;
        for _ in 0..ATTEMPTS {
            let generation = self.generation(channel).await?;
            let group = group_id(channel, generation)?;
            let request = GetGroupStateRequest {
                channel_id: channel.to_owned(),
            };
            let state = match self.groups.api.get_group_state(request).await {
                Ok(found) => found.state.unwrap_or_default(),
                Err(error) if error.is("group_not_found") => {
                    if self.create(channel).await? {
                        return Ok(Joined::Yes);
                    }
                    continue;
                }
                Err(error) => return Err(error.into()),
            };
            if self.groups.has_generations && state.generation != generation {
                self.move_to(channel, state.generation).await?;
                continue;
            }
            let Some(info) = state.group_info.clone() else {
                let message = "The group has no published state to join from.";
                return Err(ApiError::new("group_unavailable", message).into());
            };
            let epoch = state.group_info_epoch;
            last = Some(state);

            let from = info.clone();
            let joined = self
                .groups
                .in_group(&group, move |store, group| store.join_by_external_commit(group, &from));
            let commit = match joined.await {
                Ok((_, commit)) => commit,
                Err(error) => {
                    // A changed identity waits for the person. Of any other, nobody can join from this.
                    self.groups.note_identity_change(&error).await;
                    if !(can_report && is_unprocessable(&error)) {
                        return Err(error.into());
                    }
                    self.report(channel, generation, epoch, &info).await?;
                    return Ok(Joined::Reported);
                }
            };
            let submitted = self.submit_commit(channel, &commit, Vec::new()).await;
            if let Err(error) = submitted {
                // No answer is no refusal. This device is in the group already, so if the server's log has exactly this
                // commit all is well. Anything else may have gone another way, and starts over.
                let is_in_the_log = error.is_network() && self.server_has(channel, generation, &commit).await;
                if !is_in_the_log {
                    // Not deleted: what was read in an earlier membership stays.
                    self.groups
                        .in_group(&group, |store, group| store.reset_group(group))
                        .await?;
                    if !error.is("epoch_conflict") {
                        return Err(error.into());
                    }
                    pause().await;
                    continue;
                }
            }
            self.groups
                .in_group(&group, |store, group| store.merge_pending_commit(group))
                .await?;
            self.groups.epoch_changed(channel);
            // Nothing from before can be read.
            self.groups.heard.lock().channels.insert(channel.to_owned(), i64::MIN);
            self.publish_group_info(channel).await?;
            self.catch_up(channel, rejoin, None).await?;
            return Ok(Joined::Yes);
        }
        // Every try came too late. With a published state older than the group, nobody is publishing one that could be
        // joined: most likely behind a commit that nobody can process.
        if let Some(GroupState {
            group_info: Some(info),
            group_info_epoch,
            epoch,
            generation,
            ..
        }) = last
            && can_report
            && group_info_epoch < epoch
        {
            self.report(channel, generation, group_info_epoch, &info).await?;
            return Ok(Joined::Reported);
        }
        Err(busy("Could not join the channel's encryption group; try again."))
    }

    /// Makes the channel's group, with this device in it, and then adds everybody who belongs. False when another was
    /// first.
    async fn create(&mut self, channel: &str) -> Result<bool> {
        let group = self.group(channel).await?;
        let info = self.groups.in_group(&group, |store, group| {
            store.create_group(group)?;
            store.group_info(group)
        });
        let request = CreateGroupRequest {
            channel_id: channel.to_owned(),
            group_info: info.await?,
        };
        if let Err(error) = self.groups.api.create_group(request).await {
            self.groups
                .in_group(&group, |store, group| store.reset_group(group))
                .await?;
            match error.code.as_str() {
                "group_exists" => {}
                // Whoever reported the last one is making this.
                "group_reserved" => pause().await,
                "wrong_group" if self.groups.has_generations => {
                    self.look_for_a_newer_one(channel).await?;
                }
                _ => return Err(error.into()),
            }
            return Ok(false);
        }
        // Whoever is missed is added at the next comparison, or joins by themselves.
        if let Err(error) = self.reconcile(channel).await {
            log::warn!("groups: could not add everybody to {channel}: {error}");
        }
        Ok(true)
    }

    pub(super) async fn submit_commit(
        &self,
        channel: &str,
        commit: &PendingCommit,
        welcome_recipients: Vec<raindrop_proto::v1::DeviceRef>,
    ) -> std::result::Result<(), ApiError> {
        let request = SubmitCommitRequest {
            channel_id: channel.to_owned(),
            commit: commit.commit.clone(),
            welcome: commit.welcome.clone(),
            welcome_recipients,
        };
        self.groups.api.submit_commit(request).await.map(drop)
    }

    /// Whether the server's log has exactly `commit` for the epoch it was made in.
    async fn server_has(&self, channel: &str, generation: i64, commit: &PendingCommit) -> bool {
        let made_in = i64::try_from(commit.epoch_after).unwrap_or(i64::MAX) - 1;
        let request = SyncGroupRequest {
            channel_id: channel.to_owned(),
            from_epoch: made_in,
            generation,
        };
        match self.groups.api.sync_group(request).await {
            Ok(sync) => sync
                .commits
                .iter()
                .any(|logged| logged.epoch == made_in && logged.message == commit.commit),
            Err(error) => {
                log::warn!("groups: could not check the log of {channel}: {error}");
                false
            }
        }
    }

    /// Takes the invitations of others into their groups.
    pub(super) async fn take_welcomes(&mut self) -> Result<()> {
        let welcomes = self.groups.api.list_welcomes(ListWelcomesRequest {}).await?.welcomes;
        if welcomes.is_empty() {
            return Ok(());
        }
        let mut welcome_ids = Vec::with_capacity(welcomes.len());
        for welcome in welcomes {
            match self.take_welcome(&welcome.channel_id, welcome.welcome).await {
                // One that is of no use, with its key package spent or a member who fails the checks: joining by itself
                // remains.
                Err(GroupError::Crypto(error)) => {
                    log::warn!("groups: the welcome to {} is of no use: {error}", welcome.channel_id);
                }
                taken => taken?,
            }
            welcome_ids.push(welcome.welcome_id);
        }
        self.groups.api.ack_welcomes(AckWelcomesRequest { welcome_ids }).await?;
        Ok(())
    }

    async fn take_welcome(&mut self, channel: &str, welcome: Vec<u8>) -> Result<()> {
        if self.is_in(channel).await? {
            return Ok(());
        }
        let joined = self
            .groups
            .store
            .run(move |store| store.join_from_welcome(&welcome))
            .await?;
        // It may be the first that this device hears of a new generation.
        let is_current = joined == self.group(channel).await?
            || self.groups.has_generations && {
                let now = self.look_for_a_newer_one(channel).await?;
                joined == group_id(channel, now)?
            };
        if is_current {
            self.catch_up(channel, false, None).await?;
        } else {
            log::warn!("groups: the welcome to {channel} is to another group");
            self.groups
                .in_group(&joined, |store, group| store.reset_group(group))
                .await?;
        }
        Ok(())
    }
}

impl Groups {
    /// Leaves keys at the server with which others can add this device while it is away.
    pub(super) async fn top_up_key_packages(&self) -> Result<()> {
        let count = self.api.get_key_package_count(GetKeyPackageCountRequest {}).await?;
        let count = usize::try_from(count.one_time).unwrap_or_default();
        if count >= LOW {
            return Ok(());
        }
        let packages = self.store.run(move |store| {
            let once = store.generate_key_packages(ENOUGH - count, false)?;
            let last = store.generate_key_packages(1, true)?;
            Ok::<_, CryptoError>((once, last))
        });
        let (key_packages, last) = packages.await?;
        let request = UploadKeyPackagesRequest {
            key_packages,
            last_resort: last.into_iter().next(),
        };
        self.api.upload_key_packages(request).await?;
        Ok(())
    }
}

/// Whether a commit or a published group cannot be processed, by this device or any other. Not so of a changed
/// identity, of a group that is not here, or of a store that fails.
pub(super) fn is_unprocessable(error: &CryptoError) -> bool {
    matches!(
        error,
        CryptoError::Verification(_) | CryptoError::Malformed(_) | CryptoError::Mls(_)
    )
}

fn busy(message: &str) -> GroupError {
    ApiError::new("group_busy", message).into()
}
