//! Keeping a group to the devices that belong in it, and the commits that change it.

use std::collections::HashSet;

use raindrop_crypto::{CryptoError, PendingCommit};
use raindrop_proto::v1::{ClaimKeyPackagesRequest, DeviceRef, GetGroupRosterRequest, PutGroupInfoRequest};

use super::{ATTEMPTS, GroupError, Result, Submitted, Turn, join::Joining};
use crate::error::ApiError;

impl Turn<'_> {
    /// Commits the difference between the group and the server's roster: a device goes that should not be there, added
    /// by a member who misbehaves, revoked, or of somebody who lost access; and those come that are missing.
    pub(super) async fn reconcile(&mut self, channel: &str) -> Result<()> {
        for _ in 0..ATTEMPTS {
            if !self.is_in(channel).await? {
                return Ok(());
            }
            match self.reconcile_once(channel).await {
                Ok(true) => return Ok(()),
                Ok(false) => {}
                // A device lost its access between the two calls.
                Err(GroupError::Api(error)) if error.is("not_allowed_in_group") => {}
                Err(error) => return Err(error),
            }
        }
        Ok(())
    }

    /// Returns whether there is nothing left to do.
    async fn reconcile_once(&mut self, channel: &str) -> Result<bool> {
        let request = GetGroupRosterRequest {
            channel_id: channel.to_owned(),
        };
        let roster = self.groups.api.get_group_roster(request).await?.devices;
        let group = self.group(channel).await?;
        let members = self
            .groups
            .in_group(&group, |store, group| store.members(group))
            .await?;
        let present: HashSet<_> = members
            .iter()
            .map(|member| (member.user_id.as_str(), member.device_id.as_str()))
            .collect();
        let belonging: HashSet<_> = roster
            .iter()
            .map(|device| (device.user_id.as_str(), device.device_id.as_str()))
            .collect();
        let me = &self.groups.me;
        let stale: Vec<_> = members
            .iter()
            .filter(|member| {
                let device = (member.user_id.as_str(), member.device_id.as_str());
                !belonging.contains(&device) && member.device_id != me.device_id
            })
            .map(|member| member.leaf_index)
            .collect();
        if !stale.is_empty() {
            let removal = self
                .groups
                .in_group(&group, move |store, group| store.remove_members(group, &stale))
                .await?;
            self.submit_or_catch_up(channel, removal, Vec::new()).await?;
            // That may have been all.
            return Ok(false);
        }

        let mut missing: Vec<_> = roster
            .iter()
            .filter(|device| !present.contains(&(device.user_id.as_str(), device.device_id.as_str())) && *device != me)
            .cloned()
            .collect();
        missing.dedup();
        if missing.is_empty() {
            return Ok(true);
        }
        // Those with none left join by themselves, the next time they open the channel.
        let request = ClaimKeyPackagesRequest {
            channel_id: channel.to_owned(),
            devices: missing,
        };
        let claimed = self.groups.api.claim_key_packages(request).await?.key_packages;
        let packages: Vec<_> = claimed
            .into_iter()
            .map(|package| {
                let device = DeviceRef {
                    user_id: package.user_id,
                    device_id: package.device_id,
                };
                (device, package.key_package)
            })
            .collect();
        match self.add_all(&group, packages).await? {
            Some((commit, recipients)) => self.submit_or_catch_up(channel, commit, recipients).await,
            None => Ok(true),
        }
    }

    /// Commits adding these devices. Somebody whose key package fails the checks, most often for a changed identity, is
    /// left out, so as not to keep the others out.
    async fn add_all(
        &self,
        group: &[u8],
        mut packages: Vec<(DeviceRef, Vec<u8>)>,
    ) -> Result<Option<(PendingCommit, Vec<DeviceRef>)>> {
        while !packages.is_empty() {
            let (devices, keys): (Vec<_>, Vec<_>) = packages.iter().cloned().unzip();
            let added = self
                .groups
                .in_group(group, move |store, group| store.add_members(group, &keys));
            match added.await {
                Ok(commit) => return Ok(Some((commit, devices))),
                Err(CryptoError::IdentityChanged { user_id, .. }) => {
                    log::warn!("groups: {user_id} is not added, as their identity changed");
                    packages.retain(|(device, _)| device.user_id != user_id);
                }
                Err(error) => {
                    log::warn!("groups: nobody is added: {error}");
                    return Ok(None);
                }
            }
        }
        Ok(None)
    }

    /// Returns whether the commit is in. When another device's was first, that one has been followed.
    async fn submit_or_catch_up(
        &mut self,
        channel: &str,
        commit: PendingCommit,
        recipients: Vec<DeviceRef>,
    ) -> Result<bool> {
        let submitted = self.submit(channel, commit, recipients).await?;
        if submitted == Submitted::Lost {
            self.catch_up(channel, true, None).await?;
        }
        Ok(submitted == Submitted::Merged)
    }

    /// Submits a commit this device holds, and merges it once the server has it.
    ///
    /// No answer is no refusal. The server may have it, and this device could not follow the group past a commit of its
    /// own that it let go. So it stays until the log says what became of it.
    pub(super) async fn submit(
        &mut self,
        channel: &str,
        commit: PendingCommit,
        recipients: Vec<DeviceRef>,
    ) -> Result<Submitted> {
        let group = self.group(channel).await?;
        match self.submit_commit(channel, &commit, recipients).await {
            Ok(()) => {}
            Err(error) if error.is_network() => return self.settle(channel, &commit, error).await,
            Err(error) => {
                self.groups
                    .in_group(&group, |store, group| store.discard_pending_commit(group))
                    .await?;
                return match error.is("epoch_conflict") {
                    true => Ok(Submitted::Lost),
                    false => Err(error.into()),
                };
            }
        }
        self.groups
            .in_group(&group, |store, group| store.merge_pending_commit(group))
            .await?;
        self.groups.epoch_changed(channel);
        self.publish_group_info(channel).await?;
        Ok(Submitted::Merged)
    }

    /// Finds out whether the server has `commit`, whose submission got no answer. Fails with the `cause` when it does
    /// not, or cannot be asked either: then the next sync that works decides.
    async fn settle(&mut self, channel: &str, commit: &PendingCommit, cause: ApiError) -> Result<Submitted> {
        let group = self.group(channel).await?;
        let before = self.epoch(&group).await?;
        self.state.unsettled.insert(channel.to_owned());
        // A group that cannot follow the log is joined anew at the next use.
        let is_in = match self.catch_up(channel, false, Some(&commit.commit)).await {
            Err(GroupError::Api(error)) => {
                log::warn!("groups: a commit to {channel} is left open: {error}");
                return Err(cause.into());
            }
            settled => settled?,
        };
        if is_in {
            self.publish_group_info(channel).await?;
            return Ok(Submitted::Merged);
        }
        let went_on = self.groups.in_group(&group, move |store, group| {
            Ok(store.has_group(group)? && store.epoch(group)? > before)
        });
        match went_on.await? {
            true => Ok(Submitted::Lost),
            false => Err(cause.into()),
        }
    }

    /// Gives the server what a device needs to join by itself.
    pub(super) async fn publish_group_info(&mut self, channel: &str) -> Result<()> {
        let group = self.group(channel).await?;
        let info = self
            .groups
            .in_group(&group, |store, group| store.group_info(group))
            .await?;
        let request = PutGroupInfoRequest {
            channel_id: channel.to_owned(),
            group_info: info,
        };
        match self.groups.api.put_group_info(request).await {
            // Somebody was faster, and theirs will do.
            Err(error) if !error.is("epoch_conflict") => Err(error.into()),
            _ => Ok(()),
        }
    }

    pub(super) async fn rotate(&mut self, channel: &str) -> Result<()> {
        self.ensure_joined(channel, Joining::default()).await?;
        let group = self.group(channel).await?;
        let update = self
            .groups
            .in_group(&group, |store, group| store.self_update(group))
            .await?;
        // Another device's commit renewed the keys just the same.
        self.submit_or_catch_up(channel, update, Vec::new()).await?;
        Ok(())
    }
}
