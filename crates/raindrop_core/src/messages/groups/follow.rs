//! Following a group from epoch to epoch, and what happens to one that cannot be followed.

use futures_util::future::BoxFuture;
use raindrop_crypto::{CryptoError, Incoming};
use raindrop_proto::v1::{GroupCommit, ResetGroupRequest, SyncGroupRequest, SyncGroupResponse};
use sha2::{Digest, Sha256};

use super::{
    Result, Turn, group_id,
    join::{Joining, is_unprocessable},
    read::kept_generations,
};
use crate::error::ApiError;

/// What processing a commit came to.
enum Step {
    Next,
    /// This device is not in the group any more, or in another one.
    Out,
}

impl Turn<'_> {
    /// Processes every commit this device has missed, in order, once it has read the messages that need the keys from
    /// before each. Returns whether `own`, a commit of this device's, was among them.
    ///
    /// It takes this device out of the group where the two cannot be brought together: the server no longer has what is
    /// missing, or a commit claims to be this device's own and is not the one it holds. With `rejoin` it then joins
    /// anew at once, and otherwise at the next use. A commit refused for a member's changed identity takes it out too,
    /// and there it waits for [`accept_identity`](super::ChannelGroups::accept_identity).
    ///
    /// One that answers also settles a commit whose fate was unknown: it is among those that come back, or the server
    /// never had it.
    pub(super) fn catch_up<'a>(
        &'a mut self,
        channel: &'a str,
        rejoin: bool,
        own: Option<&'a [u8]>,
    ) -> BoxFuture<'a, Result<bool>> {
        Box::pin(async move {
            let generation = self.generation(channel).await?;
            let group = group_id(channel, generation)?;
            let connection = self.groups.heard.lock().connection;
            let (mut missed, newest) = self.groups.missed(channel, &group, generation).await?;
            let mut was_own = false;
            loop {
                self.groups.read_missed(&group, &mut missed).await?;
                let local = i64::try_from(self.epoch(&group).await?).unwrap_or(i64::MAX);
                let sync = self.sync(channel, generation, local).await?;
                let is_unsettled = self.state.unsettled.remove(channel);
                if self.groups.has_generations && sync.generation > generation {
                    self.move_to(channel, sync.generation).await?;
                    return Ok(false);
                }
                if sync.resync_required {
                    self.groups
                        .in_group(&group, |store, group| store.reset_group(group))
                        .await?;
                    return Ok(false);
                }
                if sync.commits.is_empty() {
                    if is_unsettled {
                        self.groups
                            .in_group(&group, |store, group| store.discard_pending_commit(group))
                            .await?;
                    }
                    self.groups.heard_all(channel, connection, &missed, newest);
                    return Ok(was_own);
                }
                for commit in sync.commits {
                    if commit.epoch < self.epoch(&group).await? as i64 {
                        continue;
                    }
                    was_own |= own == Some(&commit.message);
                    if let Step::Out = self.take_commit(channel, generation, commit, rejoin).await? {
                        return Ok(false);
                    }
                    self.groups.read_missed(&group, &mut missed).await?;
                }
                self.groups.epoch_changed(channel);
                let reached = self.epoch(&group).await? as i64;
                if reached >= sync.epoch {
                    self.groups.heard_all(channel, connection, &missed, newest);
                    return Ok(was_own);
                }
                if reached <= local {
                    let message = "Catching up on the channel's encryption group made no progress.";
                    return Err(ApiError::new("group_stalled", message).into());
                }
            }
        })
    }

    async fn sync(&self, channel: &str, generation: i64, from_epoch: i64) -> Result<SyncGroupResponse> {
        let request = SyncGroupRequest {
            channel_id: channel.to_owned(),
            from_epoch,
            generation,
        };
        Ok(self.groups.api.sync_group(request).await?)
    }

    async fn take_commit(&mut self, channel: &str, generation: i64, commit: GroupCommit, rejoin: bool) -> Result<Step> {
        let group = group_id(channel, generation)?;
        let message = commit.message.clone();
        let processed = self.groups.in_group(&group, move |store, group| {
            let processed = store.process(&message);
            Ok((processed, store.has_group(group)?))
        });
        match processed.await? {
            (Ok((_, Incoming::Commit { removed_self: true, .. })), _) => {
                // Out of the channel: what was read in it goes too, whichever generation it was in.
                let mut groups = Vec::new();
                for old in kept_generations(generation) {
                    groups.push(group_id(channel, old)?);
                }
                let delete = self
                    .groups
                    .store
                    .run(move |store| groups.iter().try_for_each(|group| store.delete_group(group)));
                delete.await?;
                self.groups.epoch_changed(channel);
                Ok(Step::Out)
            }
            (Ok(_), _) => Ok(Step::Next),
            (Err(CryptoError::ResyncRequired), _) => {
                log::warn!("groups: {channel} fell out of step");
                self.groups
                    .in_group(&group, |store, group| store.reset_group(group))
                    .await?;
                self.groups.epoch_changed(channel);
                if rejoin {
                    let once = Joining {
                        rejoin: false,
                        ..Joining::default()
                    };
                    self.ensure_joined(channel, once).await?;
                }
                Ok(Step::Out)
            }
            (Err(error), is_in) => {
                if !is_in {
                    log::warn!("groups: out of {channel}, as a commit was refused: {error}");
                    self.groups.epoch_changed(channel);
                    self.groups.note_identity_change(&error).await;
                }
                if !(self.groups.has_generations && is_unprocessable(&error)) {
                    return Err(error.into());
                }
                log::warn!("groups: {channel} has a commit that cannot be processed: {error}");
                self.recover(channel, generation, &commit, rejoin).await?;
                Ok(Step::Out)
            }
        }
    }

    /// The commit cannot be processed here. If only this device's copy was broken, joining anew is all it takes, which
    /// is tried once with `rejoin`. Otherwise the group is broken for everybody, and is reported.
    async fn recover(&mut self, channel: &str, generation: i64, commit: &GroupCommit, rejoin: bool) -> Result<()> {
        let group = group_id(channel, generation)?;
        self.groups
            .in_group(&group, |store, group| store.reset_group(group))
            .await?;
        self.groups.epoch_changed(channel);
        let once = Joining {
            rejoin: false,
            report: false,
        };
        if rejoin {
            match self.ensure_joined(channel, once).await {
                Ok(()) if self.is_in(channel).await? => return Ok(()),
                Ok(()) => {}
                Err(super::GroupError::Api(error)) if error.is_network() => return Err(error.into()),
                Err(super::GroupError::Crypto(error @ CryptoError::IdentityChanged { .. })) => {
                    return Err(error.into());
                }
                Err(error) => log::warn!("groups: could not join {channel} anew: {error}"),
            }
        }
        self.report(channel, generation, commit.epoch, &commit.message).await?;
        if rejoin {
            self.ensure_joined(channel, once).await?;
        }
        Ok(())
    }

    /// Asks the server for a new generation of the channel's group, as nobody gets past `reported`: a commit, or the
    /// published state. Goes where it says, which may be the one that another member's report has started.
    pub(super) async fn report(&mut self, channel: &str, generation: i64, epoch: i64, reported: &[u8]) -> Result<()> {
        let request = ResetGroupRequest {
            channel_id: channel.to_owned(),
            generation,
            reported_epoch: epoch,
            reported_sha256: Sha256::digest(reported).to_vec(),
        };
        let reset = self.groups.api.reset_group(request).await?;
        log::warn!("groups: {channel} is in generation {} from here on", reset.generation);
        self.move_to(channel, reset.generation).await
    }
}
