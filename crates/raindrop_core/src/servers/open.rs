//! A server with a session open: the person's place in it, and everything that follows what it pushes.

use std::sync::{Arc, OnceLock};

use raindrop_proto::v1::{
    CancelRecoveryRequest, ChannelMessage, DeviceRef, GetRecoveryStatusRequest, PendingRecovery, server_event::Event,
};
use tokio::sync::watch;

use super::{
    ServerSession, VaultKeeper, capabilities,
    device::{self, Authority, DeviceState},
    followed::Followed,
    own_devices::OwnDevices,
    permissions,
    shared::Shared,
    sign_in::SignInError,
    username,
};
use crate::{
    channels::{Blocked, Channels},
    chat::{Chat, Place, Search},
    error::ApiResult,
    files::Files,
    members::{Moderation, MyRoles, Names, Profiles, Reports, Roles, Roster, roster},
    messages::{
        groups::{ChannelGroups, Opened, Sealed},
        janitor,
    },
    net::{EventStream, Update, Updates},
    notifications::Notifications,
    storage::blocking,
    tasks::Tasks,
    voice::{self, roster::CallRoster},
};

/// Lasts as long as its session. A new session makes a new one of these, and what a screen shows is read again.
pub struct OpenServer {
    pub session: Arc<ServerSession>,
    pub events: EventStream,
    device: watch::Sender<Option<DeviceState>>,
    groups: Arc<watch::Sender<Option<Arc<ChannelGroups>>>>,
    recoveries: Arc<watch::Sender<Vec<PendingRecovery>>>,
    pub(super) username: Arc<watch::Sender<String>>,
    pub(super) devices: OnceLock<Arc<watch::Sender<OwnDevices>>>,
    pub(super) vault: Arc<VaultKeeper>,
    pub(super) tasks: Arc<Tasks>,
    shared: Arc<Shared>,
    /// Followed from when they are first asked for.
    channels: OnceLock<Channels>,
    blocked: OnceLock<Blocked>,
    roster: OnceLock<Arc<Followed<Roster>>>,
    calls: OnceLock<Arc<Followed<CallRoster>>>,
    roles: OnceLock<MyRoles>,
    names: OnceLock<Names>,
    all_roles: OnceLock<Roles>,
    profiles: OnceLock<Profiles>,
    open_reports: OnceLock<Reports>,
    closed_reports: OnceLock<Reports>,
    files: Arc<Files>,
    /// Followed from the start, whether or not the person looks at the server.
    notifications: Option<Notifications>,
}

impl OpenServer {
    pub(super) fn start(shared: Arc<Shared>, session: ServerSession, visible: bool) -> Arc<Self> {
        let session = Arc::new(session);
        let has_notifications = session.offers(capabilities::NOTIFICATIONS);
        let events = EventStream::start(session.api.clone(), visible, has_notifications);
        let tasks = Arc::<Tasks>::default();
        let notify = || Notifications::start(session.api.clone(), &session.user.user_id, &events, &tasks);
        let open = Self {
            notifications: has_notifications.then(notify),
            events,
            session: session.clone(),
            device: watch::Sender::new(None),
            groups: Arc::default(),
            recoveries: Arc::default(),
            username: Arc::new(watch::Sender::new(session.user.username.clone())),
            devices: OnceLock::new(),
            vault: shared.vault.clone(),
            tasks,
            channels: OnceLock::new(),
            blocked: OnceLock::new(),
            roster: OnceLock::new(),
            calls: OnceLock::new(),
            roles: OnceLock::new(),
            names: OnceLock::new(),
            all_roles: OnceLock::new(),
            profiles: OnceLock::new(),
            open_reports: OnceLock::new(),
            closed_reports: OnceLock::new(),
            files: Arc::new(Files::new(
                session.api.clone(),
                &session.server.id,
                shared.files.clone(),
                shared.stills.clone(),
                session.offers(capabilities::ATTACHMENTS),
            )),
            shared: shared.clone(),
        };
        let updates = || open.events.updates(None);
        let setting_up = SettingUp {
            shared,
            session: session.clone(),
            device: open.device.clone(),
            groups: open.groups.clone(),
        };
        open.tasks.spawn(setting_up.run(updates(), [updates(), updates()]));
        open.tasks
            .spawn(follow_recoveries(session.clone(), open.recoveries.clone(), updates()));
        open.tasks
            .spawn(username::follow(session, open.username.clone(), updates()));
        Arc::new(open)
    }

    /// Ends everything that goes on here by itself, for when a new session takes its place while a screen still holds
    /// this one.
    pub(crate) fn stop(&self) {
        self.tasks.stop();
        if let Some(groups) = &*self.groups.borrow() {
            groups.stop();
        }
    }

    /// The channels' encryption groups. `None` until this device is set up, and on a server without encryption.
    pub fn groups(&self) -> watch::Receiver<Option<Arc<ChannelGroups>>> {
        self.groups.subscribe()
    }

    pub fn channels(&self) -> &Channels {
        let start = || Channels::start(self.session.api.clone(), self.events.updates(None), &self.tasks);
        self.channels.get_or_init(start)
    }

    /// `None` on a server without direct messages.
    pub fn blocked(&self) -> Option<&Blocked> {
        let start = || Blocked::start(self.session.api.clone(), self.events.updates(None), &self.tasks);
        self.session
            .offers(capabilities::DIRECT_MESSAGES)
            .then(|| self.blocked.get_or_init(start))
    }

    /// Everybody on the server.
    pub fn roster(&self) -> &Followed<Roster> {
        let start = || roster::start(self.session.api.clone(), &self.events, &self.tasks);
        self.roster.get_or_init(start)
    }

    /// Who is in every call.
    pub fn calls(&self) -> &Followed<CallRoster> {
        let start = || voice::roster::start(self.session.api.clone(), &self.events, &self.tasks);
        self.calls.get_or_init(start)
    }

    /// What the person may do on the whole server.
    pub fn roles(&self) -> &MyRoles {
        let start = || MyRoles::start(self.session.api.clone(), self.events.updates(None), &self.tasks);
        self.roles.get_or_init(start)
    }

    /// What the members go by, those who have left too.
    pub fn names(&self) -> &Names {
        let start = || Names::start(self.session.api.clone(), self.events.updates(None), &self.tasks);
        self.names.get_or_init(start)
    }

    /// Every role there is, and who has it.
    pub fn all_roles(&self) -> &Roles {
        let updates = || self.events.updates(None);
        self.all_roles
            .get_or_init(|| Roles::start(self.session.api.clone(), updates, &self.tasks))
    }

    /// `None` on a server that keeps none.
    pub fn profiles(&self) -> Option<&Profiles> {
        let start = || {
            let (shared, session) = (self.shared.clone(), self.session.clone());
            Profiles::start(shared, session, self.groups(), self.events.updates(None), &self.tasks)
        };
        let has_any = self.session.offers(capabilities::PROFILES);
        has_any.then(|| self.profiles.get_or_init(start))
    }

    pub fn moderation(&self) -> Moderation {
        Moderation::new(self.session.api.clone())
    }

    /// The reported messages that nobody has dealt with yet, or the others. `None` when they are not the person's to
    /// judge, or not known to be.
    pub fn reports(&self, are_open: bool) -> Option<&Reports> {
        let start = || {
            let updates = self.events.updates(None);
            Reports::start(self.session.api.clone(), are_open, updates, &self.tasks)
        };
        let kept = if are_open {
            &self.open_reports
        } else {
            &self.closed_reports
        };
        let may_judge = self.session.offers(capabilities::REPORTS) && self.roles().can(permissions::ADMINISTRATOR);
        may_judge.then(|| kept.get_or_init(start))
    }

    /// What is unread and what is muted. `None` on a server that does not keep it.
    pub fn notifications(&self) -> Option<&Notifications> {
        self.notifications.as_ref()
    }

    /// Whether a message mentions the person, which only this device can tell.
    pub async fn mentions_me(&self, message: &ChannelMessage) -> bool {
        let groups = self.groups.borrow().clone();
        let Some((groups, sealed)) = groups.zip(Sealed::message(message)) else {
            return false;
        };
        let opened = groups.open(vec![sealed]).await;
        let Some(Opened::Read { payload, .. }) = opened.ok().and_then(|mut opened| opened.pop()) else {
            return false;
        };
        let me = &self.session.user.user_id;
        payload.mentions.iter().any(|mention| mention.user_id == *me)
    }

    pub fn files(&self) -> &Files {
        &self.files
    }

    /// The messages of this server that this device has read.
    pub fn search(&self) -> Search {
        Search::new(self.session.store.clone())
    }

    /// The conversation in a channel, for as long as it is kept. Must be called within a Tokio runtime.
    pub fn chat(&self, channel: &str) -> Chat {
        let place = Place {
            shared: self.shared.clone(),
            session: self.session.clone(),
            groups: self.groups.subscribe(),
            device: self.device.subscribe(),
            files: self.files.clone(),
            tasks: self.tasks.clone(),
        };
        Chat::open(place, channel, &self.events)
    }

    /// Where this device stands with the account's encryption. `None` until the server has said.
    pub fn device(&self) -> watch::Receiver<Option<DeviceState>> {
        self.device.subscribe()
    }

    /// The devices waiting to be added to the account without an authenticator code: somebody who has the recovery
    /// words said that the authenticator is lost.
    pub fn recoveries(&self) -> watch::Receiver<Vec<PendingRecovery>> {
        self.recoveries.subscribe()
    }

    /// Stops all of them, for good.
    pub async fn cancel_recoveries(&self) -> ApiResult<()> {
        self.session.api.cancel_recovery(CancelRecoveryRequest {}).await?;
        self.recoveries.send_replace(Vec::new());
        Ok(())
    }
}

/// What happens by itself as a session opens.
struct SettingUp {
    shared: Arc<Shared>,
    session: Arc<ServerSession>,
    device: watch::Sender<Option<DeviceState>>,
    groups: Arc<watch::Sender<Option<Arc<ChannelGroups>>>>,
}

impl SettingUp {
    /// Agrees with the server that this device is the person's, starts the channels' groups with it, and then does the
    /// housekeeping that nobody waits for.
    async fn run(self, mut updates: Updates, for_groups: [Updates; 2]) {
        if !self.session.offers(capabilities::DEVICES) {
            return;
        }
        let state = loop {
            match device::confirm(&self.session).await {
                Ok(state) => break state,
                Err(error) => log::warn!("{}: could not confirm this device: {error}", self.session.server.host),
            }
            // Once the server answers again.
            while !matches!(updates.next().await, Some(Update::Resync)) {}
        };
        self.device.send_replace(Some(state.clone()));
        let DeviceState::Ready(device) = state else {
            return;
        };
        let (shared, session) = (&self.shared, &self.session);
        let forgetting = janitor::forget_on_time(
            session.store.clone(),
            shared.settings.clone(),
            shared.preferences.watch(),
        );
        if session.offers(capabilities::DELIVERY) {
            let me = DeviceRef {
                user_id: device.user_id,
                device_id: device.device_id,
            };
            let groups = ChannelGroups::start(session, me, for_groups);
            self.groups.send_replace(Some(groups));
        }
        tokio::join!(forgetting, keep_house(shared, session));
    }
}

async fn keep_house(shared: &Shared, session: &ServerSession) {
    let host = &session.server.host;
    // The vault first: it may say that the authenticator held here was replaced, and enrolling would put it back.
    match shared.vault.sync(session, true).await {
        Ok(_) => {
            // It lists a server that was joined since.
            shared.cloud.refresh().await;
            if let Err(error) = enrol(shared, session).await {
                log::warn!("{host}: could not enrol the authenticator: {error}");
            }
        }
        Err(error) => log::warn!("{host}: could not sync the vault: {error}"),
    }
    let Some(identity) = shared.identity.current() else {
        return;
    };
    match device::ensure_authority(session, &identity).await {
        Ok(Authority::Unknown) => {}
        Ok(authority) => shared.record_words(&session.server.id, authority == Authority::Other),
        Err(error) => log::warn!("{host}: could not set up the recovery authority: {error}"),
    }
    // From when this server could not be reached.
    shared.lost.resume(session).await;
}

/// Gives the server the authenticator that this device holds, if it lacks one: with the backup codes that were written
/// down for it where replacing the identity could not enrol it, as long as this is still the authenticator they were
/// made for.
async fn enrol(shared: &Shared, session: &ServerSession) -> Result<(), SignInError> {
    let Some(identity) = shared.identity.current() else {
        return Ok(());
    };
    let id = session.server.id.clone();
    let journal = shared
        .replacing
        .current()
        .filter(|journal| journal.unenrolled.contains(&id));
    let codes = journal
        .as_ref()
        .filter(|journal| journal.next.authenticator == identity.authenticator)
        .map(|journal| journal.backup_codes.clone());
    device::enrol_authenticator(session, &identity, codes.unwrap_or_default()).await?;
    if journal.is_some() {
        let replacing = shared.replacing.clone();
        blocking(move || replacing.enrolled(&id)).await?;
    }
    Ok(())
}

async fn follow_recoveries(
    session: Arc<ServerSession>,
    recoveries: Arc<watch::Sender<Vec<PendingRecovery>>>,
    mut updates: Updates,
) {
    loop {
        match updates.next().await {
            Some(Update::Event(event)) => {
                if let Event::RecoveryChanged(changed) = &*event {
                    recoveries.send_replace(changed.recoveries.clone());
                }
            }
            Some(Update::Resync) => match session.api.get_recovery_status(GetRecoveryStatusRequest {}).await {
                Ok(status) => drop(recoveries.send_replace(status.recoveries)),
                Err(error) => log::warn!("{}: could not read the recovery waits: {error}", session.server.host),
            },
            None => return,
        }
    }
}
