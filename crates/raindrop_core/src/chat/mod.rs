//! One channel's conversation: what it shows, and everything the person does in it.

mod conversation;
mod message;
mod pins;
mod search;
#[cfg(test)]
mod tests;
mod timeline;
mod typing;
mod updates;

pub use message::{Attachment, Body, Draft, Message, Pending, PendingFile, Reaction, StoredFile};
pub use pins::{Pin, Pins};
pub use search::{MATCH_END, MATCH_START, Search, SearchHit};
pub use timeline::Timeline;
pub use typing::typing_text;
pub use updates::{Update, UpdateKind};

use std::sync::Arc;

use futures_util::future::{BoxFuture, FutureExt};
use raindrop_crypto::root::RootSecret;
use raindrop_proto::v1::{
    AttestedAttachment, AttestedFiles, DeleteMessageRequest, DeleteMessageUpdateRequest, NotifyTypingRequest,
    ReportMessageRequest, RevealedFile,
};
use tokio::sync::watch;
use uuid::Uuid;

use self::{conversation::Conversation, updates::UpdateLog};
use crate::{
    error::ApiError,
    files::{FileError, Files},
    messages::{
        groups::{ChannelGroups, GroupError},
        mentions::Mention,
        payload::{Payload, PayloadKind},
    },
    net::EventStream,
    servers::{ServerSession, Shared, capabilities, device::DeviceState, followed::Reading},
    settings::Settings,
    tasks::Tasks,
    time::now_ms,
};

#[derive(Debug, thiserror::Error)]
pub enum ChatError {
    #[error(transparent)]
    Group(#[from] GroupError),
    #[error("{}", .0.explain())]
    File(#[from] FileError),
    #[error(transparent)]
    Api(#[from] ApiError),
}

type Result<T> = std::result::Result<T, ChatError>;

/// What a conversation is part of: one server with a session open.
pub(crate) struct Place {
    pub shared: Arc<Shared>,
    pub session: Arc<ServerSession>,
    pub groups: watch::Receiver<Option<Arc<ChannelGroups>>>,
    pub device: watch::Receiver<Option<DeviceState>>,
    pub files: Arc<Files>,
    /// For what is finished even when the conversation is closed.
    pub tasks: Arc<Tasks>,
}

impl Place {
    fn me(&self) -> &str {
        &self.session.user.user_id
    }

    fn groups(&self) -> Option<Arc<ChannelGroups>> {
        self.groups.borrow().clone()
    }

    /// The groups once this device is set up. `None` on a server without encryption, and when the device cannot be.
    async fn wait_for_groups(&self) -> Option<Arc<ChannelGroups>> {
        if !self.session.offers(capabilities::DELIVERY) {
            return None;
        }
        let (mut groups, mut device) = (self.groups.clone(), self.device.clone());
        loop {
            if let Some(groups) = &*groups.borrow_and_update() {
                return Some(groups.clone());
            }
            let is_refused =
                matches!(&*device.borrow_and_update(), Some(state) if !matches!(state, DeviceState::Ready(_)));
            if is_refused {
                return None;
            }
            tokio::select! {
                Ok(()) = groups.changed() => {}
                Ok(()) = device.changed() => {}
                else => return None,
            }
        }
    }

    /// The key that others open the person's profile with, which goes along with each message.
    fn profile_key(&self) -> Option<Vec<u8>> {
        if !self.session.offers(capabilities::PROFILES) {
            return None;
        }
        let identity = self.shared.identity.current()?;
        let root = RootSecret::from_bytes(identity.root.as_slice());
        match root.and_then(|root| root.profile_key(&self.session.server_key)) {
            Ok(key) => Some(key.to_vec()),
            Err(error) => {
                log::warn!("chat: no profile key to send: {error}");
                None
            }
        }
    }
}

/// A channel's conversation for as long as it is on a screen. What was begun is finished when it no longer is.
pub struct Chat {
    conversation: Arc<Conversation>,
    pins: Option<Pins>,
    telling: typing::Telling,
    settings: Settings,
    _tasks: Tasks,
}

impl Chat {
    /// Must be called within a Tokio runtime.
    pub(crate) fn open(place: Place, channel: &str, events: &EventStream) -> Self {
        let tasks = Tasks::default();
        let session = &place.session;
        let pins = session
            .offers(capabilities::PINS)
            .then(|| Pins::start(session.api.clone(), channel, events.updates(None), &tasks));
        let settings = place.shared.settings.clone();
        let conversation = Arc::new(Conversation::new(place, channel));
        tasks.spawn(
            conversation
                .clone()
                .follow(events.updates(Some(conversation::POLL)), events.updates(None)),
        );
        tasks.spawn(conversation.clone().forget_on_time());
        Self {
            conversation,
            pins,
            telling: typing::Telling::default(),
            settings,
            _tasks: tasks,
        }
    }

    pub fn timeline(&self) -> watch::Receiver<Reading<Arc<Timeline>>> {
        self.conversation.shown.subscribe()
    }

    /// Those who are writing here, by id.
    pub fn writers(&self) -> watch::Receiver<Vec<String>> {
        self.conversation.writers.subscribe()
    }

    /// `None` on a server without pins.
    pub fn pins(&self) -> Option<&Pins> {
        self.pins.as_ref()
    }

    /// Whether messages can be edited and reacted to.
    pub fn takes_updates(&self) -> bool {
        self.takes_replies() && self.conversation.place.session.offers(capabilities::MESSAGE_UPDATES)
    }

    /// Whether messages can be replied to: what a reply is to is written inside the encryption.
    pub fn takes_replies(&self) -> bool {
        self.conversation.place.groups().is_some()
    }

    /// Whether a report can show the administrators a message's files too.
    pub fn can_reveal_files(&self) -> bool {
        self.conversation.place.session.offers(capabilities::REPORTED_FILES)
    }

    /// Reads everything again, after it could not be read, or to get back to the present from far away.
    pub fn start_over(&self) {
        self.conversation.start_over();
    }

    /// Reads again, from what this device has, what could not be read before: another device of the person's has handed
    /// messages over.
    pub fn look_again(&self) {
        self.conversation.look_again.notify_one();
    }

    pub async fn load_older(&self) -> Result<()> {
        self.conversation.load_older().await
    }

    pub async fn load_newer(&self) -> Result<()> {
        self.conversation.load_newer().await
    }

    /// Makes sure that the message with `id` is here, wherever in the channel it is. `false` when it cannot be found.
    pub async fn find(&self, id: &str) -> bool {
        self.conversation.find(id).await
    }

    /// Reads messages that are not in the timeline, such as pinned ones.
    pub async fn read(&self, messages: Vec<raindrop_proto::v1::ChannelMessage>) -> Result<Vec<Message>> {
        self.conversation.read(messages).await
    }

    /// The person is writing here, which others are told if they let them.
    pub fn typed(&self) {
        let place = &self.conversation.place;
        if !place.session.offers(capabilities::TYPING) || !self.settings.sends_typing() || !self.telling.is_due() {
            return;
        }
        let (api, channel_id) = (place.session.api.clone(), self.conversation.channel.clone());
        place.tasks.spawn(async move {
            // Nobody misses it.
            let _ = api.notify_typing(NotifyTypingRequest { channel_id }).await;
        });
    }

    /// Shows the message as soon as there is something to show it in, and sends it. One that does not get there stays,
    /// marked as failed. Fails at once, with nothing sent, when the conversation could not be read.
    pub async fn send(&self, draft: Draft) -> Result<()> {
        self.settled().await?;
        self.telling.start_over();
        let pending = Pending {
            id: new_id(),
            written_at_ms: now_ms(),
            text: draft.text,
            mentions: draft.mentions,
            reply_to: draft.reply_to.filter(|_| self.takes_replies()),
            files: draft
                .files
                .into_iter()
                .map(|file| PendingFile {
                    file,
                    progress: None,
                    sent: None,
                })
                .collect(),
            has_failed: false,
        };
        let id = pending.id.clone();
        self.conversation
            .change(|timeline, _| timeline.pending.push(Arc::new(pending)));
        self.deliver(id).await
    }

    /// Waits until the messages are here.
    pub async fn settled(&self) -> Result<()> {
        let mut timeline = self.timeline();
        let settled = timeline
            .wait_for(|timeline| !matches!(timeline, Reading::Loading))
            .await;
        match settled.as_deref() {
            Ok(Reading::Failed(error)) => Err(error.clone().into()),
            Ok(_) => Ok(()),
            Err(_) => Err(ApiError::session_ended().into()),
        }
    }

    /// Sends a message again that did not get there.
    pub async fn retry(&self, id: &str) -> Result<()> {
        let mut had_failed = false;
        self.conversation.change(|timeline, _| {
            timeline.change_pending(id, |pending| had_failed = std::mem::take(&mut pending.has_failed));
        });
        if !had_failed {
            return Ok(());
        }
        self.deliver(id.to_owned()).await
    }

    async fn deliver(&self, id: String) -> Result<()> {
        let conversation = self.conversation.clone();
        self.finish(async move { conversation.deliver(&id).await }).await
    }

    /// Lets go of a message that did not get there.
    pub fn discard(&self, id: &str) {
        let mut sent = Vec::new();
        self.conversation.change(|timeline, _| {
            if let Some(pending) = timeline.pending.iter().find(|pending| pending.id == id) {
                sent.extend(pending.files.iter().filter_map(|file| file.sent.clone()));
            }
            timeline.pending.retain(|pending| pending.id != id);
        });
        if !sent.is_empty() {
            let files = self.conversation.place.files.clone();
            let work = async move { files.cancel(&sent).await };
            self.conversation.place.tasks.spawn(work);
        }
    }

    /// Deletes a message for everybody.
    pub async fn delete(&self, id: &str) -> Result<()> {
        let request = DeleteMessageRequest { message_id: id.into() };
        let answer = self.conversation.place.session.api.delete_message(request).await?;
        let deleted = self.conversation.read_one(answer.message.unwrap_or_default()).await?;
        self.conversation.change(|timeline, _| timeline.merge([deleted]));
        Ok(())
    }

    /// Has a message of the person's say something else. It does at once, and goes back if the server does not take it.
    pub async fn edit(&self, message: &Message, text: &str, mentions: Vec<Mention>) -> Result<()> {
        if message.text() == Some(text) || (text.is_empty() && message.attachments.is_empty()) {
            return Ok(());
        }
        let mut payload = Payload::new(PayloadKind::Edit, text, new_id(), now_ms());
        payload.mentions = mentions;
        self.update(message, UpdateKind::Edit, payload).await
    }

    /// Adds the person's reaction to a message, or takes it back.
    pub async fn toggle_reaction(&self, message: &Message, emoji: &str) -> Result<()> {
        let Some(_reacting) = self.conversation.start_reacting(&message.id, emoji) else {
            return Ok(());
        };
        let me = self.conversation.place.me();
        let held = self.conversation.get(&message.id);
        let updates = held.as_deref().unwrap_or(message).updates.iter().flatten();
        let mine = updates
            .filter(|update| update.kind == UpdateKind::Reaction && update.author == me && update.body() == emoji);
        let mine: Vec<_> = mine.cloned().collect();
        if mine.is_empty() {
            let payload = Payload::new(PayloadKind::Reaction, emoji, new_id(), now_ms());
            return self.update(message, UpdateKind::Reaction, payload).await;
        }
        self.take_back(&message.id, mine).await
    }

    async fn take_back(&self, message: &str, updates: Vec<Update>) -> Result<()> {
        let conversation = &self.conversation;
        let is_one = |id: &str| updates.iter().any(|update| update.id == id);
        conversation.change_updates(message, |held, _| {
            held.into_iter().filter(|held| !is_one(&held.id)).collect()
        });
        for update in &updates {
            let request = DeleteMessageUpdateRequest {
                update_id: update.id.clone(),
            };
            if let Err(error) = conversation.place.session.api.delete_message_update(request).await {
                conversation.change_updates(message, |held, log| log.merge(held, updates.clone()));
                return Err(error.into());
            }
            conversation.log.lock().remove(&update.id);
            if let Some(groups) = conversation.place.groups() {
                groups.forget(&conversation.channel, vec![(update.id.clone(), None)]);
            }
        }
        Ok(())
    }

    async fn update(&self, message: &Message, kind: UpdateKind, mut payload: Payload) -> Result<()> {
        payload.target = Some(message.id.clone());
        let conversation = self.conversation.clone();
        let message = message.id.clone();
        self.finish(async move { conversation.send_update(message, kind, payload).await })
            .await
    }

    /// Shows a message to the server's administrators, with its author's signature, and with the keys of its files if
    /// `reveal_files`. What is reported is what it says now, or `edit`, one of its edits.
    pub async fn report(
        &self,
        message: &Message,
        edit: Option<&Update>,
        reason: Option<String>,
        reveal_files: bool,
    ) -> Result<()> {
        let (payload, certificate) = match (edit, &message.body) {
            (Some(edit), _) => (&edit.payload, &edit.certificate),
            (None, Body::Read { payload, certificate }) => (payload, certificate),
            _ => return Ok(()),
        };
        let Some(attestation) = payload.attestation.clone() else {
            return Ok(());
        };
        let attested = payload.attested_files().map(|(id, sha256)| AttestedAttachment {
            attachment_id: id.to_owned(),
            ciphertext_sha256: sha256.to_vec(),
        });
        let attested: Vec<_> = attested.collect();
        let mut revealed: Vec<RevealedFile> = Vec::new();
        for file in message.attachments.iter().filter(|_| reveal_files) {
            let file = &file.file;
            let thumbnail = file.thumbnail.as_ref().map(|preview| (&preview.id, &preview.key));
            for (id, key) in [Some((&file.id, &file.key)), thumbnail].into_iter().flatten() {
                if revealed.iter().all(|file| file.attachment_id != *id) {
                    revealed.push(RevealedFile {
                        attachment_id: id.clone(),
                        key: key.to_vec(),
                    });
                }
            }
        }
        let request = ReportMessageRequest {
            message_id: message.id.clone(),
            body: payload.body.clone(),
            client_message_id: payload.client_id.clone(),
            client_sent_at_unix_ms: payload.sent_at_ms,
            r#type: payload.kind.as_str().to_owned(),
            attestation,
            reason,
            attested_files: (!attested.is_empty()).then_some(AttestedFiles { attachments: attested }),
            update_id: edit.map(|edit| edit.id.clone()),
            revealed_files: revealed,
            sender_certificate: certificate.clone(),
        };
        self.conversation.place.session.api.report_message(request).await?;
        Ok(())
    }

    /// Does `work` to its end, even when the conversation is closed before that.
    fn finish(&self, work: impl Future<Output = Result<()>> + Send + 'static) -> BoxFuture<'_, Result<()>> {
        let work = work.boxed();
        async move {
            let done = self.conversation.place.tasks.finish(work).await;
            done.unwrap_or_else(|| Err(ApiError::session_ended().into()))
        }
        .boxed()
    }
}

fn new_id() -> String {
    format!("local-{}", Uuid::new_v4())
}
