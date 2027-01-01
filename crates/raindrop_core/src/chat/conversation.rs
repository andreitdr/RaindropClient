//! What a conversation holds, and keeping it current.

use std::{
    collections::{HashMap, HashSet},
    sync::Arc,
    time::Duration,
};

use parking_lot::Mutex;
use raindrop_proto::v1::{
    ChannelMessage, GetHistoryRequest, GetHistoryResponse, MessageUpdate, SendMessageRequest, server_event::Event,
};
use tokio::{
    sync::{Notify, broadcast::error::RecvError, watch},
    time::{sleep, sleep_until},
};

use super::{
    Body, ChatError, Message, Pending, Place, Result, Timeline, Update, UpdateKind, UpdateLog, typing::Writers,
};
use crate::{
    device_sync::Arrival,
    error::ApiError,
    messages::{
        groups::{ChannelGroups, Opened, Sealed},
        payload::{Payload, PayloadKind},
    },
    net::{Update as Heard, Updates},
    servers::{capabilities, followed::Reading},
    time::{now_ms, stamp_ms},
};

/// How often the newest messages are read while the event stream is down.
pub(super) const POLL: Duration = Duration::from_secs(3);
const PAGE: i32 = 50;
/// How many pages are read back one by one for a message before its surroundings are asked for.
const PAGES_BACK: usize = 3;

pub(super) struct Conversation {
    pub place: Place,
    pub channel: String,
    pub shown: watch::Sender<Reading<Arc<Timeline>>>,
    pub writers: watch::Sender<Vec<String>>,
    pub log: Mutex<UpdateLog>,
    again: Notify,
    /// Messages that are shown and could not be read, or not all that was done to them.
    unread: Mutex<HashMap<String, ChannelMessage>>,
    reacting: Mutex<HashSet<(String, String)>>,
}

/// Ends with the toggling of one reaction.
pub(super) struct Reacting<'a> {
    of: &'a Mutex<HashSet<(String, String)>>,
    what: (String, String),
}

impl Drop for Reacting<'_> {
    fn drop(&mut self) {
        self.of.lock().remove(&self.what);
    }
}

impl Conversation {
    pub fn new(place: Place, channel: &str) -> Self {
        Self {
            place,
            channel: channel.to_owned(),
            shown: watch::Sender::new(Reading::Loading),
            writers: watch::Sender::default(),
            log: Mutex::default(),
            again: Notify::new(),
            unread: Mutex::default(),
            reacting: Mutex::default(),
        }
    }

    /// Changes what is shown, if anything is.
    pub fn change(&self, change: impl FnOnce(&mut Timeline, &UpdateLog)) {
        self.shown.send_if_modified(|shown| {
            let Reading::Ready(timeline) = shown else {
                return false;
            };
            let before = timeline.clone();
            let timeline = Arc::make_mut(timeline);
            change(timeline, &self.log.lock());
            timeline.forget_expired(now_ms());
            *timeline != *before
        });
    }

    pub fn change_updates(&self, message: &str, change: impl FnOnce(Vec<Update>, &UpdateLog) -> Vec<Update>) {
        self.change(|timeline, log| {
            timeline.change_message(message, |message| {
                message.updates = Some(change(message.updates.take().unwrap_or_default(), log));
            });
        });
    }

    pub fn get(&self, id: &str) -> Option<Arc<Message>> {
        self.shown.borrow().ready()?.get(id).cloned()
    }

    fn is_detached(&self) -> bool {
        self.shown
            .borrow()
            .ready()
            .is_some_and(|timeline| timeline.is_detached())
    }

    /// `None` while another toggling of this reaction is on its way: two at once would undo each other.
    pub fn start_reacting(&self, message: &str, emoji: &str) -> Option<Reacting<'_>> {
        let what = (message.to_owned(), emoji.to_owned());
        let is_new = self.reacting.lock().insert(what.clone());
        is_new.then_some(Reacting {
            of: &self.reacting,
            what,
        })
    }

    pub fn start_over(&self) {
        self.shown.send_replace(Reading::Loading);
        self.again.notify_one();
    }

    /// Reads the newest messages, and then everything that happens in the channel as it does.
    pub async fn follow(self: Arc<Self>, mut updates: Updates, for_writers: Updates) {
        let mut groups = self.place.groups.clone();
        let mut writing = std::pin::pin!(self.follow_writers(for_writers));
        let mut identities = None;
        let mut arrivals = self.place.shared.sync.arrivals();
        loop {
            let had_groups = groups.borrow_and_update().is_some();
            let ready = async {
                self.load().await;
                self.place.groups().map(|groups| groups.identity_changes())
            };
            tokio::select! {
                changes = ready => identities = identities.or(changes),
                () = &mut writing => return,
            }
            loop {
                let accepted = async {
                    match &mut identities {
                        Some(changes) => changes.changed().await.is_ok(),
                        None => std::future::pending().await,
                    }
                };
                tokio::select! {
                    () = &mut writing => return,
                    () = self.again.notified() => break,
                    arrival = arrivals.recv() => {
                        let is_here = |arrival: Arrival| {
                            let channels = arrival.channels.get(&self.place.session.server.id);
                            channels.is_some_and(|channels| channels.contains(&self.channel))
                        };
                        // One that was missed may have been for here.
                        if arrival.map_or_else(|error| matches!(error, RecvError::Lagged(_)), is_here) {
                            self.read_unread().await;
                        }
                    }
                    true = accepted => self.read_unread().await,
                    // This device was only now set up.
                    Ok(()) = groups.changed(), if !had_groups => break,
                    update = updates.next() => match update {
                        Some(Heard::Event(event)) => self.hear(&event).await,
                        Some(Heard::Resync) => self.load().await,
                        None => return,
                    },
                }
            }
        }
    }

    async fn follow_writers(&self, mut updates: Updates) {
        let mut writers = Writers::default();
        loop {
            let next = writers.next_change();
            let over = async {
                match next {
                    Some(at) => sleep_until(at).await,
                    None => std::future::pending().await,
                }
            };
            tokio::select! {
                () = over => {}
                update = updates.next() => match update {
                    Some(Heard::Event(event)) => match &*event {
                        Event::Typing(typing) if typing.channel_id == self.channel && typing.user_id != self.place.me() => {
                            writers.heard(&typing.user_id);
                        }
                        Event::MessageCreated(message) if message.channel_id == self.channel => {
                            writers.stopped(&message.author_id);
                        }
                        _ => continue,
                    },
                    Some(Heard::Resync) => {}
                    None => return,
                },
            }
            let ids = writers.ids();
            self.writers.send_if_modified(|shown| {
                let is_new = *shown != ids;
                *shown = ids;
                is_new
            });
        }
    }

    /// Takes messages away as they disappear. Nobody says so when one does: it goes by this device's clock.
    pub async fn forget_on_time(self: Arc<Self>) {
        let mut shown = self.shown.subscribe();
        loop {
            let next = shown
                .borrow_and_update()
                .ready()
                .and_then(|timeline| timeline.next_expiry());
            let gone = async {
                match next {
                    Some(at) => sleep(Duration::from_millis((at - now_ms()).max(0) as u64 + 50)).await,
                    None => std::future::pending().await,
                }
            };
            tokio::select! {
                () = gone => self.change(|_, _| {}),
                Ok(()) = shown.changed() => {}
                else => return,
            }
        }
    }

    /// Reads the newest page, for the first time or because something may have happened unheard. A timeline that does
    /// not reach the present stays where it is.
    async fn load(&self) {
        if self.is_detached() {
            return;
        }
        let failed = match self.read_newest().await {
            Ok(()) => return,
            Err(error) => error,
        };
        log::warn!("chat: could not read {}: {failed}", self.channel);
        let failed = match failed {
            ChatError::Api(error) => error,
            other => ApiError::new("unreadable", other.to_string()),
        };
        self.shown.send_if_modified(|shown| {
            // What was read before is still the best there is.
            let is_worse = matches!(shown, Reading::Ready(_));
            if !is_worse {
                *shown = Reading::Failed(failed);
            }
            !is_worse
        });
    }

    async fn read_newest(&self) -> Result<()> {
        let groups = self.place.wait_for_groups().await;
        let since = self.log.lock().mark();
        let page = self.page(GetHistoryRequest::default()).await?;
        if let Some(groups) = groups
            && let Err(error) = groups.ensure_joined(&self.channel).await
        {
            // What was sent before can be read all the same.
            log::warn!("chat: could not join the group of {}: {error}", self.channel);
        }
        let messages = self.read(page.messages).await?;
        let log = self.log.lock();
        let messages = as_of(&log, since, messages);
        self.shown.send_if_modified(|shown| {
            let earlier = shown.ready().cloned();
            let mut timeline = earlier.as_deref().cloned().unwrap_or_default();
            if timeline.is_detached() {
                return false;
            }
            // More was missed than one page has: what is in between is read by going back from here.
            let is_apart = messages.iter().all(|message| timeline.get(&message.id).is_none());
            if is_apart && !messages.is_empty() && page.next_cursor.is_some() {
                timeline.messages.clear();
            }
            if timeline.messages.is_empty() {
                timeline.older = page.next_cursor;
            }
            for message in messages.iter().filter(|message| message.author == self.place.me()) {
                drop_echo(&mut timeline.pending, message);
            }
            timeline.merge(messages);
            timeline.forget_expired(now_ms());
            let is_new = earlier.as_deref() != Some(&timeline);
            *shown = Reading::Ready(Arc::new(timeline));
            is_new
        });
        Ok(())
    }

    async fn page(&self, request: GetHistoryRequest) -> Result<GetHistoryResponse> {
        let request = GetHistoryRequest {
            channel_id: self.channel.clone(),
            limit: Some(PAGE),
            ..request
        };
        Ok(self.place.session.api.get_history(request).await?)
    }

    pub async fn load_older(&self) -> Result<()> {
        let mut from = None;
        self.change(|timeline, _| {
            if !timeline.is_loading_older && timeline.older.is_some() {
                from.clone_from(&timeline.older);
                timeline.is_loading_older = true;
            }
        });
        if from.is_none() {
            return Ok(());
        }
        let _loading = OnDrop(|| self.change(|timeline, _| timeline.is_loading_older = false));
        let since = self.log.lock().mark();
        let request = GetHistoryRequest {
            before: from.clone(),
            ..Default::default()
        };
        let page = self.page(request).await?;
        let messages = self.read(page.messages).await?;
        self.change(|timeline, log| {
            // Unless it is somewhere else by now.
            if timeline.older == from {
                timeline.merge(as_of(log, since, messages));
                timeline.older = page.next_cursor;
            }
        });
        Ok(())
    }

    pub async fn load_newer(&self) -> Result<()> {
        let mut from = None;
        self.change(|timeline, _| {
            if !timeline.is_loading_newer && timeline.newer.is_some() {
                from.clone_from(&timeline.newer);
                timeline.is_loading_newer = true;
            }
        });
        if from.is_none() {
            return Ok(());
        }
        let _loading = OnDrop(|| self.change(|timeline, _| timeline.is_loading_newer = false));
        let since = self.log.lock().mark();
        let request = GetHistoryRequest {
            after: from.clone(),
            ..Default::default()
        };
        let page = self.page(request).await?;
        let messages = self.read(page.messages).await?;
        let is_present = page.newer_cursor.is_none();
        self.change(|timeline, log| {
            if timeline.newer == from {
                timeline.merge(as_of(log, since, messages));
                timeline.newer = page.newer_cursor;
            }
        });
        if is_present {
            // What was sent since the page was asked for was not kept while this was apart from the present.
            self.load().await;
        }
        Ok(())
    }

    pub async fn find(&self, id: &str) -> bool {
        let is_here = || self.get(id).is_some();
        // A conversation that was only just opened.
        let mut shown = self.shown.subscribe();
        let is_there = shown.wait_for(|shown| !matches!(shown, Reading::Loading)).await;
        if is_there.is_ok_and(|shown| shown.ready().is_none()) {
            return false;
        }
        for _ in 0..PAGES_BACK {
            let has_older = self.shown.borrow().ready().is_some_and(|timeline| timeline.has_older());
            if is_here() || !has_older || self.load_older().await.is_err() {
                break;
            }
        }
        if is_here() {
            return true;
        }
        if !self.place.session.offers(capabilities::HISTORY_AROUND) {
            return false;
        }
        match self.go_to(id).await {
            Ok(()) => is_here(),
            Err(error) => {
                log::warn!("chat: could not go to a message: {error}");
                false
            }
        }
    }

    /// Shows what is around the message with `id`, in place of what was shown.
    async fn go_to(&self, id: &str) -> Result<()> {
        let since = self.log.lock().mark();
        let request = GetHistoryRequest {
            around_message_id: Some(id.to_owned()),
            ..Default::default()
        };
        let page = self.page(request).await?;
        let messages = self.read(page.messages).await?;
        self.change(|timeline, log| {
            let mut there = Timeline {
                pending: std::mem::take(&mut timeline.pending),
                older: page.next_cursor,
                newer: page.newer_cursor,
                ..Default::default()
            };
            there.merge(as_of(log, since, messages));
            *timeline = there;
        });
        Ok(())
    }

    async fn hear(&self, event: &Event) {
        let heard = match event {
            Event::MessageCreated(message) | Event::MessageDeleted(message) if message.channel_id == self.channel => {
                self.hear_message(message).await
            }
            Event::MessageUpdated(update) if update.channel_id == self.channel => self.hear_update(update).await,
            Event::MessageUpdateRemoved(removed) if removed.channel_id == self.channel => {
                self.log.lock().remove(&removed.update_id);
                self.change_updates(&removed.message_id, |held, log| log.merge(held, []));
                Ok(())
            }
            _ => Ok(()),
        };
        if let Err(error) = heard {
            log::warn!("chat: could not read what arrived in {}: {error}", self.channel);
        }
    }

    async fn hear_message(&self, message: &ChannelMessage) -> Result<()> {
        let mut message = self.read_one(message.clone()).await?;
        message.updates = None;
        let me = self.place.me();
        self.change(|timeline, _| {
            if message.author == me {
                drop_echo(&mut timeline.pending, &message);
            }
            // What is shown does not reach the present, so there would be a hole before it.
            if !timeline.is_detached() || timeline.get(&message.id).is_some() {
                timeline.merge([message]);
            }
        });
        Ok(())
    }

    async fn hear_update(&self, update: &MessageUpdate) -> Result<()> {
        let opened = match self.place.groups() {
            Some(groups) => groups.open(vec![Sealed::update(update)]).await?.pop(),
            None => None,
        };
        let Some(update) = opened.and_then(|opened| open_update(update, opened)) else {
            return Ok(());
        };
        self.log.lock().add(update.clone());
        let message = update.message.clone();
        self.change_updates(&message, |held, log| log.merge(held, [update]));
        Ok(())
    }

    pub async fn read_one(&self, message: ChannelMessage) -> Result<Message> {
        let mut read = self.read(vec![message]).await?;
        Ok(read.remove(0))
    }

    /// Reads messages with what was done to them, in the order given, which must be that in which they were sent.
    pub async fn read(&self, messages: Vec<ChannelMessage>) -> Result<Vec<Message>> {
        let groups = self.place.groups();
        let mut sealed = Vec::new();
        for message in &messages {
            sealed.extend(message.updates.iter().map(Sealed::update));
            sealed.extend(Sealed::message(message));
        }
        let mut opened = match &groups {
            Some(groups) => {
                let deleted = messages
                    .iter()
                    .filter(|message| message.deleted && message.epoch.is_some());
                let deleted: Vec<_> = deleted
                    .map(|message| (message.message_id.clone(), Some(stamp_ms(message.sent_at.as_ref()))))
                    .collect();
                if !deleted.is_empty() {
                    groups.forget(&self.channel, deleted);
                }
                groups.open(sealed).await?
            }
            None => vec![Opened::Unreadable; sealed.len()],
        }
        .into_iter();

        let mut read = Vec::with_capacity(messages.len());
        let mut unread = self.unread.lock();
        for message in messages {
            let mut is_all_read = true;
            let mut updates = Vec::new();
            for update in &message.updates {
                match opened.next().and_then(|opened| open_update(update, opened)) {
                    Some(update) => updates.push(update),
                    None => is_all_read = false,
                }
            }
            let was_sealed = Sealed::message(&message).is_some();
            let mut shown = Message::new(&message, was_sealed.then(|| opened.next()).flatten());
            shown.updates = Some(updates);
            if (is_all_read && !can_become_readable(&shown.body)) || shown.is_deleted() {
                unread.remove(&message.message_id);
            } else {
                unread.insert(message.message_id.clone(), message);
            }
            read.push(shown);
        }
        Ok(read)
    }

    /// Reads again what is shown and could not be read, without asking the server, so that nothing else moves.
    async fn read_unread(&self) {
        if matches!(&*self.shown.borrow(), Reading::Failed(_)) {
            self.start_over();
            return;
        }
        let mut again: Vec<_> = {
            let shown = self.shown.borrow();
            let Some(timeline) = shown.ready() else {
                return;
            };
            let mut unread = self.unread.lock();
            unread.retain(|id, _| timeline.get(id).is_some());
            unread.values().cloned().collect()
        };
        if again.is_empty() {
            // Something may have been handed over that the server no longer has.
            self.load().await;
            return;
        }
        again.sort_by_key(|message| stamp_ms(message.sent_at.as_ref()));
        let since = self.log.lock().mark();
        let read = match self.read(again).await {
            Ok(read) => read,
            Err(error) => {
                log::warn!("chat: could not look at the unread messages again: {error}");
                return;
            }
        };
        self.change(|timeline, log| {
            for message in as_of(log, since, read) {
                timeline.change_message(&message.id.clone(), |held| {
                    if held.is_deleted() {
                        return;
                    }
                    let known = held.updates.take().unwrap_or_default();
                    held.updates = Some(log.merge(known, message.updates.unwrap_or_default()));
                    if can_become_readable(&held.body) {
                        (held.body, held.attachments) = (message.body, message.attachments);
                    }
                });
            }
        });
    }

    /// Sends the pending message with `id`: first its files, then what it says.
    pub async fn deliver(&self, id: &str) -> Result<()> {
        match self.try_to_deliver(id).await {
            Ok(message) => {
                self.change(|timeline, _| {
                    timeline.pending.retain(|pending| pending.id != id);
                    if !timeline.is_detached() {
                        timeline.merge([message]);
                    }
                });
                Ok(())
            }
            Err(error) => {
                self.change(|timeline, _| timeline.change_pending(id, |pending| pending.has_failed = true));
                Err(error)
            }
        }
    }

    fn pending(&self, id: &str) -> Option<Arc<Pending>> {
        let shown = self.shown.borrow();
        shown.ready()?.pending.iter().find(|pending| pending.id == id).cloned()
    }

    async fn try_to_deliver(&self, id: &str) -> Result<Message> {
        let gone = || ApiError::new("discarded", "This message is no longer being sent.");
        let pending = self.pending(id).ok_or_else(gone)?;
        let api = &self.place.session.api;
        let Some(groups) = self.place.groups() else {
            if self.place.session.offers(capabilities::DELIVERY) || !pending.files.is_empty() {
                let why = "This device cannot encrypt messages here yet.";
                return Err(ApiError::new("not_set_up", why).into());
            }
            let request = SendMessageRequest {
                channel_id: self.channel.clone(),
                content: pending.text.clone(),
            };
            return self.read_sent(api.send_message(request).await?.message).await;
        };
        let mut files = Vec::with_capacity(pending.files.len());
        for (at, file) in pending.files.iter().enumerate() {
            files.push(match &file.sent {
                Some(sent) => sent.clone(),
                None => self.send_file(id, at, &file.file).await?,
            });
        }
        let kind = if files.is_empty() {
            PayloadKind::Text
        } else {
            PayloadKind::Files
        };
        let mut payload = Payload::new(kind, &pending.text, &pending.id, now_ms());
        payload.files = files;
        payload.target.clone_from(&pending.reply_to);
        payload.mentions.clone_from(&pending.mentions);
        payload.profile_key = self.place.profile_key();
        let payload = groups.attest(&self.channel, payload).await?;
        let sent = groups.send_message(&self.channel, &payload).await?;
        self.read_sent(Some(sent)).await
    }

    async fn read_sent(&self, message: Option<ChannelMessage>) -> Result<Message> {
        let mut message = self.read_one(message.unwrap_or_default()).await?;
        // Somebody may have been quicker to react to it than this.
        message.updates = None;
        Ok(message)
    }

    async fn send_file(
        &self,
        id: &str,
        at: usize,
        file: &crate::files::OutgoingFile,
    ) -> Result<crate::messages::payload::FileDescriptor> {
        let shown = Mutex::new(-1.0);
        let progress = |done: f32| {
            let mut shown = shown.lock();
            if done - *shown < 0.01 && done < 1.0 {
                return;
            }
            *shown = done;
            self.change(|timeline, _| {
                timeline.change_pending(id, |pending| pending.files[at].progress = Some(done));
            });
        };
        let sent = self.place.files.send(&self.channel, file, &progress).await?;
        self.change(|timeline, _| {
            timeline.change_pending(id, |pending| pending.files[at].sent = Some(sent.clone()));
        });
        Ok(sent)
    }

    /// Shows an edit or a reaction at once, and takes it away again if the server does not take it.
    pub async fn send_update(&self, message: String, kind: UpdateKind, payload: Payload) -> Result<()> {
        let Some(groups) = self.place.groups() else {
            return Ok(());
        };
        // After those that are there, whatever this device's clock says.
        let held = self
            .get(&message)
            .and_then(|held| held.updates.as_ref()?.last().map(|last| last.sent_at_ms));
        let local = Update {
            id: payload.client_id.clone(),
            message: message.clone(),
            author: self.place.me().to_owned(),
            sent_at_ms: held.map_or(now_ms(), |last| now_ms().max(last + 1)),
            kind,
            payload: Box::new(payload.clone()),
            certificate: None,
        };
        self.log.lock().add(local.clone());
        self.change_updates(&message, |held, log| log.merge(held, [local]));
        let sent = self.post_update(&groups, &message, kind, payload.clone()).await;
        let update = sent.map(|(sent, payload)| Update::open(&sent, Box::new(payload), None));
        {
            let mut log = self.log.lock();
            log.remove(&payload.client_id);
            if let Ok(Some(update)) = &update {
                log.add(update.clone());
            }
        }
        let known = update.as_ref().ok().cloned().flatten();
        self.change_updates(&message, |held, log| log.merge(held, known));
        update.map(drop)
    }

    async fn post_update(
        &self,
        groups: &ChannelGroups,
        message: &str,
        kind: UpdateKind,
        payload: Payload,
    ) -> Result<(MessageUpdate, Payload)> {
        let payload = match kind {
            UpdateKind::Edit => groups.attest(&self.channel, payload).await?,
            UpdateKind::Reaction => payload,
        };
        let sent = groups.send_update(&self.channel, message, &payload).await?;
        Ok((sent, payload))
    }
}

/// Whether what cannot be read now may be once keys or an answer arrive.
fn can_become_readable(body: &Body) -> bool {
    matches!(body, Body::Unreadable | Body::Held)
}

fn open_update(update: &MessageUpdate, opened: Opened) -> Option<Update> {
    match opened {
        Opened::Read { payload, certificate } => Update::open(update, payload, certificate),
        _ => None,
    }
}

/// Messages from a page that was asked for at `since`, with what was done to them after.
fn as_of(log: &UpdateLog, since: u64, messages: Vec<Message>) -> Vec<Message> {
    let current = |mut message: Message| {
        message.updates = message.updates.map(|updates| log.onto(&message.id, updates, since));
        message
    };
    messages.into_iter().map(current).collect()
}

/// The server sends the person's own message back too, sometimes before it answers the sending of it.
fn drop_echo(pending: &mut Vec<Arc<Pending>>, message: &Message) {
    let client_id = match &message.body {
        Body::Read { payload, .. } => Some(payload.client_id.as_str()),
        _ => None,
    };
    let by_id = pending
        .iter()
        .position(|pending| Some(pending.id.as_str()) == client_id);
    let by_text = || {
        let is_it = |pending: &Arc<Pending>| {
            matches!(&message.body, Body::Plain(text) if *text == pending.text)
                && !pending.has_failed
                && pending.files.is_empty()
        };
        pending.iter().position(is_it)
    };
    if let Some(at) = by_id.or_else(by_text) {
        pending.remove(at);
    }
}

struct OnDrop<F: Fn()>(F);

impl<F: Fn()> Drop for OnDrop<F> {
    fn drop(&mut self) {
        self.0();
    }
}
