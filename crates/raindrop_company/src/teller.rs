//! Somebody who does what whoever tries an app asks of them in #general, for what is seldom seen: a conversation of many
//! pages, a contact whose key has changed, and a server that is gone.

use std::{collections::HashSet, net::SocketAddr, sync::Arc, time::Duration};

use raindrop_core::{
    app::Raindrop,
    chat::Chat,
    device_sync::finding::NoDiscovery,
    identity::{ClientIdentity, replacement::Status, vault::Vault},
    person::Beginning,
    servers::OpenServer,
    voice::CallHost,
};
use raindrop_crypto::{
    recovery::RecoveryKey,
    root::{RecoverySeed, RootSecret},
};
use raindrop_proto::v1::GetRecoveryAuthorityStatusRequest;
use tempfile::TempDir;
use tokio::time::sleep;
use zeroize::Zeroizing;

use crate::{general, is_open, say, sign_up, start, until};

/// What to ask for: a story of more pages than are read back one by one,
pub const STORY: &str = "Tell me a story.";
pub const LINES: usize = 240;
/// a message after they have replaced their identity,
pub const ANOTHER_KEY: &str = "Show me another key.";
/// and an end to it.
pub const GOOD_NIGHT: &str = "Good night.";

pub(crate) const DORA: &str = "dora";

/// Dora.
pub struct Teller {
    app: Raindrop,
    words: Zeroizing<String>,
    open: Arc<OpenServer>,
    _folder: TempDir,
}

impl Teller {
    pub async fn come(server: SocketAddr) -> Self {
        let folder = tempfile::tempdir().expect("a folder");
        let app = start(&folder, "linux", "Laptop", Arc::new(NoDiscovery), CallHost::silent());
        let words = app.shared.identity.create().expect("an identity");
        let open = sign_up(&app, server, DORA).await;
        Self {
            app,
            words,
            open,
            _folder: folder,
        }
    }

    /// Does what is asked for, until somebody says good night.
    pub async fn listen(mut self) {
        let mut heard = HashSet::new();
        let mut chat = self.chat().await;
        loop {
            let asked = chat.timeline().borrow().ready().and_then(|timeline| {
                let mut messages = timeline.messages.iter().filter(|message| !heard.contains(&message.id));
                messages.find_map(|message| {
                    let asked = message
                        .text()
                        .filter(|text| [STORY, ANOTHER_KEY, GOOD_NIGHT].contains(text))?;
                    Some((message.id.clone(), asked.to_owned()))
                })
            });
            let Some((id, asked)) = asked else {
                sleep(Duration::from_millis(100)).await;
                continue;
            };
            heard.insert(id);
            match asked.as_str() {
                STORY => {
                    for number in 1..=LINES {
                        say(&chat, &format!("Line {number} of a long story.")).await;
                    }
                }
                ANOTHER_KEY => {
                    self.replaces_identity().await;
                    chat = self.chat().await;
                    say(&chat, "It is still me.").await;
                }
                _ => {
                    say(&chat, "Sleep well.").await;
                    return;
                }
            }
        }
    }

    async fn chat(&self) -> Chat {
        self.open.chat(&general(&self.open).await)
    }

    async fn replaces_identity(&mut self) {
        // The words can do so once the server has been given what they open, which is housekeeping.
        let is_guarded = async || {
            let api = &self.open.session.api;
            let status = api.get_recovery_authority_status(GetRecoveryAuthorityStatusRequest {});
            status.await.expect("the server answers").lookup_id.is_some()
        };
        while !is_guarded().await {
            sleep(Duration::from_millis(50)).await;
        }
        let key = RecoveryKey::generate();
        let next = ClientIdentity {
            root: Zeroizing::new(*RootSecret::generate().as_bytes()),
            recovery_seed: Zeroizing::new(*RecoverySeed::from_recovery_key(&key).as_bytes()),
            recovery_updated_at_ms: 1,
            recovery_recipient: Some(*key.recipient().as_bytes()),
            authenticator: None,
        };
        let current = self.app.shared.identity.current().expect("the identity");
        let beginning = Beginning {
            words: std::mem::replace(&mut self.words, Zeroizing::new(key.to_words())),
            next,
            backup_codes: Vec::new(),
            old_root: Some(current.root.clone()),
            old_authenticator: None,
            code: None,
            vault: Vault::default(),
        };
        let id = self.open.session.server.id.clone();
        self.app.begin_replacing(beginning).await.expect("another identity");
        until(self.app.shared.replacing.watch(), |replacement| {
            (replacement.as_ref()?.servers.get(&id) == Some(&Status::Done)).then_some(())
        })
        .await;
        self.open = is_open(&self.app, &id).await;
    }
}
