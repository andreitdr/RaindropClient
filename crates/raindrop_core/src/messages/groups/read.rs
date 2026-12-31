//! Reading and writing in a channel's group.

use std::{collections::HashMap, ops::RangeInclusive};

use futures_util::future::BoxFuture;
use raindrop_crypto::{CryptoError, Session, store::CachedMessage};
use raindrop_proto::v1::{
    ChannelMessage, GetHistoryRequest, ListMessageUpdatesRequest, MessageUpdate, SendEncryptedMessageRequest,
    SendMessageUpdateRequest,
};

use super::{ChannelGroups, GroupError, GroupEvent, Groups, InFlight, Joining, Result, Turn, group_id};
use crate::{
    error::{ApiError, ApiResult},
    messages::{
        payload::{Payload, PayloadKind},
        proof::{Sender, is_unproven},
        rotation::Rotation,
    },
    time::{now_ms, stamp_ms},
};

/// How much of the history is read at once, and how often, to find the last message this device has read. A server
/// from before could not send more.
const PAGE: i32 = 50;
const PAGES: usize = 40;
/// Two messages sent at once may arrive in either order.
const OVERLAP: i64 = 60_000;
/// For how many epochs back the core still has the keys.
const PAST_EPOCHS: i64 = 2;

/// Something encrypted in a channel, a message or a change to one, as the server has it.
#[derive(Clone, Debug)]
pub struct Sealed {
    pub channel: String,
    pub id: String,
    pub sent_at_ms: i64,
    pub ciphertext: Vec<u8>,
    pub epoch: i64,
    /// Who the server says wrote it, and with which device.
    pub author: String,
    pub device: Option<String>,
    /// When it disappears.
    pub expires_at_ms: Option<i64>,
}

impl Sealed {
    /// `None` when there is nothing to read: it is deleted, or was never encrypted.
    pub fn message(message: &ChannelMessage) -> Option<Self> {
        Some(Self {
            channel: message.channel_id.clone(),
            id: message.message_id.clone(),
            sent_at_ms: stamp_ms(message.sent_at.as_ref()),
            ciphertext: message.ciphertext.clone().filter(|_| !message.deleted)?,
            epoch: message.epoch?,
            author: message.author_id.clone(),
            device: message.sender_device_id.clone(),
            expires_at_ms: message.expires_at.as_ref().map(|at| stamp_ms(Some(at))),
        })
    }

    pub fn update(update: &MessageUpdate) -> Self {
        Self {
            channel: update.channel_id.clone(),
            id: update.update_id.clone(),
            sent_at_ms: stamp_ms(update.sent_at.as_ref()),
            ciphertext: update.ciphertext.clone(),
            epoch: update.epoch,
            author: update.author_id.clone(),
            device: Some(update.sender_device_id.clone()),
            expires_at_ms: update.expires_at.as_ref().map(|at| stamp_ms(Some(at))),
        }
    }
}

/// What came of reading a message.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Opened {
    Read {
        payload: Box<Payload>,
        /// The sending device's, when it is known: a report takes it along.
        certificate: Option<Vec<u8>>,
    },
    /// Its sender's identity key changed: it is read once the person accepts the new one.
    Held,
    /// The server says that one member wrote it, and the encryption proves another did. It is shown as nobody's.
    WrongAuthor,
    /// Nobody could report it.
    Unproven,
    /// Not for this device: sent before it came, or damaged.
    Unreadable,
}

/// What the server says of something it has just stored.
struct Stored {
    id: String,
    sent_at_ms: i64,
    expires_at_ms: Option<i64>,
}

/// Every generation up to `generation` that this device may hold something of. No honest server gets past the first
/// few, and one that is not must not keep the app counting.
pub(super) fn kept_generations(generation: i64) -> RangeInclusive<i64> {
    generation.saturating_sub(999).max(0)..=generation
}

impl ChannelGroups {
    /// Reads all of these, in the order given, which must be that in which they were sent.
    pub async fn open(&self, sealed: Vec<Sealed>) -> Result<Vec<Opened>> {
        if sealed.is_empty() {
            return Ok(Vec::new());
        }
        let groups = self.groups.clone();
        self.finish(async move {
            let mut turn = groups.turn().await;
            let mut opened = Vec::with_capacity(sealed.len());
            for one in &sealed {
                opened.push(turn.open(one, false).await?);
            }
            Ok(opened)
        })
        .await
    }

    /// Encrypts a message for everybody in the channel and sends it. The plaintext is kept, as this device cannot
    /// decrypt what it sent itself: one that was sent and not kept would be unreadable here, so this must be waited for
    /// to the end.
    pub async fn send_message(&self, channel: &str, payload: &Payload) -> Result<ChannelMessage> {
        let post = |message| -> BoxFuture<'_, _> {
            let request = SendEncryptedMessageRequest {
                channel_id: channel.to_owned(),
                message,
                attachment_ids: payload.attested_files().map(|(id, _)| id.to_owned()).collect(),
            };
            Box::pin(async {
                let sent = self.groups.api.send_encrypted_message(request).await?;
                Ok(sent.message.unwrap_or_default())
            })
        };
        let stored = |message: &ChannelMessage| Stored {
            id: message.message_id.clone(),
            sent_at_ms: stamp_ms(message.sent_at.as_ref()),
            expires_at_ms: sent_at(message.expires_at.as_ref()),
        };
        self.send(channel, payload, post, stored).await
    }

    /// Sends an edit of a message, or a reaction to it, in the same way.
    pub async fn send_update(&self, channel: &str, message: &str, payload: &Payload) -> Result<MessageUpdate> {
        let post = |update| -> BoxFuture<'_, _> {
            let request = SendMessageUpdateRequest {
                message_id: message.to_owned(),
                update,
            };
            Box::pin(async {
                let sent = self.groups.api.send_message_update(request).await?;
                Ok(sent.update.unwrap_or_default())
            })
        };
        let stored = |update: &MessageUpdate| Stored {
            id: update.update_id.clone(),
            sent_at_ms: stamp_ms(update.sent_at.as_ref()),
            expires_at_ms: sent_at(update.expires_at.as_ref()),
        };
        self.send(channel, payload, post, stored).await
    }

    async fn send<'a, T>(
        &self,
        channel: &str,
        payload: &Payload,
        post: impl Fn(Vec<u8>) -> BoxFuture<'a, ApiResult<T>>,
        stored: impl Fn(&T) -> Stored,
    ) -> Result<T> {
        let mut is_second = false;
        loop {
            let ciphertext = self.encrypt(channel, payload).await?;
            match post(ciphertext.clone()).await {
                Ok(answer) => {
                    self.remember_sent(channel, &ciphertext, stored(&answer)).await;
                    return Ok(answer);
                }
                Err(error) => {
                    // The server may have it, and only the answer was lost: then it comes back as an event.
                    if !error.is_network() {
                        self.groups.in_flight.lock().remove(&ciphertext);
                    }
                    if !error.is("stale_epoch") || is_second {
                        return Err(error.into());
                    }
                }
            }
            // The group went on in between.
            is_second = true;
            let (groups, channel) = (self.groups.clone(), channel.to_owned());
            self.finish(async move { groups.turn().await.catch_up(&channel, true, None).await })
                .await?;
        }
    }

    /// The signature with which a reader can report this message.
    pub async fn attest(&self, channel: &str, mut payload: Payload) -> Result<Payload> {
        let (bytes, with_files) = (payload.attested(channel), payload.attests_files());
        let signature = self.groups.store.run(move |store| match with_files {
            true => store.sign_message_attestation_v2(&bytes),
            false => store.sign_message_attestation(&bytes),
        });
        payload.attestation = Some(signature.await?);
        Ok(payload)
    }

    async fn encrypt(&self, channel: &str, payload: &Payload) -> Result<Vec<u8>> {
        let (groups, channel, payload) = (self.groups.clone(), channel.to_owned(), payload.clone());
        self.finish(async move {
            let mut turn = groups.turn().await;
            turn.ensure_joined(&channel, Joining::default()).await?;
            let group = turn.group(&channel).await?;
            let bytes = payload.encode();
            let ciphertext = groups
                .in_group(&group, move |store, group| store.encrypt(group, &bytes))
                .await?;
            let sent = InFlight { group, payload };
            groups.in_flight.lock().insert(ciphertext.clone(), sent);
            Ok(ciphertext)
        })
        .await
    }

    async fn remember_sent(&self, channel: &str, ciphertext: &[u8], stored: Stored) {
        self.groups.keep_sent(ciphertext, stored).await;
        let (groups, channel) = (self.groups.clone(), channel.to_owned());
        self.tasks.spawn(async move {
            // A send never waits for it, and one that fails is tried again after the next message.
            if let Err(error) = groups.turn().await.count_sent(&channel).await {
                log::warn!("groups: could not renew the keys in {channel}: {error}");
            }
        });
    }

    /// Erases this device's copy of what was deleted: messages, each with when it was sent, so that what changed them
    /// goes too; or changes to one, without. A copy that cannot be erased is tried again when it is next seen.
    pub fn forget(&self, channel: &str, deleted: Vec<(String, Option<i64>)>) {
        let (groups, channel) = (self.groups.clone(), channel.to_owned());
        self.tasks.spawn(async move {
            if let Err(error) = groups.turn().await.forget(&channel, deleted).await {
                log::warn!("groups: could not forget what was deleted in {channel}: {error}");
            }
        });
    }
}

pub(super) fn sent_at(at: Option<&prost_types::Timestamp>) -> Option<i64> {
    at.map(|at| stamp_ms(Some(at)))
}

/// Something this device has not read yet.
pub(super) struct Missed {
    id: String,
    sent_at_ms: i64,
    ciphertext: Vec<u8>,
    epoch: i64,
    device: Option<String>,
    expires_at_ms: Option<i64>,
}

impl From<Sealed> for Missed {
    fn from(sealed: Sealed) -> Self {
        Self {
            id: sealed.id,
            sent_at_ms: sealed.sent_at_ms,
            ciphertext: sealed.ciphertext,
            epoch: sealed.epoch,
            device: sealed.device,
            expires_at_ms: sealed.expires_at_ms,
        }
    }
}

#[derive(Clone, Copy)]
enum Log {
    Messages,
    Updates,
}

impl Groups {
    /// What was sent in the channel since the last of it that this device read, oldest first, as far back as it has the
    /// keys, and when the newest there is was sent. Nothing when it has heard everything.
    pub(super) async fn missed(&self, channel: &str, group: &[u8], generation: i64) -> Result<(Vec<Missed>, i64)> {
        if self.heard.lock().channels.contains_key(channel) {
            return Ok((Vec::new(), i64::MIN));
        }
        let known = self.in_group(group, |store, group| {
            Ok((store.store().last_received(group)?, store.epoch(group)?))
        });
        // Only what it read itself: something handed over by another device of the person's may be newer than some that
        // it has yet to read.
        let (last, epoch) = known.await?;
        let end = End {
            read_until: last.map(|last| last - OVERLAP),
            generation,
            oldest_epoch: epoch as i64 - PAST_EPOCHS,
        };
        let (mut missed, mut newest) = self.read_back(Log::Messages, channel, &end).await?;
        if self.has_updates {
            let (updates, newest_update) = self.read_back(Log::Updates, channel, &end).await?;
            missed.extend(updates);
            newest = newest.max(newest_update);
        }
        missed.sort_by(|a, b| (a.sent_at_ms, &a.id).cmp(&(b.sent_at_ms, &b.id)));
        Ok((missed, newest))
    }

    async fn read_back(&self, log: Log, channel: &str, end: &End) -> Result<(Vec<Missed>, i64)> {
        let mut missed = Vec::new();
        let mut newest = i64::MIN;
        let mut before = None;
        for _ in 0..PAGES {
            let (page, next) = match self.read_page(log, channel, before).await {
                Ok(read) => read,
                Err(error) if is_passing(&error) => return Err(error.into()),
                // A voice channel, or one that is no longer this member's.
                Err(_) => break,
            };
            for sealed in page.into_iter().rev() {
                newest = newest.max(sealed.sent_at_ms);
                let generation = super::id::generation_of(channel, &sealed.ciphertext).unwrap_or(end.generation);
                if end.read_until.is_some_and(|until| sealed.sent_at_ms < until)
                    || generation < end.generation
                    || (generation == end.generation && sealed.epoch < end.oldest_epoch)
                {
                    return Ok((missed, newest));
                }
                if generation == end.generation {
                    missed.push(sealed.into());
                }
            }
            if next.is_none() {
                break;
            }
            before = next;
        }
        Ok((missed, newest))
    }

    async fn read_page(
        &self,
        log: Log,
        channel: &str,
        before: Option<String>,
    ) -> ApiResult<(Vec<Sealed>, Option<String>)> {
        match log {
            Log::Messages => {
                let request = GetHistoryRequest {
                    channel_id: channel.to_owned(),
                    before,
                    limit: Some(PAGE),
                    ..Default::default()
                };
                let page = self.api.get_history(request).await?;
                Ok((
                    page.messages.iter().filter_map(Sealed::message).collect(),
                    page.next_cursor,
                ))
            }
            Log::Updates => {
                let request = ListMessageUpdatesRequest {
                    channel_id: channel.to_owned(),
                    before,
                    limit: Some(PAGE),
                };
                let page = self.api.list_message_updates(request).await?;
                Ok((page.updates.iter().map(Sealed::update).collect(), page.next_cursor))
            }
        }
    }

    /// Reads those of `missed` for which the group has the keys by now, and takes them off the list.
    pub(super) async fn read_missed(&self, group: &[u8], missed: &mut Vec<Missed>) -> Result<()> {
        if missed.is_empty() {
            return Ok(());
        }
        let (all, me) = (std::mem::take(missed), self.me.device_id.clone());
        let read = self.in_group(group, move |store, group| {
            let epoch = store.epoch(group)? as i64;
            let (readable, left): (Vec<_>, Vec<_>) = all.into_iter().partition(|one| one.epoch <= epoch);
            let mut met_changed_identity = false;
            for one in readable.iter().filter(|one| one.device.as_deref() != Some(&me)) {
                match receive(store, &one.id, one.sent_at_ms, &one.ciphertext, one.expires_at_ms) {
                    Err(CryptoError::IdentityChanged { .. }) => met_changed_identity = true,
                    // Reading on would lose it, so all of it waits.
                    Err(error) if is_of_the_disk(&error) => return Err(error),
                    // Not for this device.
                    Err(error) => log::debug!("groups: {} is not read: {error}", one.id),
                    Ok(_) => {}
                }
            }
            Ok((left, met_changed_identity))
        });
        let (left, met_changed_identity) = read.await?;
        *missed = left;
        if met_changed_identity {
            self.read_identity_changes().await;
        }
        Ok(())
    }

    /// Everything up to `newest` was read, unless the stream was opened anew since `connection`.
    pub(super) fn heard_all(&self, channel: &str, connection: u64, missed: &[Missed], newest: i64) {
        let mut heard = self.heard.lock();
        if missed.is_empty() && heard.connection == connection {
            let until = heard.channels.entry(channel.to_owned()).or_insert(newest);
            *until = newest.max(*until);
        }
    }
}

/// Where looking for unread messages ends.
struct End {
    read_until: Option<i64>,
    generation: i64,
    oldest_epoch: i64,
}

/// Whether `error` says nothing about the channel, only about now.
fn is_passing(error: &ApiError) -> bool {
    error.is_network() || error.is("rate_limited")
}

/// Whether `error` says nothing about the message, which may well be read another time.
fn is_of_the_disk(error: &CryptoError) -> bool {
    matches!(
        error,
        CryptoError::Store(_) | CryptoError::StoreLocked | CryptoError::Io(_)
    )
}

/// Reads a message, from the store or by decrypting it, which works once.
fn receive(
    store: &mut Session,
    id: &str,
    sent_at_ms: i64,
    ciphertext: &[u8],
    expires_at_ms: Option<i64>,
) -> std::result::Result<Option<CachedMessage>, CryptoError> {
    let read = store.receive_message(id, sent_at_ms, ciphertext)?;
    if let Some(message) = &read {
        forget_on_time(store, &message.group_id, id, expires_at_ms);
    }
    Ok(read)
}

fn forget_on_time(store: &Session, group: &[u8], id: &str, expires_at_ms: Option<i64>) {
    if let Some(expires) = expires_at_ms
        && let Err(error) = store.store().set_message_expiry(group, id, expires)
    {
        log::warn!("groups: {id} may stay longer than it should: {error}");
    }
}

impl Groups {
    /// Stores what this device sent, whether the server's answer or its event says first that it has it. Returns it, if
    /// it is one of those that are on their way.
    async fn keep_sent(&self, ciphertext: &[u8], stored: Stored) -> Option<Payload> {
        let (group, payload) = {
            let in_flight = self.in_flight.lock();
            let sent = in_flight.get(ciphertext)?;
            (sent.group.clone(), sent.payload.clone())
        };
        let (message, bytes) = (ciphertext.to_owned(), payload.encode());
        let kept = self.in_group(&group, move |store, group| {
            store.remember_sent(group, &stored.id, stored.sent_at_ms, &message, &bytes)?;
            forget_on_time(store, group, &stored.id, stored.expires_at_ms);
            Ok(())
        });
        match kept.await {
            Ok(()) => drop(self.in_flight.lock().remove(ciphertext)),
            // It can be read here until the app is closed.
            Err(error) => log::error!("groups: a sent message was not kept: {error}"),
        }
        Some(payload)
    }
}

impl Turn<'_> {
    /// Reads what the stream brings next.
    pub(super) async fn open_next(&mut self, sealed: &Sealed) -> Result<()> {
        let channel = sealed.channel.as_str();
        // This device's own is kept as it is sent.
        let read = if self.is_own(sealed) {
            Ok(())
        } else {
            self.open(sealed, true).await.map(drop)
        };
        let mut heard = self.groups.heard.lock();
        match &read {
            Ok(()) => {
                if let Some(until) = heard.channels.get_mut(channel) {
                    *until = sealed.sent_at_ms.max(*until);
                }
            }
            // Whatever comes after it would lose it, so the channel is read up on first.
            Err(_) => drop(heard.channels.remove(channel)),
        }
        read
    }

    fn is_own(&self, sealed: &Sealed) -> bool {
        sealed.device.as_deref() == Some(&self.groups.me.device_id)
    }

    /// `is_next` is for what the stream brings: everything before it was read, if the channel was heard.
    pub(super) async fn open(&mut self, sealed: &Sealed, is_next: bool) -> Result<Opened> {
        if !is_next && !self.is_own(sealed) {
            // A page of the history may be ahead of the stream, and so of messages that nobody has read yet.
            let mut heard = self.groups.heard.lock();
            if heard
                .channels
                .get(&sealed.channel)
                .is_some_and(|until| *until < sealed.sent_at_ms)
            {
                heard.channels.remove(&sealed.channel);
            }
        }
        self.prepare_to_read(sealed).await?;
        let (id, sent, message, expires) = (
            sealed.id.clone(),
            sealed.sent_at_ms,
            sealed.ciphertext.clone(),
            sealed.expires_at_ms,
        );
        let read = self.groups.store.run(move |store| {
            let Some(message) = receive(store, &id, sent, &message, expires)? else {
                return Ok(None);
            };
            let certificate = store
                .sender_certificates(std::slice::from_ref(&message))?
                .pop()
                .flatten();
            Ok::<_, CryptoError>(Some((message, certificate)))
        });
        match read.await {
            Ok(Some((message, certificate))) => return Ok(self.judge(sealed, message, certificate).await),
            Err(error) if self.groups.note_identity_change(&error).await => return Ok(Opened::Held),
            Err(error) if is_of_the_disk(&error) => return Err(error.into()),
            // From before this device came, or not for it.
            Ok(None) | Err(_) => {}
        }
        if !self.is_own(sealed) {
            return Ok(Opened::Unreadable);
        }
        // This device's own, back from the server before the send has returned.
        if sealed.author != self.groups.me.user_id {
            let is_ours = self.groups.in_flight.lock().contains_key(&sealed.ciphertext);
            return Ok(if is_ours {
                Opened::WrongAuthor
            } else {
                Opened::Unreadable
            });
        }
        let stored = Stored {
            id: sealed.id.clone(),
            sent_at_ms: sealed.sent_at_ms,
            expires_at_ms: sealed.expires_at_ms,
        };
        let sent = self.groups.keep_sent(&sealed.ciphertext, stored).await;
        Ok(sent.map_or(Opened::Unreadable, |sent| Opened::Read {
            payload: sent.into(),
            certificate: None,
        }))
    }

    /// Reading this one before those that came earlier would lose them, so they are read first.
    async fn prepare_to_read(&mut self, sealed: &Sealed) -> Result<()> {
        let channel = sealed.channel.as_str();
        match self.generation(channel).await {
            Ok(_) => {}
            // Without the server the store may still have it.
            Err(GroupError::Api(error)) => {
                log::debug!("groups: the generation of {channel} is not known: {error}");
                return Ok(());
            }
            Err(error) => return Err(error),
        }
        self.follow_to(channel, &sealed.ciphertext).await;
        let group = self.group(channel).await?;
        let epoch = self.groups.in_group(&group, |store, group| {
            store.has_group(group)?.then(|| store.epoch(group)).transpose()
        });
        let Some(epoch) = epoch.await? else {
            return Ok(());
        };
        let is_behind = (epoch as i64) < sealed.epoch;
        if !is_behind && self.groups.heard.lock().channels.contains_key(channel) {
            return Ok(());
        }
        match self.catch_up(channel, true, None).await {
            Ok(_) => Ok(()),
            Err(GroupError::Api(error)) if is_behind || is_passing(&error) => Err(error.into()),
            Err(GroupError::Api(error)) => {
                // Kept out of the group: there is no more to read here, and what there was is in the store.
                log::warn!("groups: could not read up on {channel}: {error}");
                self.groups.heard.lock().channels.insert(channel.to_owned(), i64::MAX);
                Ok(())
            }
            // Out of the group for a commit that was refused. The message may still be in the store.
            Err(error) => match self.is_in(channel).await? {
                true => Err(error),
                false => Ok(()),
            },
        }
    }

    /// A message from a newer generation than this device knows: it missed the change. The server is asked where the
    /// channel is, as a message is not taken at its word, and the group is joined there.
    async fn follow_to(&mut self, channel: &str, message: &[u8]) {
        let known = self.state.generations.get(channel).copied();
        let sent = super::id::generation_of(channel, message).filter(|_| self.groups.has_generations);
        let Some((known, sent)) = known.zip(sent).filter(|(known, sent)| sent > known) else {
            return;
        };
        let followed = async {
            if self.look_for_a_newer_one(channel).await? > known {
                self.ensure_joined(channel, Joining::default()).await?;
            }
            Ok::<_, GroupError>(())
        };
        if let Err(error) = followed.await {
            log::warn!("groups: could not follow {channel} to generation {sent}: {error}");
        }
    }

    /// Whether a message that was read may be shown.
    async fn judge(&mut self, sealed: &Sealed, message: CachedMessage, certificate: Option<Vec<u8>>) -> Opened {
        // Exactly: identity keys are pinned for the exact id.
        if message.sender_user_id != sealed.author {
            return Opened::WrongAuthor;
        }
        let Some(payload) = Payload::decode(&message.payload) else {
            return Opened::Unreadable;
        };
        let sender = Sender {
            device_id: &message.sender_device_id,
            certificate: certificate.as_deref(),
        };
        if is_unproven(&payload, &sealed.channel, &sender, sealed.device.as_deref()) {
            return Opened::Unproven;
        }
        self.learn_profile_key(&message.sender_user_id, &payload).await;
        Opened::Read {
            payload: payload.into(),
            certificate,
        }
    }

    /// Keeps the key to a member's profile, from a message that the encryption proves is theirs.
    async fn learn_profile_key(&mut self, user_id: &str, payload: &Payload) {
        let Some(key) = &payload.profile_key else {
            return;
        };
        if user_id == self.groups.me.user_id
            || !matches!(payload.kind, PayloadKind::Text | PayloadKind::Files)
            || self.state.profile_keys.get(user_id) == Some(key)
        {
            return;
        }
        let (user, learned) = (user_id.to_owned(), key.clone());
        match self
            .groups
            .store
            .run(move |store| store.remember_profile_key(&user, &learned))
            .await
        {
            Ok(is_new) => {
                self.state.profile_keys.insert(user_id.to_owned(), key.clone());
                if is_new {
                    self.groups.tell(GroupEvent::ProfileKey(user_id.to_owned()));
                }
            }
            Err(error) => log::warn!("groups: the profile key of {user_id} is of no use: {error}"),
        }
    }

    /// Counts a message this device sent, and gives it new keys in the channel when it is time.
    async fn count_sent(&mut self, channel: &str) -> Result<()> {
        let key = format!("rotation.{channel}");
        let counted = key.clone();
        let is_due = self.groups.store.run(move |store| {
            let before = store.store().get_meta(&counted)?;
            let before = before.and_then(|bytes| serde_json::from_slice(&bytes).ok());
            let (now, is_due) = Rotation::count(before, now_ms());
            store.store().put_meta(&counted, &serde_json::to_vec(&now)?)?;
            Ok::<_, CryptoError>(is_due)
        });
        if !is_due.await? {
            return Ok(());
        }
        self.rotate(channel).await?;
        let renewed = serde_json::to_vec(&Rotation::new(now_ms())).map_err(CryptoError::from)?;
        self.groups
            .store
            .run(move |store| store.store().put_meta(&key, &renewed))
            .await?;
        Ok(())
    }

    pub(super) async fn forget(&mut self, channel: &str, mut deleted: Vec<(String, Option<i64>)>) -> Result<()> {
        deleted.retain(|(id, _)| !self.state.forgotten.contains(id));
        if deleted.is_empty() {
            return Ok(());
        }
        let generation = self.generation(channel).await?;
        let mut groups = Vec::new();
        for old in kept_generations(generation) {
            groups.push(group_id(channel, old)?);
        }
        let ids: Vec<_> = deleted.iter().map(|(id, _)| id.clone()).collect();
        let forgotten = self.groups.store.run(move |store| {
            let messages: HashMap<_, _> = deleted.iter().filter_map(|(id, sent)| Some((id, (*sent)?))).collect();
            for group in &groups {
                let changes = changes_to(store, group, &messages)?;
                for id in deleted.iter().map(|(id, _)| id).chain(&changes) {
                    store.store().delete_message(group, id)?;
                }
            }
            Ok::<_, CryptoError>(())
        });
        forgotten.await?;
        self.state.forgotten.extend(ids);
        Ok(())
    }
}

/// The changes to any of `messages`, by id, each sent when it says. The core cannot tell what a message holds, so this
/// reads back through all that was sent since.
fn changes_to(
    store: &Session,
    group: &[u8],
    messages: &HashMap<&String, i64>,
) -> std::result::Result<Vec<String>, CryptoError> {
    const AT_ONCE: u32 = 200;

    let mut found = Vec::new();
    let Some(oldest) = messages.values().min() else {
        return Ok(found);
    };
    let mut before = None;
    for _ in 0..PAGES {
        let page = store.store().messages(group, before, AT_ONCE)?;
        for message in &page {
            if let Some(payload) = Payload::decode(&message.payload)
                && matches!(payload.kind, PayloadKind::Edit | PayloadKind::Reaction)
                && payload.target.is_some_and(|target| messages.contains_key(&target))
            {
                found.push(message.message_id.clone());
            }
        }
        match page.last() {
            Some(last) if last.sent_at_unix_ms >= *oldest => before = Some(last.sent_at_unix_ms),
            _ => break,
        }
    }
    Ok(found)
}
