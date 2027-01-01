//! What a server pushes: every change the person may see, over one long-lived stream that also says they are there.
//!
//! Events are notifications, not the truth: nothing is replayed. So whoever follows them reads what it shows again
//! after every `ready`, and [`Updates`] says when.

use std::{sync::Arc, time::Duration};

use raindrop_proto::v1::{
    ConnectRequest, Heartbeat, ReadyEvent, Resubscribe, SetPresence, connect_request::Frame,
    event_service_client::EventServiceClient, server_event::Event,
};
use tokio::{
    sync::{broadcast, mpsc, watch},
    task::AbortHandle,
    time::{Instant, MissedTickBehavior, interval, sleep, sleep_until},
};
use tokio_stream::wrappers::UnboundedReceiverStream;
use tonic::metadata::MetadataValue;

use super::Api;
use crate::{
    error::{ApiError, ApiResult},
    random,
};

/// Used when `ready` does not say how often.
const HEARTBEAT: Duration = Duration::from_secs(20);
const LONGEST_WAIT: Duration = Duration::from_secs(30);
/// What a follower may fall behind before it is told to read everything again.
const KEPT: usize = 1024;

/// The session behind the stream is gone, which trying again cannot fix.
const ENDINGS: [&str; 4] = [
    "session_ended",
    "invalid_session",
    "missing_token",
    "removed_from_server",
];

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum StreamStatus {
    /// Opening, or down with another try ahead.
    Down,
    /// Down like that, because what answers shows another certificate than the server's.
    OtherCertificate,
    /// From here on nothing is missed.
    Live,
    /// A new session is needed first.
    SessionEnded,
}

/// Keeps the stream to one server open, trying again whenever it drops, until this is dropped.
///
/// A hidden stream hears everything without making the person online: that is how the app follows a server it is not
/// showing.
pub struct EventStream {
    shared: Arc<Shared>,
    running: AbortHandle,
}

struct Shared {
    api: Api,
    /// Whether the server takes [`SetPresence`]. One that may not is asked again with a new stream.
    can_change_presence: bool,
    events: broadcast::Sender<Arc<Event>>,
    status: watch::Sender<StreamStatus>,
    visible: watch::Sender<bool>,
    resubscribe: watch::Sender<()>,
}

impl EventStream {
    /// Must be called within a Tokio runtime.
    pub fn start(api: Api, visible: bool, can_change_presence: bool) -> Self {
        let shared = Arc::new(Shared {
            api,
            can_change_presence,
            events: broadcast::Sender::new(KEPT),
            status: watch::Sender::new(StreamStatus::Down),
            visible: watch::Sender::new(visible),
            resubscribe: watch::Sender::new(()),
        });
        let running = tokio::spawn(shared.clone().run()).abort_handle();
        Self { shared, running }
    }

    /// Everything from here on, for one follower. While the stream is down it is told to read again every `poll`, if
    /// it gives one.
    pub fn updates(&self, poll: Option<Duration>) -> Updates {
        Updates {
            events: self.shared.events.subscribe(),
            status: self.shared.status.subscribe(),
            poll,
            next_poll: None,
        }
    }

    pub fn status(&self) -> watch::Receiver<StreamStatus> {
        self.shared.status.subscribe()
    }

    /// Whether this stream makes the person online.
    pub fn set_visible(&self, visible: bool) {
        self.shared
            .visible
            .send_if_modified(|now| std::mem::replace(now, visible) != visible);
    }

    /// Asks for a fresh `ready`, so that everything is read again: for when the app comes back to the front.
    pub fn resubscribe(&self) {
        self.shared.resubscribe.send_replace(());
    }
}

impl Drop for EventStream {
    fn drop(&mut self) {
        self.running.abort();
    }
}

impl Shared {
    async fn run(self: Arc<Self>) {
        let mut attempt = 0;
        loop {
            let Err(error) = self.connect(&mut attempt).await else {
                continue;
            };
            if ENDINGS.contains(&error.code.as_str()) {
                self.status.send_replace(StreamStatus::SessionEnded);
                return;
            }
            log::debug!("events: {} dropped: {error}", self.api.channel().host());
            self.status.send_replace(if error.is_certificate_mismatch() {
                StreamStatus::OtherCertificate
            } else {
                StreamStatus::Down
            });
            sleep(wait(attempt)).await;
            attempt += 1;
        }
    }

    /// One connection, for as long as it lasts. Ends well only to be opened again as what it is to be now.
    async fn connect(&self, attempt: &mut u32) -> ApiResult<()> {
        let (frames, outgoing) = mpsc::unbounded_channel();
        let send = |frame| {
            // Not taken once the stream is over, which is noticed below.
            let _ = frames.send(ConnectRequest { frame: Some(frame) });
        };
        let (mut visible, mut resubscribe) = (self.visible.subscribe(), self.resubscribe.subscribe());
        let mut shown = *visible.borrow_and_update();

        let channel = self.api.channel();
        let mut request = channel.request(UnboundedReceiverStream::new(outgoing), self.api.token());
        if !shown {
            let hidden = MetadataValue::from_static("hidden");
            request.metadata_mut().insert("raindrop-presence", hidden);
        }
        let failed = |status| channel.error(&status);
        let opened = EventServiceClient::new(channel.transport()).connect(request).await;
        let mut stream = opened.map_err(failed)?.into_inner();

        let mut heartbeat = beats(None);
        let mut live = false;
        loop {
            tokio::select! {
                message = stream.message() => {
                    let Some(message) = message.map_err(failed)? else {
                        return Err(ApiError::network("the server ended the stream"));
                    };
                    let Some(event) = message.event.and_then(|event| event.event) else {
                        // One that this version does not know.
                        continue;
                    };
                    if let Event::Ready(ready) = &event {
                        (live, *attempt, heartbeat) = (true, 0, beats(Some(ready)));
                        // Changed while it was opening.
                        visible.mark_changed();
                        self.status.send_replace(StreamStatus::Live);
                    }
                    // Nobody may be following yet.
                    let _ = self.events.send(Arc::new(event));
                }
                _ = heartbeat.tick(), if live => send(Frame::Heartbeat(Heartbeat {})),
                Ok(()) = resubscribe.changed(), if live => send(Frame::Resubscribe(Resubscribe {})),
                Ok(()) = visible.changed(), if live => {
                    let wanted = *visible.borrow_and_update();
                    if std::mem::replace(&mut shown, wanted) != wanted {
                        if !self.can_change_presence {
                            return Ok(());
                        }
                        send(Frame::SetPresence(SetPresence { visible: wanted }));
                    }
                }
            }
        }
    }
}

/// The server ends a stream that it has not heard from for a few of these.
fn beats(ready: Option<&ReadyEvent>) -> tokio::time::Interval {
    let every = ready.and_then(|ready| Duration::try_from(ready.heartbeat_interval?).ok());
    let mut beats = interval(every.filter(|every| !every.is_zero()).unwrap_or(HEARTBEAT));
    beats.set_missed_tick_behavior(MissedTickBehavior::Delay);
    beats
}

/// A second, then two, then four, up to [`LONGEST_WAIT`], of which up to half is left to chance: everybody whose server
/// has just restarted would otherwise come back in the same instant.
fn wait(attempt: u32) -> Duration {
    let whole = Duration::from_secs(1 << attempt.min(5)).min(LONGEST_WAIT);
    let half = u32::try_from(whole.as_millis() / 2).unwrap_or(u32::MAX);
    whole / 2 + Duration::from_millis(random::below(half + 1).into())
}

/// What one follower of a server hears.
#[derive(Clone, Debug)]
pub enum Update {
    /// Never `ready`, which is a [`Resync`](Self::Resync).
    Event(Arc<Event>),
    /// Read again what is shown: anything may have changed unheard.
    Resync,
}

/// Follows an [`EventStream`]. Made before the first read, so that nothing falls between the two.
pub struct Updates {
    events: broadcast::Receiver<Arc<Event>>,
    status: watch::Receiver<StreamStatus>,
    poll: Option<Duration>,
    next_poll: Option<Instant>,
}

impl Updates {
    /// `None` once the stream is gone for good. Nothing is lost when this is dropped before it is done.
    pub async fn next(&mut self) -> Option<Update> {
        loop {
            let status = *self.status.borrow_and_update();
            let is_down = matches!(status, StreamStatus::Down | StreamStatus::OtherCertificate);
            let every = self.poll.filter(|_| is_down);
            self.next_poll = every.map(|every| self.next_poll.unwrap_or_else(|| Instant::now() + every));
            let next_poll = self.next_poll;
            tokio::select! {
                event = self.events.recv() => return match event {
                    Ok(event) => Some(event.into()),
                    Err(broadcast::error::RecvError::Lagged(_)) => Some(self.start_over()),
                    Err(broadcast::error::RecvError::Closed) => None,
                },
                Ok(()) = self.status.changed() => {}
                () = async { sleep_until(next_poll.unwrap_or_else(Instant::now)).await }, if next_poll.is_some() => {
                    self.next_poll = None;
                    return Some(Update::Resync);
                }
            }
        }
    }

    /// What has come already. `None` when that is all, which does not say that the stream is down.
    pub fn next_now(&mut self) -> Option<Update> {
        match self.events.try_recv() {
            Ok(event) => Some(event.into()),
            Err(broadcast::error::TryRecvError::Lagged(_)) => Some(self.start_over()),
            Err(broadcast::error::TryRecvError::Empty | broadcast::error::TryRecvError::Closed) => None,
        }
    }

    /// It fell so far behind that some are gone.
    fn start_over(&mut self) -> Update {
        self.events = self.events.resubscribe();
        Update::Resync
    }
}

impl From<Arc<Event>> for Update {
    fn from(event: Arc<Event>) -> Self {
        match *event {
            Event::Ready(_) => Self::Resync,
            _ => Self::Event(event),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn it_waits_longer_each_time_and_never_the_same_for_everybody() {
        for attempt in 0..40 {
            let whole = Duration::from_secs(1 << attempt.min(5)).min(LONGEST_WAIT);
            let waited = wait(attempt);
            assert!(waited >= whole / 2 && waited <= whole, "{attempt}: {waited:?}");
        }
    }

    #[tokio::test(start_paused = true)]
    async fn a_follower_reads_again_after_ready_when_it_fell_behind_and_while_the_stream_is_down() {
        let (events, status) = (broadcast::Sender::new(2), watch::Sender::new(StreamStatus::Down));
        let poll = Duration::from_secs(3);
        let mut updates = Updates {
            events: events.subscribe(),
            status: status.subscribe(),
            poll: Some(poll),
            next_poll: None,
        };
        let left = |id: &str| {
            let member = raindrop_proto::v1::MemberEvent {
                user_id: id.into(),
                ..Default::default()
            };
            Arc::new(Event::MemberLeft(member))
        };
        let start = Instant::now();
        // Being interrupted does not start the wait over.
        for _ in 0..2 {
            assert!(
                tokio::time::timeout(Duration::from_secs(1), updates.next())
                    .await
                    .is_err()
            );
        }
        assert!(matches!(updates.next().await, Some(Update::Resync)));
        assert_eq!(start.elapsed(), poll);

        status.send_replace(StreamStatus::Live);
        events.send(Arc::new(Event::Ready(ReadyEvent::default()))).unwrap();
        events.send(left("ana")).unwrap();
        assert!(matches!(updates.next().await, Some(Update::Resync)));
        assert!(matches!(updates.next().await, Some(Update::Event(_))));
        assert!(
            tokio::time::timeout(poll * 10, updates.next()).await.is_err(),
            "it does not poll while it is live"
        );

        for id in ["bo", "cy", "di"] {
            events.send(left(id)).unwrap();
        }
        assert!(matches!(updates.next().await, Some(Update::Resync)), "it missed one");
        events.send(left("ed")).unwrap();
        let Some(Update::Event(event)) = updates.next().await else {
            panic!()
        };
        assert_eq!(event, left("ed"), "what it is about to read holds the others already");
        drop((events, status));
        assert!(updates.next().await.is_none());
    }
}
