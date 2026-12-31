//! The running app: the person, their servers, and what goes on whichever screen is shown.

use std::{
    collections::{HashMap, HashSet},
    io,
    path::PathBuf,
    sync::Arc,
    time::Duration,
};

use parking_lot::Mutex;
use tokio::{sync::watch, time::timeout};

use crate::{
    device_sync::{DeviceSync, finding::Discovery},
    files::{FileCache, Stills},
    identity::{
        AppLock, ClientIdentity, IdentityKeeper, IdentityStore, pairing::PairingPayload,
        replacement::ReplacementKeeper, vault::Vault,
    },
    layout::Layouts,
    look::Themes,
    notifications::Pushes,
    person::cloud::{Backup, CloudBackup, CloudStore},
    servers::{
        Connecting, Follower, LostDevice, OpenServer, Question, Server, ServerList, ServerProfile, ServerSession,
        Sessions, Shared, ThisDevice, VaultKeeper, recover::Recovered, sign_in::SignInError,
    },
    settings::Settings,
    storage::{CryptoStores, Keystore, Preferences, ServerSecrets, StoreError, blocking},
    tasks::Tasks,
    voice::{CallHost, Calls, members::Members, settings::Voice},
};
use raindrop_proto::v1::Session;

/// How long a server that is being taken off all the person's devices gets to hear of it.
const LAST_WORD: Duration = Duration::from_secs(5);

type Result<T> = std::result::Result<T, SignInError>;

/// What taking a server off this device means for the person's others.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Removal {
    /// Nothing: they keep it, and it does not come back here from them.
    Here,
    /// Each of them asks whether it is to go from there too, once it hears of it.
    Everywhere,
    /// This is one of them, and the person said yes.
    Followed,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Removed {
    Done,
    /// No server was open to write it to, so the person's other devices only hear of it on the same network.
    NobodyTold,
    /// Another call is at it.
    UnderWay,
}

/// What the app runs on.
pub struct Host {
    /// One that the system neither shows to the person nor copies elsewhere.
    pub folder: PathBuf,
    /// One that the system may empty.
    pub cache: PathBuf,
    pub keystore: Arc<dyn Keystore>,
    pub device: ThisDevice,
    pub stills: Arc<dyn Stills>,
    /// Finds the person's other devices on the network.
    pub discovery: Arc<dyn Discovery>,
    /// Where the system brings a small secret to the person's next phone. `None` where it has no such place.
    pub cloud: Option<Arc<dyn CloudStore>>,
    pub calls: CallHost,
}

/// Everything goes on until this is dropped.
pub struct Raindrop {
    pub shared: Arc<Shared>,
    pub lock: AppLock,
    pub calls: Calls,
    servers: Arc<Servers>,
    tasks: Tasks,
}

/// The servers in the list, each kept open.
struct Servers {
    shared: Arc<Shared>,
    running: watch::Sender<HashMap<String, Arc<Server>>>,
    /// One for each of those that run.
    tasks: Mutex<HashMap<String, Tasks>>,
    /// Those that wait in the list for the session that adding them has made. Opening another would sign in twice.
    arriving: Mutex<HashSet<String>>,
}

impl Raindrop {
    /// Waits for the disk and the keystore. Must be called within a Tokio runtime.
    ///
    /// Fails when the identity cannot be read: going on as if there were none would have the person make another in its
    /// place.
    pub fn start(host: Host) -> Result<Self> {
        let Host {
            folder,
            cache,
            keystore,
            device,
            stills,
            discovery,
            cloud,
            calls,
        } = host;
        let folder = folder.as_path();
        std::fs::create_dir_all(folder).map_err(StoreError::from)?;
        let preferences = Preferences::open(folder.join("preferences.json")).map_err(StoreError::from)?;
        let preferences = Arc::new(preferences);
        let store = IdentityStore::new(keystore.clone());
        let identity = Arc::new(IdentityKeeper::open(store.clone())?);
        let secrets = ServerSecrets::new(keystore);
        let stores = CryptoStores::new(folder.join("crypto"), secrets.clone());
        let list = Arc::new(ServerList::new(preferences.clone(), secrets.clone(), stores));
        let vault = Arc::new(VaultKeeper::open(
            preferences.clone(),
            secrets.clone(),
            identity.clone(),
            list.clone(),
            device,
        ));
        let themes = Arc::new(Themes::new(preferences.clone()));
        let layouts = Arc::new(Layouts::open(folder).map_err(StoreError::from)?);
        let follower = Follower::new(
            vault.clone(),
            identity.clone(),
            list.clone(),
            preferences.clone(),
            themes.clone(),
            layouts.clone(),
        );
        let replacing = Arc::new(ReplacementKeeper::open(store.clone())?);
        let lost = Arc::new(LostDevice::new(preferences.clone(), identity.clone(), vault.clone()));
        let sessions = Sessions::new(
            list.clone(),
            secrets.clone(),
            identity.clone(),
            replacing.clone(),
            lost.clone(),
            preferences.clone(),
        );
        let lock = AppLock::new(store);
        let sync = DeviceSync::new(
            identity.clone(),
            vault.clone(),
            list.clone(),
            preferences.clone(),
            discovery,
        );
        let shared = Arc::new(Shared {
            pushes: Pushes::new(secrets),
            sessions,
            settings: Settings::new(preferences.clone()),
            members: Members::new(preferences.clone()),
            voice: Voice::new(preferences.clone()),
            files: FileCache::open(&cache),
            stills,
            follower: Arc::new(follower),
            sync,
            cloud: CloudBackup::new(cloud, identity.clone(), vault.clone()),
            replacing,
            lost,
            older_words: watch::Sender::default(),
            preferences,
            identity,
            list,
            vault,
            themes,
            layouts,
        });
        let servers = Arc::new(Servers {
            shared: shared.clone(),
            running: watch::Sender::default(),
            tasks: Mutex::default(),
            arriving: Mutex::default(),
        });
        servers.follow_list(None);
        let calls = Calls::new(calls, &shared, servers.running.subscribe());

        let tasks = Tasks::default();
        let list = shared.list.clone();
        tasks.spawn(async move { list.finish_removals().await });
        tasks.spawn(servers.clone().keep_up());
        let pushing = servers.clone();
        tasks.spawn(shared.follower.clone().run(move || pushing.push_vault()));
        tasks.spawn(shared.sync.clone().run(lock.watch()));
        Ok(Self {
            shared,
            lock,
            calls,
            servers,
            tasks,
        })
    }

    /// The servers by id, whenever one comes or goes. The order is [`ServerList`]'s.
    pub fn servers(&self) -> watch::Receiver<HashMap<String, Arc<Server>>> {
        self.servers.running.subscribe()
    }

    pub fn server(&self, id: &str) -> Option<Arc<Server>> {
        self.servers.get(id)
    }

    /// The person opens a server.
    pub fn show(&self, id: &str) -> io::Result<()> {
        if let Some(server) = self.server(id) {
            server.show();
        }
        self.shared.list.set_last_open(id)
    }

    /// Ends everything, for when the program does.
    pub fn quit(&self) {
        self.tasks.stop();
        self.shared.sync.quit();
        self.servers.tasks.lock().clear();
        self.shared.list.close_stores();
        self.shared.files.forget_opened();
    }

    /// The app is back in front.
    pub fn catch_up(&self) {
        for server in self.servers.running.borrow().values() {
            server.catch_up();
        }
    }

    /// Ends [`Connecting`] with a `session`: the server is in the list under `name`, on all the person's devices, and
    /// open. Returns its id.
    pub async fn add(&self, connecting: Connecting, session: Session, name: &str) -> Result<String> {
        let arriving = Arriving::new(&self.servers, connecting.id());
        let session = connecting.finish(session, name).await?;
        let server = session.server.clone();
        self.record_added(&server, session.server_key.to_vec()).await?;
        match self.server(&server.id) {
            Some(running) => running.take(session),
            None => self.servers.follow_list(Some(session)),
        }
        drop(arriving);
        Ok(server.id)
    }

    async fn record_added(&self, server: &ServerProfile, server_key: Vec<u8>) -> Result<()> {
        let (shared, server) = (self.shared.clone(), server.clone());
        blocking(move || {
            shared.follower.forget_answer(&server.id)?;
            shared.vault.added_here(&server, &server_key)
        })
        .await
    }

    /// Makes this device the person's, from what a device of theirs sent it. Its messages stay, and the servers it
    /// has are signed in to again. The history comes straight from the other device, once this one is unlocked.
    pub async fn take_pairing(&self, payload: PairingPayload) -> Result<()> {
        self.adopt(payload.identity).await?;
        self.take_vault(payload.vault).await?;
        for server in self.servers.running.borrow().values() {
            server.try_again();
        }
        match payload.sync {
            Some(invitation) => self.shared.sync.accept(invitation).await,
            None => Ok(()),
        }
    }

    /// Makes this device the person's, from what their recovery words opened. A device that has to wait out a lost
    /// authenticator can then start waiting on every server of theirs at once.
    pub async fn take_recovered(&self, recovered: Recovered) -> Result<()> {
        let Recovered {
            identity,
            server,
            known,
            vault,
        } = recovered;
        let server_key = known.identity_key.clone();
        self.adopt(identity).await?;
        self.shared.list.add(server.clone(), known).await?;
        // Before the vault is taken on: the server the person recovers from stays, even where the vault says that it
        // was removed.
        self.record_added(&server, server_key).await?;
        self.shared.follower.push_soon();
        if let Some(vault) = vault {
            self.take_vault(vault).await?;
        }
        self.servers.follow_list(None);
        Ok(())
    }

    /// Makes this device the person's, from the copy that their system kept for them. Like recovering with the words, it
    /// brings no authenticator. The servers' vaults bring the rest.
    pub async fn restore(&self, backup: Backup) -> Result<()> {
        self.adopt(backup.identity()).await?;
        self.take_vault(backup.vault()).await
    }

    /// Takes on an identity in the place of whatever was here, also of one that was being replaced.
    async fn adopt(&self, identity: ClientIdentity) -> Result<()> {
        let shared = self.shared.clone();
        blocking(move || {
            shared.replacing.clear()?;
            Ok(shared.identity.adopt(identity)?)
        })
        .await
    }

    /// The settings are followed at once: how long messages are kept has to be known before any arrive.
    async fn take_vault(&self, vault: Vault) -> Result<()> {
        self.shared.vault.take(vault).await?;
        self.shared.follower.follow().await
    }

    /// Starts this device's wait to be let in on `id` without an authenticator code, and on every other server that
    /// asks for one: it is the same lost authenticator, and a week later is late to find that out.
    pub async fn start_recovery(&self, id: &str) -> Result<()> {
        let Some(server) = self.server(id) else {
            return Ok(());
        };
        server.request_recovery().await?;
        let others: Vec<_> = self.servers.running.borrow().values().cloned().collect();
        for other in others.iter().filter(|other| other.id() != id && other.wants_code()) {
            if let Err(error) = other.request_recovery().await {
                log::warn!("recovery: not started on {}: {error}", other.id());
            }
        }
        Ok(())
    }

    /// Takes `server` off this device, with the keys and messages kept for it. Local, whatever `removal` says: the
    /// account stays on the server, which is only told to forget this device if it happens to be listening.
    ///
    /// For [`Removal::Everywhere`] the vault is also written to the server itself before this device signs out of it:
    /// it may be the only server there is.
    pub async fn remove(&self, id: &str, removal: Removal) -> Result<Removed> {
        let list = &self.shared.list;
        let Some(_removing) = list.begin_removal(id) else {
            return Ok(Removed::UnderWay);
        };
        let Some(server) = list.get(id) else {
            return Ok(Removed::Done);
        };
        let open = self.server(id).and_then(|server| server.open());
        let mut outcome = Removed::Done;
        if removal == Removal::Everywhere {
            // First, so that closing the app half way does not bring it back here from the person's other devices. Not
            // marked when the vault names another account at this address, as after a reinstall: that is the live one.
            let (vault, marked) = (self.shared.vault.clone(), server.clone());
            if blocking(move || vault.mark_server_removed(&marked)).await? {
                self.shared.follower.push_soon();
                let told = match &open {
                    Some(open) => timeout(LAST_WORD, self.shared.vault.sync(&open.session, false)).await,
                    None => Ok(Ok(false)),
                };
                let told = matches!(told, Ok(Ok(true)));
                let open = self.servers.all_open();
                if !told && open.iter().all(|open| open.session.server.id == id) {
                    outcome = Removed::NobodyTold;
                }
            }
        }
        self.calls.leave_on(id).await;
        self.servers.stop(id);
        if let Some(open) = &open {
            self.shared.sessions.log_out(&open.session, true).await?;
        }
        list.remove(id, removal == Removal::Here)
            .await
            .map_err(StoreError::from)?;
        self.forget(id.to_owned()).await?;
        Ok(outcome)
    }

    /// Leaves a server for good, which only one with a session can do, and takes it off this device. With `erase` the
    /// account goes at once; otherwise the server keeps it, inactive, for as long as its owner keeps such data.
    pub async fn leave(&self, session: &ServerSession, erase: bool) -> Result<()> {
        self.shared.sessions.leave(session, !erase).await?;
        let id = session.server.id.clone();
        self.calls.leave_on(&id).await;
        self.servers.stop(&id);
        self.shared.list.remove(&id, true).await.map_err(StoreError::from)?;
        self.forget(id).await
    }

    /// Lets go of what is remembered about a server that is off this device.
    async fn forget(&self, id: String) -> Result<()> {
        let shared = self.shared.clone();
        blocking(move || {
            shared.record_words(&id, false);
            shared.replacing.forget(&id)?;
            shared.lost.shut_out(&id).map_err(StoreError::from)?;
            shared.follower.forget_answer(&id)
        })
        .await
    }

    /// Does what the person answered to `question`: yes erases, no keeps this device as it is. Nothing happens when it
    /// is no longer asked.
    pub async fn answer(&self, question: Question, yes: bool) -> Result<()> {
        if !self.shared.follower.questions().await?.contains(&question) {
            return Ok(());
        }
        match question {
            Question::RemoveHereToo(server) if yes => drop(self.remove(&server.id, Removal::Followed).await?),
            Question::KeepLessHereToo(days) if yes => {
                let follower = self.shared.follower.clone();
                blocking(move || follower.keep_less(days)).await?;
            }
            declined => {
                let follower = self.shared.follower.clone();
                blocking(move || follower.decline(&declined)).await?;
            }
        }
        Ok(())
    }

    /// Brings every open server's copy of the vault up to date, without waiting for it.
    pub(crate) fn push_vault(&self) {
        self.servers.push_vault();
    }

    /// Stops every device that waits to be added without an authenticator code, on every server with a session.
    /// Returns how many servers could not be asked.
    pub async fn cancel_recoveries(&self) -> usize {
        let mut failed = 0;
        for open in self.servers.all_open() {
            if !open.recoveries().borrow().is_empty() && open.cancel_recoveries().await.is_err() {
                failed += 1;
            }
        }
        failed
    }
}

/// Holds a server back until its session is here.
struct Arriving<'a> {
    servers: &'a Servers,
    id: String,
}

impl<'a> Arriving<'a> {
    fn new(servers: &'a Servers, id: &str) -> Self {
        servers.arriving.lock().insert(id.to_owned());
        Self {
            servers,
            id: id.to_owned(),
        }
    }
}

impl Drop for Arriving<'_> {
    fn drop(&mut self) {
        self.servers.arriving.lock().remove(&self.id);
        // If it never came, though the server is in the list, one is opened as for any other.
        self.servers.follow_list(None);
    }
}

impl Servers {
    fn get(&self, id: &str) -> Option<Arc<Server>> {
        self.running.borrow().get(id).cloned()
    }

    fn all_open(&self) -> Vec<Arc<OpenServer>> {
        self.running
            .borrow()
            .values()
            .filter_map(|server| server.open())
            .collect()
    }

    async fn keep_up(self: Arc<Self>) {
        let mut list = self.shared.list.watch();
        while list.changed().await.is_ok() {
            self.follow_list(None);
        }
    }

    /// Starts what is new in the list and stops what is gone from it. The server that `session` is of goes on with it.
    fn follow_list(&self, mut session: Option<ServerSession>) {
        let list = &self.shared.list;
        let mut tasks = self.tasks.lock();
        let listed = list.all();
        self.running.send_if_modified(|running| {
            let before = running.len();
            running.retain(|id, _| listed.iter().any(|server| server.id == *id));
            tasks.retain(|id, _| running.contains_key(id));
            let mut changed = running.len() != before;
            for server in listed {
                let session = session.take_if(|session| session.server.id == server.id);
                let is_awaited = session.is_none() && self.arriving.lock().contains(&server.id);
                if is_awaited || running.contains_key(&server.id) || list.is_being_removed(&server.id) {
                    continue;
                }
                let (started, run) = Server::new(server.id.clone(), self.shared.clone(), session);
                let work = Tasks::default();
                work.spawn(run);
                tasks.insert(server.id.clone(), work);
                running.insert(server.id, started);
                changed = true;
            }
            changed
        });
    }

    fn stop(&self, id: &str) {
        self.tasks.lock().remove(id);
        let stopped = self.get(id).and_then(|server| server.open());
        self.running.send_if_modified(|running| running.remove(id).is_some());
        if let Some(open) = stopped {
            open.stop();
        }
    }

    fn push_vault(&self) {
        for open in self.all_open() {
            let vault = self.shared.vault.clone();
            tokio::spawn(async move {
                if let Err(error) = vault.sync(&open.session, false).await {
                    log::warn!("{}: could not sync the vault: {error}", open.session.server.host);
                }
            });
        }
    }
}
