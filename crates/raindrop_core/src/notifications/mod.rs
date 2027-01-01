//! What is unread on a server and what is muted there. The server keeps both, so all the person's devices agree.

mod push;

pub use push::{PushService, PushToken, Pushes};

use std::{
    collections::HashMap,
    sync::Arc,
    time::{Duration, SystemTime},
};

use futures_util::future::BoxFuture;
use raindrop_proto::v1::{
    self, ChannelMessage, GetNotificationStateRequest, MarkChannelReadRequest, MarkServerReadRequest, ServerScope,
    SetMuteRequest, notification_scope::Scope, server_event::Event,
};
use tokio::sync::{broadcast, watch};

use crate::{
    error::ApiResult,
    net::{Api, EventStream},
    servers::followed::{Applied, Followed, Reading, changes_permissions},
    tasks::Tasks,
    time::{from_ms, now_ms, stamp, stamp_ms},
};

/// How often it is read while the event stream is down.
const POLL: Duration = Duration::from_secs(30);

/// Where a message is in time, in the server's own order.
#[derive(Clone, Debug, Default, PartialEq, Eq, PartialOrd, Ord)]
struct Position {
    seconds: i64,
    nanos: i32,
    message: String,
}

impl Position {
    fn of(message: &ChannelMessage) -> Self {
        let at = message.sent_at.unwrap_or_default();
        Self {
            seconds: at.seconds,
            nanos: at.nanos,
            message: message.message_id.clone(),
        }
    }
}

impl From<v1::MessagePosition> for Position {
    fn from(position: v1::MessagePosition) -> Self {
        let at = position.sent_at.unwrap_or_default();
        Self {
            seconds: at.seconds,
            nanos: at.nanos,
            message: position.message_id,
        }
    }
}

/// Nothing is heard until it ends.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Mute {
    /// `None` until the person turns it off.
    pub until_ms: Option<i64>,
}

impl Mute {
    fn is_on(self) -> bool {
        self.until_ms.is_none_or(|until| until > now_ms())
    }
}

impl From<v1::Mute> for Mute {
    fn from(mute: v1::Mute) -> Self {
        Self {
            until_ms: mute.until.as_ref().map(|at| stamp_ms(Some(at))),
        }
    }
}

#[derive(Clone, Debug, Default, PartialEq)]
struct ChannelState {
    /// The newest message from somebody else.
    latest: Option<Position>,
    read_up_to: Option<Position>,
    mute: Option<Mute>,
}

impl ChannelState {
    fn has_news(&self) -> bool {
        self.latest.is_some() && self.latest > self.read_up_to
    }

    fn read_up_to(&mut self, position: Position) {
        self.read_up_to = self.read_up_to.take().max(Some(position));
    }
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct State {
    channels: HashMap<String, ChannelState>,
    server_mute: Option<Mute>,
}

impl State {
    /// The whole server's.
    pub fn server_mute(&self) -> Option<Mute> {
        self.server_mute.filter(|mute| mute.is_on())
    }

    /// The channel's own.
    pub fn channel_mute(&self, channel: &str) -> Option<Mute> {
        self.channels.get(channel)?.mute.filter(|mute| mute.is_on())
    }

    fn is_quiet(&self, channel: &str) -> bool {
        self.server_mute().or(self.channel_mute(channel)).is_some()
    }

    /// Whether somebody wrote there since the person last read it. A muted channel does not say so.
    pub fn is_unread(&self, channel: &str) -> bool {
        !self.is_quiet(channel) && self.has_news(channel)
    }

    /// Like that, muted or not.
    pub fn has_news(&self, channel: &str) -> bool {
        self.channels.get(channel).is_some_and(ChannelState::has_news)
    }

    pub fn has_unread(&self) -> bool {
        self.channels.keys().any(|channel| self.is_unread(channel))
    }

    fn mutes(&mut self) -> impl Iterator<Item = &mut Option<Mute>> {
        let channels = self.channels.values_mut().map(|channel| &mut channel.mute);
        channels.chain([&mut self.server_mute])
    }

    fn set_mute(&mut self, channel: Option<&str>, mute: Option<Mute>) {
        match channel {
            None => self.server_mute = mute,
            Some(channel) => {
                if let Some(channel) = self.channels.get_mut(channel) {
                    channel.mute = mute;
                }
            }
        }
    }

    /// Nothing says when a mute ends, so it is taken away then.
    fn next_mute_end(&mut self) -> Option<i64> {
        self.mutes().filter_map(|mute| mute.as_ref()?.until_ms).min()
    }
}

/// Something that the person hears about, or that they need not hear about any more.
#[derive(Clone, Debug)]
pub enum News {
    /// Somebody else wrote where nothing is muted.
    Arrived(Arc<ChannelMessage>),
    /// The channel was read, here or on another device.
    Read(String),
    AllRead,
}

/// Goes on for as long as the session, whether or not anybody looks at the server.
pub struct Notifications {
    api: Api,
    state: Arc<Followed<State>>,
    news: broadcast::Sender<News>,
}

impl Notifications {
    pub(crate) fn start(api: Api, me: &str, events: &EventStream, tasks: &Tasks) -> Self {
        let state = Arc::<Followed<State>>::default();
        let news = broadcast::Sender::new(64);
        let reading = api.clone();
        let read = move || -> BoxFuture<'static, _> {
            let api = reading.clone();
            Box::pin(async move {
                let read = api.get_notification_state(GetNotificationStateRequest {}).await?;
                let channels = read.channels.into_iter().map(|channel| {
                    let state = ChannelState {
                        latest: channel.latest.map(Position::from),
                        read_up_to: channel.read_up_to.map(Position::from),
                        mute: channel.mute.map(Mute::from),
                    };
                    (channel.channel_id, state)
                });
                Ok(State {
                    channels: channels.collect(),
                    server_mute: read.server_mute.map(Mute::from),
                })
            })
        };
        let (me, telling) = (me.to_owned(), news.clone());
        let apply = move |state: &mut State, event: &Event| apply(state, event, &me, &telling);
        tasks.spawn(state.clone().follow(events.updates(Some(POLL)), read, apply));
        tasks.spawn(end_mutes(state.clone()));
        Self { api, state, news }
    }

    pub fn state(&self) -> watch::Receiver<Reading<State>> {
        self.state.watch()
    }

    /// Asks something of the state. The answer is `T`'s own nothing until it is here.
    pub fn ask<T: Default>(&self, question: impl FnOnce(&State) -> T) -> T {
        self.state.watch().borrow().ready().map(question).unwrap_or_default()
    }

    pub fn news(&self) -> broadcast::Receiver<News> {
        self.news.subscribe()
    }

    /// The person has seen everything in a channel up to `message`. Shown at once.
    pub async fn mark_read(&self, channel: &str, message: &str) {
        let is_news = self.ask(|state| state.has_news(channel));
        if !is_news {
            return;
        }
        let _ahead = self.state.ahead();
        self.state.change(|state| {
            if let Some(channel) = state.channels.get_mut(channel)
                && let Some(latest) = channel.latest.clone().filter(|latest| latest.message == message)
            {
                channel.read_up_to(latest);
            }
        });
        let _ = self.news.send(News::Read(channel.into()));
        let request = MarkChannelReadRequest {
            channel_id: channel.into(),
            message_id: message.into(),
        };
        match self.api.mark_channel_read(request).await {
            Ok(marked) => {
                if let Some(position) = marked.marker.and_then(|marker| marker.read_up_to) {
                    self.state.change(|state| {
                        if let Some(channel) = state.channels.get_mut(channel) {
                            channel.read_up_to(position.into());
                        }
                    });
                }
            }
            Err(error) => log::warn!("notifications: could not mark a channel read: {error}"),
        }
    }

    /// Everything that is there now.
    pub async fn mark_channel_read(&self, channel: &str) {
        let latest = self.ask(|state| Some(state.channels.get(channel)?.latest.clone()?.message));
        if let Some(latest) = latest {
            self.mark_read(channel, &latest).await;
        }
    }

    pub async fn mark_all_read(&self) {
        let _ahead = self.state.ahead();
        self.state.change(|state| {
            for channel in state.channels.values_mut() {
                if let Some(latest) = channel.latest.clone() {
                    channel.read_up_to(latest);
                }
            }
        });
        let _ = self.news.send(News::AllRead);
        if let Err(error) = self.api.mark_server_read(MarkServerReadRequest {}).await {
            log::warn!("notifications: could not mark the server read: {error}");
        }
    }

    /// Mutes a channel, or with `None` the whole server, for this long or until it is turned off.
    pub async fn mute(&self, channel: Option<&str>, length: Option<Duration>) -> ApiResult<()> {
        let end = |length: Duration| now_ms().saturating_add(length.as_millis().try_into().unwrap_or(i64::MAX));
        let mute = Mute {
            until_ms: length.map(end),
        };
        self.set_mute(channel, Some(mute)).await
    }

    pub async fn unmute(&self, channel: Option<&str>) -> ApiResult<()> {
        self.set_mute(channel, None).await
    }

    async fn set_mute(&self, channel: Option<&str>, mute: Option<Mute>) -> ApiResult<()> {
        let before = self.ask(|state| match channel {
            Some(channel) => state.channel_mute(channel),
            None => state.server_mute(),
        });
        let _ahead = self.state.ahead();
        self.state.change(|state| state.set_mute(channel, mute));
        let request = SetMuteRequest {
            scope: Some(v1::NotificationScope {
                scope: Some(match channel {
                    Some(channel) => Scope::ChannelId(channel.into()),
                    None => Scope::Server(ServerScope {}),
                }),
            }),
            mute: mute.map(|mute| v1::Mute {
                until: mute.until_ms.map(stamp),
            }),
        };
        let set = self.api.set_mute(request).await;
        if set.is_err() {
            self.state.change(|state| state.set_mute(channel, before));
        }
        set.map(drop)
    }
}

fn apply(state: &mut State, event: &Event, me: &str, news: &broadcast::Sender<News>) -> Applied {
    match event {
        Event::MessageCreated(message) => {
            let Some(channel) = state.channels.get_mut(&message.channel_id) else {
                // One that this device has not heard of yet.
                return Applied::ReadAgain;
            };
            let position = Position::of(message);
            if message.author_id == me {
                // Whoever writes has read what is there.
                channel.read_up_to(position);
            } else {
                channel.latest = channel.latest.take().max(Some(position));
                if !state.is_quiet(&message.channel_id) {
                    let _ = news.send(News::Arrived(Arc::new(message.clone())));
                }
            }
            Applied::Changed
        }
        Event::MessageDeleted(deleted) => {
            let latest = state
                .channels
                .get(&deleted.channel_id)
                .and_then(|channel| channel.latest.as_ref());
            match latest {
                Some(latest) if latest.message == deleted.message_id => Applied::ReadAgain,
                _ => Applied::Nothing,
            }
        }
        Event::ReadMarkersUpdated(read) => {
            for marker in &read.markers {
                let Some(channel) = state.channels.get_mut(&marker.channel_id) else {
                    continue;
                };
                if let Some(position) = marker.read_up_to.clone() {
                    channel.read_up_to(position.into());
                }
                let _ = news.send(News::Read(marker.channel_id.clone()));
            }
            Applied::Changed
        }
        Event::MuteUpdated(update) => {
            let mute = update.mute.map(Mute::from);
            match update.scope.as_ref().and_then(|scope| scope.scope.as_ref()) {
                Some(Scope::ChannelId(channel)) => state.set_mute(Some(channel), mute),
                Some(Scope::Server(_)) => state.set_mute(None, mute),
                None => return Applied::Nothing,
            }
            Applied::Changed
        }
        // Which channels there are for this member may be another.
        Event::ChannelCreated(_) | Event::ChannelDeleted(_) => Applied::ReadAgain,
        event if changes_permissions(event) => Applied::ReadAgain,
        _ => Applied::Nothing,
    }
}

async fn end_mutes(state: Arc<Followed<State>>) {
    let mut watched = state.watch();
    loop {
        let end = watched
            .borrow_and_update()
            .ready()
            .and_then(|state| state.clone().next_mute_end());
        let ended = async {
            match end {
                Some(end) => {
                    let left = from_ms(end).duration_since(SystemTime::now()).unwrap_or_default();
                    // The clock of a computer that slept is not the one that this waits by.
                    tokio::time::sleep(left.min(Duration::from_secs(60))).await;
                }
                None => std::future::pending().await,
            }
        };
        tokio::select! {
            () = ended => state.change(|state| {
                for mute in state.mutes() {
                    *mute = mute.filter(|mute| mute.is_on());
                }
            }),
            changed = watched.changed() => if changed.is_err() { return },
        }
    }
}

#[cfg(test)]
mod tests {
    use raindrop_proto::v1::{MuteEvent, NotificationScope, ReadMarker, ReadMarkersEvent};

    use super::*;

    const ME: &str = "me";

    struct Heard(broadcast::Sender<News>, broadcast::Receiver<News>);

    impl Heard {
        fn new() -> Self {
            let (sender, receiver) = broadcast::channel(8);
            Self(sender, receiver)
        }

        fn apply(&self, state: &mut State, event: Event) -> Applied {
            apply(state, &event, ME, &self.0)
        }
    }

    fn message(id: &str, author: &str, seconds: i64) -> Event {
        Event::MessageCreated(ChannelMessage {
            message_id: id.into(),
            channel_id: "c".into(),
            author_id: author.into(),
            sent_at: Some(stamp(seconds * 1000)),
            ..Default::default()
        })
    }

    fn state() -> State {
        State {
            channels: HashMap::from([("c".into(), ChannelState::default())]),
            server_mute: None,
        }
    }

    #[test]
    fn a_channel_is_unread_until_the_person_reads_or_writes_there() {
        let (mut state, mut heard) = (state(), Heard::new());
        assert!(!state.is_unread("c"));
        assert_eq!(heard.apply(&mut state, message("1", "bob", 1)), Applied::Changed);
        assert!(state.is_unread("c") && state.has_unread());
        assert!(matches!(heard.1.try_recv(), Ok(News::Arrived(message)) if message.message_id == "1"));

        let read = Event::ReadMarkersUpdated(ReadMarkersEvent {
            markers: vec![ReadMarker {
                channel_id: "c".into(),
                read_up_to: Some(v1::MessagePosition {
                    sent_at: Some(stamp(1000)),
                    message_id: "1".into(),
                }),
            }],
        });
        heard.apply(&mut state, read);
        assert!(!state.has_unread());
        assert!(matches!(heard.1.try_recv(), Ok(News::Read(channel)) if channel == "c"));

        heard.apply(&mut state, message("2", "bob", 2));
        assert!(state.is_unread("c"));
        heard.apply(&mut state, message("3", ME, 3));
        assert!(!state.is_unread("c"), "whoever writes has read what is there");
        // One that comes late does not go before what was read since.
        heard.apply(&mut state, message("0", "bob", 2));
        assert!(!state.is_unread("c"));
    }

    #[test]
    fn a_muted_channel_says_nothing_until_the_mute_ends() {
        let (mut state, mut heard) = (state(), Heard::new());
        let mute = |until_ms: Option<i64>| {
            Event::MuteUpdated(MuteEvent {
                scope: Some(NotificationScope {
                    scope: Some(Scope::ChannelId("c".into())),
                }),
                mute: Some(v1::Mute {
                    until: until_ms.map(stamp),
                }),
            })
        };
        heard.apply(&mut state, mute(None));
        heard.apply(&mut state, message("1", "bob", 1));
        assert!(heard.1.try_recv().is_err());
        assert!(!state.has_unread() && state.has_news("c"));
        heard.apply(&mut state, mute(Some(now_ms() - 1000)));
        assert!(state.is_unread("c"), "it is over");
        state.server_mute = Some(Mute { until_ms: None });
        assert!(!state.has_unread());
    }

    #[test]
    fn what_cannot_be_told_from_an_event_is_read_again() {
        let (mut state, heard) = (state(), Heard::new());
        heard.apply(&mut state, message("1", "bob", 1));
        let deleted = |id: &str| {
            Event::MessageDeleted(ChannelMessage {
                message_id: id.into(),
                channel_id: "c".into(),
                ..Default::default()
            })
        };
        assert_eq!(heard.apply(&mut state, deleted("0")), Applied::Nothing);
        assert_eq!(heard.apply(&mut state, deleted("1")), Applied::ReadAgain);
        let elsewhere = Event::MessageCreated(ChannelMessage {
            channel_id: "new".into(),
            ..Default::default()
        });
        assert_eq!(heard.apply(&mut state, elsewhere), Applied::ReadAgain);
    }
}
