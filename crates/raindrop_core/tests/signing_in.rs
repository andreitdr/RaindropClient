//! Signing in to a real server: with a device's key, on several devices, and by every way back in.

use std::{
    sync::Arc,
    time::{Duration, SystemTime},
};

use raindrop_core::{
    identity::{ClientIdentity, IdentityKeeper, IdentityStore, authenticator},
    net::{Api, Fingerprint, ServerChannel},
    servers::{
        ClaimCode,
        sign_in::{Account, Answers, SignInError, account_id},
        trust,
    },
    storage::{CryptoStore, CryptoStores, MemoryKeystore, ServerSecrets},
};
use raindrop_crypto::{
    CryptoError,
    recovery::RecoveryKey,
    root::{RecoverySeed, RootSecret},
};
use raindrop_proto::v1::*;
use raindrop_testing::RaindropServer;
use tempfile::TempDir;
use zeroize::Zeroizing;

struct Device {
    store: CryptoStore,
    _folder: TempDir,
}

/// One with nothing on it.
fn device() -> Device {
    let folder = tempfile::tempdir().unwrap();
    let secrets = ServerSecrets::new(Arc::new(MemoryKeystore::default()));
    let stores = CryptoStores::new(folder.path(), secrets);
    Device {
        store: stores.open("0f8fad5b-d9cb-469f-a165-70867728950e").unwrap(),
        _folder: folder,
    }
}

/// Somebody new, and their 24 words.
fn person() -> (ClientIdentity, Zeroizing<String>) {
    let keeper = IdentityKeeper::open(IdentityStore::new(Arc::new(MemoryKeystore::default()))).unwrap();
    let words = keeper.create().unwrap();
    ((*keeper.current().unwrap()).clone(), words)
}

fn holding(identity: &ClientIdentity, authenticator: &[u8]) -> ClientIdentity {
    ClientIdentity {
        authenticator: Some(Zeroizing::new(authenticator.to_vec())),
        ..identity.clone()
    }
}

struct Visit {
    server: RaindropServer,
    channel: ServerChannel,
    api: Api,
    key: Vec<u8>,
}

impl Visit {
    async fn start(settings: &[(&str, &str)]) -> Option<Self> {
        let server = RaindropServer::start(settings)?;
        let address = server.address();
        let channel = ServerChannel::new(address.ip().to_string(), address.port(), None);
        let api = Api::anonymous(channel.clone());
        let info = api.get_server_info(GetServerInfoRequest {}).await.unwrap();
        assert!(trust::is_consistent(&info, &channel.pinner().presented().unwrap()));
        Some(Self {
            server,
            channel,
            api,
            key: info.identity_key.unwrap(),
        })
    }

    fn account<'a>(&'a self, device: &'a Device, identity: &'a ClientIdentity) -> Account<'a> {
        Account {
            api: &self.api,
            store: &device.store,
            identity,
            server_key: &self.key,
            id: None,
        }
    }

    async fn sign_in(&self, device: &Device, identity: &ClientIdentity) -> Result<Session, SignInError> {
        self.account(device, identity).sign_in(Answers::default()).await
    }

    async fn sign_up(&self, device: &Device, identity: &ClientIdentity, username: &str) -> Session {
        let answers = Answers {
            username: Some(username),
            ..Default::default()
        };
        self.account(device, identity).sign_in(answers).await.unwrap()
    }

    async fn with_code(&self, device: &Device, identity: &ClientIdentity, code: &str) -> Result<Session, SignInError> {
        let answers = Answers {
            authenticator_code: Some(code),
            ..Default::default()
        };
        self.account(device, identity).sign_in(answers).await
    }

    async fn enrol(&self, session: &Session, secret: &[u8], backup_codes: Vec<String>) {
        let request = EnrollAuthenticatorRequest {
            secret: secret.to_vec(),
            code: authenticator::code(secret, SystemTime::now()),
            backup_codes,
        };
        let api = self.api.signed_in(&session.token);
        api.enroll_authenticator(request).await.unwrap();
    }
}

fn user(session: &Session) -> &UserProfile {
    session.user.as_ref().unwrap()
}

fn refusal<T>(result: Result<T, SignInError>) -> String {
    match result {
        Err(SignInError::Api(error)) => error.code,
        Err(other) => panic!("{other}"),
        Ok(_) => "none".into(),
    }
}

#[tokio::test]
async fn a_person_signs_in_from_two_devices_with_no_password() {
    let Some(visit) = Visit::start(&[]).await else { return };
    let (alice, _) = person();
    let id = account_id(&alice.root, &visit.key).unwrap();
    let status = || visit.api.get_user_status(GetUserStatusRequest { user_id: id.clone() });
    assert_eq!(status().await.unwrap().state(), UserState::Unregistered);

    let phone = device();
    let first = visit.sign_up(&phone, &alice, "alice").await;
    assert_eq!((&user(&first).user_id, user(&first).username.as_str()), (&id, "alice"));
    assert_eq!(status().await.unwrap().state(), UserState::Active);

    // A session that is over is simply signed in again; nothing is asked.
    let over = visit.api.signed_in(&first.token);
    over.logout(LogoutRequest {}).await.unwrap();
    assert_eq!(over.get_me(GetMeRequest {}).await.unwrap_err().code, "invalid_session");
    let again = visit.sign_in(&phone, &alice).await.unwrap();

    // A second device holds the same root and nothing else of the first.
    let laptop = device();
    let second = visit.sign_in(&laptop, &alice).await.unwrap();
    assert_eq!(user(&second).user_id, id);
    for session in [&again, &second] {
        let me = visit
            .api
            .signed_in(&session.token)
            .get_me(GetMeRequest {})
            .await
            .unwrap();
        assert_eq!(me.user.unwrap().user_id, id);
    }
    let request = ListDevicesRequest {
        user_ids: vec![id.clone()],
    };
    let listed = visit.api.signed_in(&second.token).list_devices(request).await.unwrap();
    assert_eq!(listed.users[0].devices.len(), 2);

    // Somebody else's root is another account.
    let (mallory, _) = person();
    assert_ne!(account_id(&mallory.root, &visit.key).unwrap(), id);
    assert_eq!(refusal(visit.sign_in(&device(), &mallory).await), "invalid_username");
}

#[tokio::test]
async fn a_renewed_certificate_is_followed_and_a_stranger_is_not() {
    let Some(mut visit) = Visit::start(&[]).await else {
        return;
    };
    let (host, port) = (visit.channel.host().to_owned(), visit.channel.port());
    let first = visit.channel.pinner().presented().unwrap();
    let secrets = ServerSecrets::new(Arc::new(MemoryKeystore::default()));
    secrets.pin_fingerprint("home", &first).unwrap();
    let ask = async |pinned: Fingerprint| {
        let api = Api::anonymous(ServerChannel::new(host.as_str(), port, Some(pinned)));
        api.get_server_info(GetServerInfoRequest {}).await
    };
    let info = ask(first.clone()).await.unwrap();

    visit.server.renew_certificate();
    assert!(ask(first.clone()).await.unwrap_err().is_certificate_mismatch());
    // Without the server's key nothing vouches for the new one, and neither does another key.
    let follow = || trust::follow_certificate_change("home", &host, port, &secrets);
    assert!(follow().await.unwrap_err().is_certificate_mismatch());
    let mut other = visit.key.clone();
    other[40] ^= 1;
    secrets.pin_identity_key("home", &other).unwrap();
    assert!(follow().await.unwrap_err().is_certificate_mismatch());
    assert_eq!(secrets.fingerprint("home").unwrap(), Some(first.clone()));

    secrets.forget("home").unwrap();
    trust::pin_identity_if_missing("home", &info, &first, &secrets).unwrap();
    let renewed = follow().await.unwrap();
    assert_ne!(renewed, first);
    assert_eq!(secrets.fingerprint("home").unwrap(), Some(renewed.clone()));
    assert!(ask(renewed).await.is_ok());
}

#[tokio::test]
async fn the_words_bring_the_identity_back_and_the_authenticator_guards_it() {
    let Some(visit) = Visit::start(&[]).await else { return };
    let (bob, words) = person();
    let session = visit.sign_up(&device(), &bob, "bob").await;
    let (seed, root) = (
        RecoverySeed::from_bytes(bob.recovery_seed.as_slice()).unwrap(),
        RootSecret::from_bytes(bob.root.as_slice()).unwrap(),
    );
    let stored = PutIdentityVaultRequest {
        lookup_id: seed.lookup_id(&visit.key).unwrap(),
        sealed_root: seed.seal_root(&visit.key, &root).unwrap(),
        vault: root.seal_vault(&visit.key, b"servers").unwrap(),
    };
    let api = visit.api.signed_in(&session.token);
    api.put_identity_vault(stored).await.unwrap();
    let (secret, backup_codes) = (authenticator::new_secret(), authenticator::new_backup_codes());
    visit.enrol(&session, &secret, backup_codes.clone()).await;

    // Every device is lost. A new one has the 24 words and the address.
    let seed = RecoverySeed::from_recovery_key(&RecoveryKey::from_words(&words).unwrap());
    let sealed_root = |seed: &RecoverySeed| GetSealedRootRequest {
        lookup_id: seed.lookup_id(&visit.key).unwrap(),
    };
    let sealed = visit.api.get_sealed_root(sealed_root(&seed)).await.unwrap();
    let root = seed.open_root(&visit.key, &sealed.sealed_root).unwrap();
    assert_eq!(
        root.open_vault(&visit.key, &sealed.vault).unwrap().as_slice(),
        b"servers"
    );
    let recovered = ClientIdentity {
        root: Zeroizing::new(*root.as_bytes()),
        ..bob.clone()
    };

    // The words alone are not the account.
    let tablet = device();
    assert_eq!(
        refusal(visit.sign_in(&tablet, &recovered).await),
        "authenticator_required"
    );
    let wrong = visit.with_code(&tablet, &recovered, "000000").await;
    assert_eq!(refusal(wrong), "invalid_authenticator_code");
    // A backup code stands in for the authenticator, once.
    let back = visit.with_code(&tablet, &recovered, &backup_codes[0]).await.unwrap();
    assert_eq!(user(&back).user_id, user(&session).user_id);
    let status = visit.api.signed_in(&back.token);
    let status = status
        .get_authenticator_status(GetAuthenticatorStatusRequest {})
        .await
        .unwrap();
    assert_eq!((status.enabled, status.backup_codes_left), (true, 9));

    // Other words find nothing, and open nothing.
    let other = RecoverySeed::from_recovery_key(&RecoveryKey::generate());
    let nothing = visit.api.get_sealed_root(sealed_root(&other)).await.unwrap_err();
    assert_eq!(nothing.code, "vault_not_found");
    let locked = other.open_root(&visit.key, &sealed.sealed_root);
    assert!(matches!(locked, Err(CryptoError::BackupLocked)));

    // A paired device holds the secret. Enrolling may have spent the code of these 30 seconds: it waits for the next.
    let paired = visit.sign_in(&device(), &holding(&bob, &secret)).await.unwrap();
    assert_eq!(user(&paired).user_id, user(&session).user_id);
}

#[tokio::test]
async fn without_any_code_the_words_get_in_after_a_wait_that_a_device_can_stop() {
    // About nine seconds, where a week is usual.
    let Some(visit) = Visit::start(&[("recoveryWaitDays", "0.0001")]).await else {
        return;
    };
    let (dana, _) = person();
    let session = visit.sign_up(&device(), &dana, "dana").await;
    visit.enrol(&session, &authenticator::new_secret(), vec![]).await;
    let api = visit.api.signed_in(&session.token);
    let waiting = async || {
        api.get_recovery_status(GetRecoveryStatusRequest {})
            .await
            .unwrap()
            .recoveries
            .len()
    };

    // Somebody else has the words and starts a wait; Dana's phone sees it and stops it.
    let thief = device();
    assert_eq!(refusal(visit.sign_in(&thief, &dana).await), "authenticator_required");
    visit.account(&thief, &dana).request_recovery().await.unwrap();
    assert_eq!(waiting().await, 1);
    let cancelled = api.cancel_recovery(CancelRecoveryRequest {}).await.unwrap();
    assert_eq!((cancelled.cancelled, waiting().await), (1, 0));

    // Dana herself, on a new device: the wait runs its course.
    let tablet = device();
    assert_eq!(refusal(visit.sign_in(&tablet, &dana).await), "authenticator_required");
    let ends = visit.account(&tablet, &dana).request_recovery().await.unwrap();
    let asked_again = visit.account(&tablet, &dana).request_recovery().await.unwrap();
    assert_eq!(asked_again, ends, "asking again does not start it over");
    assert_eq!(refusal(visit.sign_in(&tablet, &dana).await), "recovery_pending");
    let left = ends.duration_since(SystemTime::now()).unwrap_or_default();
    tokio::time::sleep(left + Duration::from_secs(1)).await;
    let back = visit.sign_in(&tablet, &dana).await.unwrap();
    assert_eq!(user(&back).user_id, user(&session).user_id);

    // The one that was stopped never gets in without a code.
    assert_eq!(refusal(visit.sign_in(&thief, &dana).await), "recovery_cancelled");
}

#[tokio::test]
async fn a_claim_code_hands_an_account_to_a_new_identity() {
    let Some(mut visit) = Visit::start(&[]).await else {
        return;
    };
    let (lost, _) = person();
    let account = user(&visit.sign_up(&device(), &lost, "erin").await).user_id.clone();
    visit.server.type_line("reclaim erin", "Type 'yes'");
    let line = visit.server.type_line("yes", "RDC1-").expect("a claim code");
    let claim = ClaimCode::parse(&line).expect("one that this app reads");
    assert_eq!(claim.account_id, account);

    let (new, _) = person();
    let laptop = device();
    let mut taking = visit.account(&laptop, &new);
    taking.id = Some(&claim.account_id);
    let answers = Answers {
        claim_code: Some(&claim.text),
        ..Default::default()
    };
    let session = taking.sign_in(answers).await.unwrap();
    assert_eq!(
        (user(&session).user_id.as_str(), user(&session).username.as_str()),
        (account.as_str(), "erin")
    );
    // From then on it signs in like any other, and the old identity does not.
    assert!(taking.sign_in(Answers::default()).await.is_ok());
    assert_ne!(refusal(visit.sign_in(&device(), &lost).await), "none");
}
