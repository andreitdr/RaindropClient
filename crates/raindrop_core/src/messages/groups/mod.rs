//! This device's side of every channel's encryption group on one server: making or joining a group, following it from
//! epoch to epoch, keeping it to the devices that belong, and reading and writing in it.
//!
//! **One thing at a time.** Everything that touches a group waits for its [`Turn`]: a commit that is processed while a
//! message is encrypted would have each see another epoch. A turn goes on even when nobody waits for it any more.
//!
//! **Who belongs is checked by every member** ([`members`]). The server cannot read a commit, so it cannot tell whom one
//! adds. Each device compares the group with the server's roster, and commits the difference.
//!
//! **A changed identity key is the person's decision.** The crypto core holds that member's messages, and leaves a group
//! whose commit it refuses. Both are in [`identity_changes`](ChannelGroups::identity_changes) until the person accepts
//! the new key, however often the app starts in between.
//!
//! **A group that nobody can follow is replaced** ([`follow`]). A device that cannot process a commit tries once to join
//! anew, and otherwise reports it. The server then starts a new generation of the channel's group, which that device
//! makes and the others join, each member checked as always. What was read in an older one stays.
//!
//! **Messages are read in the order they were sent** ([`read`]). A key is gone once used, those before it soon after,
//! and an epoch's two commits later. So what arrived while nobody was looking is read before anything newer, and while
//! the event stream is up every message as it arrives, whichever channel is open.

mod follow;
mod id;
mod join;
mod members;
mod read;
#[cfg(test)]
mod tests;

use std::{
    collections::{HashMap, HashSet},
    sync::Arc,
    time::Duration,
};

use futures_util::future::{BoxFuture, FutureExt};
use parking_lot::Mutex;
use raindrop_crypto::{CryptoError, Session, store::PendingIdentityChange};
use raindrop_proto::v1::{DeviceRef, GetGroupGenerationRequest, server_event::Event};
use tokio::{
    sync::{MutexGuard, broadcast, watch},
    task::JoinSet,
    time::sleep,
};

pub use id::{channel_of, group_id};
pub use read::{Opened, Sealed};

use join::Joining;

use super::payload::Payload;
use crate::{
    error::ApiError,
    net::{Api, Update, Updates},
    random,
    servers::{ServerSession, capabilities},
    storage::CryptoStore,
    tasks::Tasks,
};

/// How often a commit is made again when another device's was first.
const ATTEMPTS: usize = 4;

/// What a call's media keys are drawn from the group for, and how many of them the call engine holds at once.
const MEDIA_KEYS: &str = "raindrop/voice/v1";
const MEDIA_KEYS_HELD: u64 = 16;

#[derive(Debug, thiserror::Error)]
pub enum GroupError {
    #[error(transparent)]
    Api(#[from] ApiError),
    #[error(transparent)]
    Crypto(#[from] CryptoError),
}

pub type Result<T> = std::result::Result<T, GroupError>;

/// Something about a group that others follow.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum GroupEvent {
    /// The group of this channel is in another epoch, or this device came into it or left. A call takes its new key.
    Epoch(String),
    /// A message brought a new key to this member's profile.
    ProfileKey(String),
}

pub struct ChannelGroups {
    groups: Arc<Groups>,
    tasks: Tasks,
}

struct Groups {
    api: Api,
    store: CryptoStore,
    me: DeviceRef,
    /// Whether the server keeps generations, and whether it has edits and reactions.
    has_generations: bool,
    has_updates: bool,
    state: tokio::sync::Mutex<State>,
    heard: Mutex<Heard>,
    /// What this device encrypted and the server may already send back while the answer to the send is on its way.
    in_flight: Mutex<HashMap<Vec<u8>, InFlight>>,
    events: broadcast::Sender<GroupEvent>,
    identity_changes: watch::Sender<Vec<PendingIdentityChange>>,
}

/// Only touched in turn.
#[derive(Default)]
struct State {
    /// What the server pushes. Others follow the same stream, and what one of them opens first would lose what came before
    /// it. So whoever is next hears everything that has come, before anything else.
    updates: Option<Updates>,
    /// The stream was opened anew, and what that takes is still to be done.
    is_reopened: bool,
    /// Channels whose members are to be looked at.
    to_reconcile: Vec<String>,
    /// The generation each channel's group is in, as far as this device knows. It only ever goes up.
    generations: HashMap<String, i64>,
    /// Channels with a commit of this device's of which it does not know whether the server took it. The core keeps it
    /// waiting: the next sync either brings it back, or shows that the server never had it.
    unsettled: HashSet<String>,
    /// What was erased since the app started, so that a deleted message seen again is not looked for each time.
    forgotten: HashSet<String>,
    /// The key last read for each member's profile, so that the store is not asked for each message.
    profile_keys: HashMap<String, Vec<u8>>,
}

/// Which channels have no unread message left behind, up to when: those before were read, and the event stream brings each
/// since.
#[derive(Default)]
struct Heard {
    /// Counts the times the stream was opened, as nothing says what was sent in between.
    connection: u64,
    channels: HashMap<String, i64>,
}

struct InFlight {
    group: Vec<u8>,
    payload: Payload,
}

/// Whoever has it is the only one at the groups.
struct Turn<'a> {
    groups: &'a Groups,
    state: MutexGuard<'a, State>,
}

/// What became of a commit.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Submitted {
    Merged,
    /// Another device's was first, so this one is gone.
    Lost,
}

impl ChannelGroups {
    /// Must be called within a Tokio runtime. `me` is this device, whose keys are in the session's store. Of the two that
    /// follow the server's events one is heard in turn, and the other says that there is something to hear.
    pub(crate) fn start(session: &ServerSession, me: DeviceRef, updates: [Updates; 2]) -> Arc<Self> {
        let [heard, news] = updates;
        let groups = Self::new(session, me, Some(heard));
        groups.tasks.spawn(groups.groups.clone().follow(news));
        groups
    }

    fn new(session: &ServerSession, me: DeviceRef, updates: Option<Updates>) -> Arc<Self> {
        let groups = Groups {
            api: session.api.clone(),
            store: session.store.clone(),
            me,
            has_generations: session.offers(capabilities::GROUP_RESET),
            has_updates: session.offers(capabilities::MESSAGE_UPDATES),
            state: tokio::sync::Mutex::new(State {
                updates,
                ..State::default()
            }),
            heard: Default::default(),
            in_flight: Default::default(),
            events: broadcast::Sender::new(256),
            identity_changes: Default::default(),
        };
        Arc::new(Self {
            groups: Arc::new(groups),
            tasks: Tasks::default(),
        })
    }

    pub(crate) fn stop(&self) {
        self.tasks.stop();
    }

    pub fn events(&self) -> broadcast::Receiver<GroupEvent> {
        self.groups.events.subscribe()
    }

    /// The changed identity keys that wait for the person to compare the new safety number.
    pub fn identity_changes(&self) -> watch::Receiver<Vec<PendingIdentityChange>> {
        self.groups.identity_changes.subscribe()
    }

    /// The person accepts `key` as `user_id`'s. The messages held for it can be read from then on, and each channel it
    /// took this device out of is joined again: at its next use, where that does not work now.
    pub async fn accept_identity(&self, user_id: &str, key: &[u8]) -> Result<()> {
        let (groups, user_id, key) = (self.groups.clone(), user_id.to_owned(), key.to_owned());
        self.finish(async move {
            let mut turn = groups.turn().await;
            // Accepting clears the record of them.
            let changes = groups.store.run(|store| store.pending_identity_changes()).await?;
            let left: HashSet<_> = changes
                .iter()
                .filter(|change| change.user_id == user_id && change.presented_key == key)
                .flat_map(|change| change.left_group_ids.iter().filter_map(|group| channel_of(group)))
                .collect();
            let accept = move |store: &mut Session| store.accept_changed_identity(&user_id, &key);
            groups.store.run(accept).await?;
            for channel in left {
                if let Err(error) = turn.ensure_joined(&channel, Joining::default()).await {
                    log::warn!("groups: {channel} is not joined again yet: {error}");
                }
            }
            groups.read_identity_changes().await;
            Ok(())
        })
        .await
    }

    /// Makes sure that this device is in the channel's group and has read everything: what opening the channel does.
    /// With the event stream down nothing else would, so it looks for messages whatever it has heard.
    pub async fn ensure_joined(&self, channel: &str) -> Result<()> {
        let (groups, channel) = (self.groups.clone(), channel.to_owned());
        self.finish(async move {
            let mut turn = groups.turn().await;
            groups.heard.lock().channels.remove(&channel);
            turn.ensure_joined(&channel, Joining::default()).await
        })
        .await
    }

    /// The key a call in `channel` is encrypted with now, and its slot in the engine. Drawn from the group, so exactly
    /// its members have it, and neither the server nor the media server. It changes with each epoch.
    pub async fn media_key(&self, channel: &str) -> Result<([u8; 32], u32)> {
        let (groups, channel) = (self.groups.clone(), channel.to_owned());
        self.finish(async move {
            let mut turn = groups.turn().await;
            turn.ensure_joined(&channel, Joining::default()).await?;
            let group = turn.group(&channel).await?;
            let keys = groups.in_group(&group, |store, group| {
                Ok((store.epoch(group)?, store.export_secret(group, MEDIA_KEYS, group, 32)?))
            });
            let (epoch, key) = keys.await?;
            let key = key
                .try_into()
                .map_err(|_| CryptoError::Mls("not a key of 32 bytes".into()))?;
            Ok((key, (epoch % MEDIA_KEYS_HELD) as u32))
        })
        .await
    }

    /// Gives this device new keys in the channel, and with them everybody a new epoch.
    pub async fn rotate(&self, channel: &str) -> Result<()> {
        let (groups, channel) = (self.groups.clone(), channel.to_owned());
        self.finish(async move { groups.turn().await.rotate(&channel).await })
            .await
    }

    /// Does `work` to its end, even when nobody waits for it any more.
    fn finish<T: Send + 'static>(
        &self,
        work: impl Future<Output = Result<T>> + Send + 'static,
    ) -> BoxFuture<'_, Result<T>> {
        let work = work.boxed();
        async move {
            let done = self.tasks.finish(work).await;
            done.unwrap_or_else(|| Err(ApiError::session_ended().into()))
        }
        .boxed()
    }
}

impl Groups {
    /// Waits for everybody before, and then hears what the server has pushed meanwhile.
    fn turn(&self) -> BoxFuture<'_, Turn<'_>> {
        let turn = async {
            let mut turn = Turn {
                groups: self,
                state: self.state.lock().await,
            };
            turn.hear_all().await;
            turn
        };
        turn.boxed()
    }

    /// Has everything heard that the server pushes, for as long as it does.
    async fn follow(self: Arc<Self>, mut news: Updates) {
        self.read_identity_changes().await;
        self.connected().await;
        // Those that wait before they reconcile.
        let mut later = JoinSet::new();
        while news.next().await.is_some() {
            let mut turn = self.turn().await;
            let to_reconcile = std::mem::take(&mut turn.state.to_reconcile);
            let is_reopened = turn.state.is_reopened;
            drop(turn);
            if is_reopened {
                self.connected().await;
            }
            while later.try_join_next().is_some() {}
            for channel in to_reconcile {
                later.spawn(self.clone().reconcile_later(channel));
            }
        }
    }

    /// The stream is open: what came while it was not is read at the next use of each channel.
    async fn connected(&self) {
        let mut turn = self.turn().await;
        if !std::mem::take(&mut turn.state.is_reopened) {
            turn.forget_heard();
        }
        if let Err(error) = turn.take_welcomes().await {
            log::warn!("groups: could not take the welcomes: {error}");
        }
        drop(turn);
        if let Err(error) = self.top_up_key_packages().await {
            log::warn!("groups: could not upload key packages: {error}");
        }
    }

    /// Everybody in the group hears the same event. The wait keeps most of them from making the same commit.
    async fn reconcile_later(self: Arc<Self>, channel: String) {
        sleep(Duration::from_millis((200 + random::below(1800)).into())).await;
        let mut turn = self.turn().await;
        let reconciled = async {
            if turn.is_in(&channel).await? {
                turn.catch_up(&channel, true, None).await?;
                turn.reconcile(&channel).await?;
            }
            Ok::<_, GroupError>(())
        };
        if let Err(error) = reconciled.await {
            log::warn!("groups: could not reconcile {channel}: {error}");
        }
    }

    /// Works with the store on one group.
    async fn in_group<T: Send + 'static>(
        &self,
        group: &[u8],
        work: impl FnOnce(&mut Session, &[u8]) -> std::result::Result<T, CryptoError> + Send + 'static,
    ) -> std::result::Result<T, CryptoError> {
        let group = group.to_owned();
        self.store.run(move |store| work(store, &group)).await
    }

    fn tell(&self, event: GroupEvent) {
        // Nobody may be following.
        let _ = self.events.send(event);
    }

    fn epoch_changed(&self, channel: &str) {
        self.tell(GroupEvent::Epoch(channel.to_owned()));
    }

    /// Reads again which changed keys wait for the person. The core has written each down as it met it.
    async fn read_identity_changes(&self) {
        match self.store.run(|store| store.pending_identity_changes()).await {
            Ok(changes) => drop(self.identity_changes.send_if_modified(|now| {
                let is_new = *now != changes;
                *now = changes;
                is_new
            })),
            Err(error) => log::warn!("groups: could not read the changed identities: {error}"),
        }
    }

    /// Whether `error` is a changed identity.
    async fn note_identity_change(&self, error: &CryptoError) -> bool {
        let is_one = matches!(error, CryptoError::IdentityChanged { .. });
        if is_one {
            self.read_identity_changes().await;
        }
        is_one
    }
}

impl Turn<'_> {
    async fn hear_all(&mut self) {
        let mut put_off = HashSet::new();
        while let Some(update) = self.state.updates.as_mut().and_then(Updates::next_now) {
            match update {
                Update::Event(event) => self.hear_next(&event, &mut put_off).await,
                Update::Resync => {
                    self.forget_heard();
                    self.state.is_reopened = true;
                }
            }
        }
    }

    /// `put_off` are the channels that cannot be read just now. Whoever reads there next reads up on it first, so that is
    /// not tried again for every message: a phone that wakes up may have hundreds, and a connection that is dead.
    async fn hear_next(&mut self, event: &Event, put_off: &mut HashSet<String>) {
        let sealed = match event {
            Event::MessageCreated(message) => Sealed::message(message),
            Event::MessageUpdated(update) => Some(Sealed::update(update)),
            _ => None,
        };
        let heard = match &sealed {
            Some(sealed) if put_off.contains(&sealed.channel) => Ok(()),
            Some(sealed) => self.open_next(sealed).await,
            None => self.hear(event).await,
        };
        if let Err(error) = heard {
            log::warn!("groups: {error}");
            put_off.extend(sealed.map(|sealed| sealed.channel));
        }
    }

    /// Something may have been sent that the stream did not bring.
    fn forget_heard(&mut self) {
        let mut heard = self.groups.heard.lock();
        heard.connection += 1;
        heard.channels.clear();
    }

    async fn hear(&mut self, event: &Event) -> Result<()> {
        match event {
            Event::MessageDeleted(message) => {
                let deleted = (message.message_id.clone(), read::sent_at(message.sent_at.as_ref()));
                self.forget(&message.channel_id, vec![deleted]).await?;
            }
            Event::MessageUpdateRemoved(removed) => {
                self.forget(&removed.channel_id, vec![(removed.update_id.clone(), None)])
                    .await?;
            }
            Event::Handshake(handshake) => {
                if self.is_in(&handshake.channel_id).await? {
                    self.catch_up(&handshake.channel_id, true, None).await?;
                }
            }
            Event::Welcome(_) => self.take_welcomes().await?,
            Event::KeyPackagesLow(_) => self.groups.top_up_key_packages().await?,
            Event::GroupReset(reset) if self.groups.has_generations => {
                self.move_to(&reset.channel_id, reset.generation).await?;
            }
            Event::GroupReconcile(reconcile) => self.state.to_reconcile.push(reconcile.channel_id.clone()),
            _ => {}
        }
        Ok(())
    }

    /// The channel's group in the generation it is in now.
    async fn group(&mut self, channel: &str) -> Result<Vec<u8>> {
        Ok(group_id(channel, self.generation(channel).await?)?)
    }

    async fn is_in(&mut self, channel: &str) -> Result<bool> {
        let group = self.group(channel).await?;
        Ok(self
            .groups
            .in_group(&group, |store, group| store.has_group(group))
            .await?)
    }

    async fn epoch(&self, group: &[u8]) -> Result<u64> {
        Ok(self.groups.in_group(group, |store, group| store.epoch(group)).await?)
    }

    /// The generation the channel's group is in: known, or asked of the server once.
    async fn generation(&mut self, channel: &str) -> Result<i64> {
        if !self.groups.has_generations {
            return Ok(0);
        }
        if let Some(known) = self.state.generations.get(channel) {
            return Ok(*known);
        }
        self.look_for_a_newer_one(channel).await
    }

    /// Asks the server which generation the channel's group is in, and goes there.
    async fn look_for_a_newer_one(&mut self, channel: &str) -> Result<i64> {
        let request = GetGroupGenerationRequest {
            channel_id: channel.to_owned(),
        };
        let now = self.groups.api.get_group_generation(request).await?.generation;
        self.move_to(channel, now).await?;
        Ok(self.state.generations.get(channel).copied().unwrap_or(now))
    }

    /// Follows the channel's group to `generation`, and never back: a server cannot lead this device into one it has
    /// left. The keys of those left behind go, and what was read there stays.
    async fn move_to(&mut self, channel: &str, generation: i64) -> Result<()> {
        /// How many before the one a device first hears of may have left something here.
        const LEFT_BEHIND: i64 = 8;

        let known = self.state.generations.get(channel).copied();
        if known.is_some_and(|known| generation <= known) {
            return Ok(());
        }
        let left = match known {
            Some(known) => vec![known],
            None => (generation.saturating_sub(LEFT_BEHIND).max(0)..generation).collect(),
        };
        let left: Vec<_> = left
            .into_iter()
            .map(|old| group_id(channel, old))
            .collect::<std::result::Result<_, _>>()?;
        self.state.generations.insert(channel.to_owned(), generation);
        self.state.unsettled.remove(channel);
        let dropped = self.groups.store.run(move |store| {
            let mut dropped = false;
            for group in &left {
                if store.has_group(group)? {
                    store.reset_group(group)?;
                    dropped = true;
                }
            }
            Ok::<_, CryptoError>(dropped)
        });
        if dropped.await? {
            self.groups.epoch_changed(channel);
        }
        Ok(())
    }
}

/// Keeps devices that raced for the same epoch from doing so again at once.
async fn pause() {
    sleep(Duration::from_millis((100 + random::below(400)).into())).await;
}
