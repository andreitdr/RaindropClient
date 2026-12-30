//! Pushes to a phone whose app does not run.
//!
//! Each server names the gateway it pushes through, which has what Apple and Google ask for. This device gives its token
//! there, and the server only what the gateway made of it, together with a key that the pushes are encrypted with. So
//! the server never learns the phone's token, and the gateway never what a push says.

use std::sync::Arc;

use hyper::Uri;
use raindrop_proto::v1::{PushPlatform, RegisterPushTargetRequest};
use serde_json::{Value, json};
use zeroize::Zeroizing;

use crate::{
    net::post_json,
    random,
    servers::ServerSession,
    storage::{KeystoreError, PushTarget, ServerSecrets, blocking},
};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum PushService {
    Apple,
    Google,
}

/// Where the system's pushes reach this app.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PushToken {
    pub service: PushService,
    pub token: String,
    /// The app, as the service knows it.
    pub app: String,
}

pub struct Pushes(ServerSecrets);

impl Pushes {
    pub(crate) fn new(secrets: ServerSecrets) -> Self {
        Self(secrets)
    }

    /// Has the server push to this device. `with_key` hands the key to whatever shows the pushes, before the first can
    /// come. `Ok(false)` when the server does not push.
    pub async fn register(
        &self,
        session: &Arc<ServerSession>,
        token: &PushToken,
        with_key: impl FnOnce(&[u8]) + Send,
    ) -> Result<bool, String> {
        let Some(named) = &session.info.push_gateway_url else {
            return Ok(false);
        };
        let gateway = gateway(named).ok_or_else(|| format!("{named} is no push gateway"))?;
        let id = session.server.id.clone();
        let (secrets, server) = (self.0.clone(), id.clone());
        let kept = blocking(move || secrets.push_target(&server)).await.map_err(text)?;
        // The same as before, so that pushes on their way can still be read.
        let key = kept.map_or_else(|| Zeroizing::new(random::secret::<32>().to_vec()), |target| target.key);
        let gateway_token = give_token(&gateway, token).await?;
        with_key(&key);
        let platform = match token.service {
            PushService::Apple => PushPlatform::Apns,
            PushService::Google => PushPlatform::Fcm,
        };
        let request = RegisterPushTargetRequest {
            platform: platform.into(),
            gateway_token: gateway_token.clone(),
            payload_key: key.to_vec(),
            tag: id.clone(),
        };
        session.api.register_push_target(request).await.map_err(text)?;
        let (secrets, target) = (self.0.clone(), PushTarget { key, gateway_token });
        let saved: Result<(), KeystoreError> = blocking(move || secrets.save_push_target(&id, Some(&target))).await;
        saved.map_err(text)?;
        Ok(true)
    }
}

/// Where to give the token. A gateway without TLS is none, as everybody on the way could read it.
fn gateway(named: &str) -> Option<String> {
    let uri: Uri = named.trim().parse().ok()?;
    let host = uri.authority().filter(|host| !host.host().is_empty())?;
    let folder = uri.path().trim_end_matches('/');
    (uri.scheme_str() == Some("https")).then(|| format!("https://{host}{folder}/v1/register"))
}

async fn give_token(gateway: &str, token: &PushToken) -> Result<String, String> {
    let platform = match token.service {
        PushService::Apple => "apns",
        PushService::Google => "fcm",
    };
    let body = json!({ "platform": platform, "platform_token": token.token, "app_id": token.app });
    let answer = post_json(gateway, body.to_string()).await?;
    if answer.status != 200 {
        return Err(format!("the push gateway answered {}", answer.status));
    }
    let answer: Value = serde_json::from_slice(&answer.body).map_err(text)?;
    let given = answer["gateway_token"].as_str().filter(|given| !given.is_empty());
    given
        .map(str::to_owned)
        .ok_or_else(|| "the push gateway gave no token".into())
}

fn text(error: impl std::fmt::Display) -> String {
    error.to_string()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_an_address_with_tls_is_a_gateway() {
        let of = |named: &str| gateway(named);
        assert_eq!(
            of("https://push.example.com").unwrap(),
            "https://push.example.com/v1/register"
        );
        assert_eq!(
            of(" https://example.com:8443/push/ ").unwrap(),
            "https://example.com:8443/push/v1/register"
        );
        for named in ["http://push.example.com", "push.example.com", "", "https://"] {
            assert_eq!(of(named), None, "{named}");
        }
    }
}
