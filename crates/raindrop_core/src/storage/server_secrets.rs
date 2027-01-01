//! What must not leak about each server: its pins, the session, and the keys to what is stored for it.

use std::sync::Arc;

use zeroize::Zeroizing;

use super::{Keystore, KeystoreError};
use crate::net::Fingerprint;

type Result<T> = std::result::Result<T, KeystoreError>;

/// What this device's pushes from a server are encrypted with, and the gateway's token they are addressed to, as
/// registered there.
#[derive(Clone, PartialEq, Eq)]
pub struct PushTarget {
    pub key: Zeroizing<Vec<u8>>,
    pub gateway_token: String,
}

/// Servers are named by the id of the person's account there.
#[derive(Clone)]
pub struct ServerSecrets(Arc<dyn Keystore>);

impl ServerSecrets {
    pub fn new(keystore: Arc<dyn Keystore>) -> Self {
        Self(keystore)
    }

    pub fn fingerprint(&self, server: &str) -> Result<Option<Fingerprint>> {
        let stored = self.0.read(&key(server, "fingerprint"))?;
        Ok(stored.map(|text| Fingerprint::parse(&text)))
    }

    pub fn pin_fingerprint(&self, server: &str, fingerprint: &Fingerprint) -> Result<()> {
        self.0.write(&key(server, "fingerprint"), fingerprint.as_str())
    }

    /// The server's long-lived key, which may vouch for a new certificate.
    pub fn identity_key(&self, server: &str) -> Result<Option<Vec<u8>>> {
        Ok(self.0.read_bytes(&key(server, "identity"))?.map(|key| key.to_vec()))
    }

    pub fn pin_identity_key(&self, server: &str, identity_key: &[u8]) -> Result<()> {
        self.0.write_bytes(&key(server, "identity"), identity_key)
    }

    /// Opens the server's encrypted store. Losing it loses every private key and message kept for the server.
    pub fn store_key(&self, server: &str) -> Result<Option<Zeroizing<[u8; 32]>>> {
        self.0.read_array(&key(server, "dbkey"))
    }

    pub fn save_store_key(&self, server: &str, store_key: &[u8; 32]) -> Result<()> {
        self.0.write_bytes(&key(server, "dbkey"), store_key)
    }

    pub fn delete_store_key(&self, server: &str) -> Result<()> {
        self.0.delete(&key(server, "dbkey"))
    }

    pub fn session_token(&self, server: &str) -> Result<Option<String>> {
        self.0.read(&key(server, "token"))
    }

    pub fn save_session_token(&self, server: &str, token: Option<&str>) -> Result<()> {
        self.0.set(&key(server, "token"), token)
    }

    /// `None` before this device has registered for pushes there.
    pub fn push_target(&self, server: &str) -> Result<Option<PushTarget>> {
        let push_key = self.0.read_bytes(&key(server, "pushkey"))?;
        let token = self.0.read(&key(server, "pushtoken"))?;
        Ok(push_key
            .zip(token)
            .map(|(key, gateway_token)| PushTarget { key, gateway_token }))
    }

    pub fn save_push_target(&self, server: &str, target: Option<&PushTarget>) -> Result<()> {
        self.0
            .set_bytes(&key(server, "pushkey"), target.map(|target| target.key.as_slice()))?;
        self.0.set(
            &key(server, "pushtoken"),
            target.map(|target| target.gateway_token.as_str()),
        )
    }

    /// Forgets everything about the server. Its store is unreadable from then on.
    pub fn forget(&self, server: &str) -> Result<()> {
        for name in ["dbkey", "fingerprint", "identity", "token", "pushkey", "pushtoken"] {
            self.0.delete(&key(server, name))?;
        }
        Ok(())
    }
}

fn key(server: &str, name: &str) -> String {
    format!("server.{server}.{name}")
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::storage::MemoryKeystore;

    #[test]
    fn forgetting_a_server_leaves_the_others_alone() {
        let keystore = Arc::new(MemoryKeystore::default());
        let secrets = ServerSecrets::new(keystore.clone());
        let target = PushTarget {
            key: Zeroizing::new(vec![5; 32]),
            gateway_token: "gateway".into(),
        };
        for server in ["a", "b"] {
            secrets.pin_fingerprint(server, &Fingerprint::parse("AB:CD")).unwrap();
            secrets.pin_identity_key(server, &[4; 65]).unwrap();
            secrets.save_store_key(server, &[1; 32]).unwrap();
            secrets.save_session_token(server, Some("token")).unwrap();
            secrets.save_push_target(server, Some(&target)).unwrap();
        }
        secrets.forget("a").unwrap();
        assert_eq!(keystore.keys().len(), 6);
        assert!(secrets.push_target("a").unwrap().is_none());
        assert!(secrets.push_target("b").unwrap() == Some(target));
        assert_eq!(secrets.fingerprint("b").unwrap(), Some(Fingerprint::parse("abcd")));
        assert_eq!(secrets.store_key("b").unwrap().as_deref(), Some(&[1; 32]));
    }
}
