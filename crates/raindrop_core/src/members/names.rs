//! What somebody goes by. A message carries only its author's id, and they may have left since.

use std::{collections::HashMap, sync::Arc};

use parking_lot::Mutex;
use raindrop_proto::v1::{LookupUserRequest, server_event::Event};
use tokio::sync::{mpsc, watch};

use crate::{
    net::{Api, Update, Updates},
    tasks::Tasks,
};

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Name {
    Known(String),
    /// They erased their account, and their name with it.
    Unknown,
    /// Not here yet, or it could not be asked for.
    Asked,
}

impl Name {
    /// What to show for the member with `id`.
    pub fn show(&self, id: &str) -> String {
        match self {
            Self::Known(name) => name.clone(),
            Self::Unknown => "Unknown".into(),
            Self::Asked => id.split('-').next().unwrap_or(id).to_owned(),
        }
    }
}

/// Everybody's name on one server, asked for once each.
pub struct Names {
    known: Arc<Mutex<HashMap<String, Name>>>,
    asked: mpsc::UnboundedSender<String>,
    changed: Arc<watch::Sender<()>>,
}

impl Names {
    pub(crate) fn start(api: Api, updates: Updates, tasks: &Tasks) -> Self {
        let (asked, wanted) = mpsc::unbounded_channel();
        let known = Arc::default();
        let changed = Arc::default();
        tasks.spawn(look_up(api, updates, wanted, Arc::clone(&known), Arc::clone(&changed)));
        Self { known, asked, changed }
    }

    /// Tells whenever a name came or changed.
    pub fn watch(&self) -> watch::Receiver<()> {
        self.changed.subscribe()
    }

    /// The name of the member with `id`, which is asked for the first time.
    pub fn get(&self, id: &str) -> Name {
        let mut known = self.known.lock();
        if let Some(name) = known.get(id) {
            return name.clone();
        }
        known.insert(id.to_owned(), Name::Asked);
        // Nobody listens once the session is over.
        let _ = self.asked.send(id.to_owned());
        Name::Asked
    }

    pub fn show(&self, id: &str) -> String {
        self.get(id).show(id)
    }
}

async fn look_up(
    api: Api,
    mut updates: Updates,
    mut wanted: mpsc::UnboundedReceiver<String>,
    known: Arc<Mutex<HashMap<String, Name>>>,
    changed: Arc<watch::Sender<()>>,
) {
    loop {
        let ids = tokio::select! {
            Some(id) = wanted.recv() => vec![id],
            update = updates.next() => match update {
                Some(Update::Event(event)) => match &*event {
                    Event::MemberRenamed(member) | Event::MemberLeft(member) | Event::MemberJoined(member)
                        if known.lock().contains_key(&member.user_id) => vec![member.user_id.clone()],
                    _ => continue,
                },
                // Those that could not be asked for, and those who may have changed theirs unheard.
                Some(Update::Resync) => known.lock().keys().cloned().collect(),
                None => return,
            },
        };
        for user_id in ids {
            let found = api
                .lookup_user(LookupUserRequest {
                    user_id: user_id.clone(),
                })
                .await;
            let name = match found {
                Ok(found) => match found.user.and_then(|user| user.username) {
                    Some(name) => Name::Known(name),
                    None => Name::Unknown,
                },
                Err(error) => {
                    log::debug!("names: {user_id} is not known: {error}");
                    continue;
                }
            };
            let before = known.lock().insert(user_id, name.clone());
            if before != Some(name) {
                changed.send_replace(());
            }
        }
    }
}
