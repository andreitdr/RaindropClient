//! A device that is lost or stolen: signing it out for good, a new identity on every server, and the ways back in with
//! nothing left but the words or the copy that the person's system kept.

use raindrop_core::{
    identity::{
        ClientIdentity, authenticator, authenticator_id,
        replacement::{Replacement, Status},
        vault::Vault,
    },
    members::Profile,
    person::{Beginning, ReplaceError, cloud::CloudStatus},
    servers::recover::{RecoverError, Stolen, find_stolen},
};
use raindrop_crypto::{
    recovery::RecoveryKey,
    root::{RecoverySeed, RootSecret},
};

use super::*;

type Words = Zeroizing<String>;

/// Somebody new, with their words.
fn somebody() -> (Device, Words) {
    let device = Device::new();
    let words = device.app.shared.identity.create().unwrap();
    (device, words)
}

/// A new identity, as its person has confirmed it.
fn next() -> (ClientIdentity, Words) {
    let key = RecoveryKey::generate();
    let identity = ClientIdentity {
        root: Zeroizing::new(*RootSecret::generate().as_bytes()),
        recovery_seed: Zeroizing::new(*RecoverySeed::from_recovery_key(&key).as_bytes()),
        recovery_updated_at_ms: 1,
        recovery_recipient: Some(*key.recipient().as_bytes()),
        authenticator: Some(authenticator::new_secret()),
    };
    (identity, Zeroizing::new(key.to_words()))
}

impl Device {
    /// Replaces this device's identity, with these old words.
    async fn replaces(&self, words: &Words, next: &ClientIdentity) -> Result<(), ReplaceError> {
        let current = self.app.shared.identity.current().unwrap();
        let beginning = Beginning {
            words: words.clone(),
            next: next.clone(),
            backup_codes: authenticator::new_backup_codes(),
            old_root: Some(current.root.clone()),
            old_authenticator: current.authenticator.clone(),
            code: None,
            vault: Vault::default(),
        };
        self.app.begin_replacing(beginning).await
    }

    /// Goes on with what the words found, on a device that has no identity.
    async fn replaces_stolen(&self, stolen: Stolen, next: &ClientIdentity, code: Option<String>) {
        let beginning = Beginning {
            words: stolen.words,
            next: next.clone(),
            backup_codes: authenticator::new_backup_codes(),
            old_root: stolen.root,
            old_authenticator: None,
            code,
            vault: stolen.vault,
        };
        self.app.begin_replacing(beginning).await.unwrap();
    }

    /// Waits until it is known how replacing went on this server.
    async fn is_at(&self, id: &str, status: Status) {
        until(self.app.shared.replacing.watch(), |current| {
            (current.as_ref()?.servers.get(id) == Some(&status)).then_some(())
        })
        .await;
    }

    /// Waits until the server refuses this device, and returns why.
    async fn is_refused(&self, id: &str) -> String {
        let server = self.app.server(id).unwrap();
        until(server.standing(), |standing| match &standing.connection {
            Connection::SignedOut(error) if !standing.trying => Some(error.code.clone()),
            _ => None,
        })
        .await
    }

    async fn opens(&self, id: &str) -> Arc<OpenServer> {
        let server = self.app.server(id).unwrap();
        until(server.standing(), |standing| match &standing.connection {
            Connection::Open(open) if !standing.trying => Some(open.clone()),
            _ => None,
        })
        .await
    }

    /// Waits until the words can replace the identity on this server, which is set up as housekeeping.
    async fn is_guarded(&self, id: &str) {
        self.ready(id).await;
        let guarded = async || {
            // Another one when the session before it ended.
            let open = self.app.server(id)?.open()?;
            let status = GetRecoveryAuthorityStatusRequest {};
            let status = open.session.api.get_recovery_authority_status(status);
            status.await.ok()?.lookup_id
        };
        let waiting = async {
            while guarded().await.is_none() {
                tokio::time::sleep(Duration::from_millis(20)).await;
            }
        };
        timeout(SOON, waiting).await.expect("the words open something");
    }

    fn install_id(&self) -> String {
        self.app.shared.identity.store().install_id().unwrap()
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn the_owner_keeps_the_account_and_the_thief_loses_it() {
    let Some(server) = RaindropServer::start(&[]) else {
        return;
    };
    let (phone, words) = somebody();
    let id = phone.add(&server, "Home", "alice").await;
    let open = phone.ready(&id).await;
    let profile = Profile {
        picture: None,
        about: "Here for the rain.".into(),
    };
    open.profiles().unwrap().set_own(profile.clone()).await.unwrap();
    // Both paired: the laptop, and the tablet that is stolen while it is unlocked.
    let (laptop, tablet) = (Device::paired_with(&phone).await, Device::paired_with(&phone).await);
    laptop.ready(&id).await;
    tablet.ready(&id).await;
    // All write themselves into the one vault there is, so whoever was overwritten has to do it again.
    let known = async {
        while phone.app.shared.vault.other_devices().unwrap().len() < 2 {
            for device in [&laptop, &tablet, &phone] {
                device.ready(&id).await;
            }
        }
    };
    timeout(SOON, known).await.expect("the phone knows both");
    let user = open.session.user.user_id.clone();

    // Without an authenticator here: the laptop would have to wait for its next code, as the phone has just used one.
    let (mut identity, new_words) = next();
    identity.authenticator = None;
    phone.replaces(&words, &identity).await.unwrap();
    assert!(phone.app.was_replaced());
    phone.is_at(&id, Status::Done).await;
    let journal = phone.app.shared.replacing.current().unwrap();
    assert!(journal.is_finished() && journal.words.is_empty() && journal.old_root.is_none());
    let open = phone.ready(&id).await;
    assert_eq!(open.session.user.user_id, user);
    // Sealed again under the key that comes with the new root.
    let carried = until(open.profiles().unwrap().watch(), |opened| opened.get(&user).cloned());
    assert_eq!(*carried.await, profile);
    assert!(phone.app.shared.vault.other_devices().unwrap().is_empty());

    // The thief: the session is over, and the old root makes no new one.
    assert_eq!(tablet.is_refused(&id).await, "identity_mismatch");
    // So is the laptop, until it is paired again. Then it is the same account.
    assert_eq!(laptop.is_refused(&id).await, "identity_mismatch");
    let shared = &phone.app.shared;
    let payload = PairingPayload {
        identity: (*shared.identity.current().unwrap()).clone(),
        vault: shared.vault.up_to_date().unwrap(),
        sync: None,
    };
    laptop.app.take_pairing(payload).await.unwrap();
    assert_eq!(laptop.ready(&id).await.session.user.user_id, user);
    // The new words are the way back in from here on, and the old ones are nobody's.
    let port = server.address().port();
    assert_eq!(
        find_stolen("127.0.0.1", port, &new_words).await.unwrap().root,
        Some(identity.root)
    );
    assert!(matches!(
        find_stolen("127.0.0.1", port, &words).await,
        Err(RecoverError::NothingThere)
    ));
    phone.app.shared.replacing.dismiss().unwrap();
    assert!(phone.restart().await.app.shared.replacing.current().is_none());
}

#[tokio::test(flavor = "multi_thread")]
async fn words_that_do_not_guard_the_account_are_refused_and_others_can_be_tried() {
    let (Some(home), Some(away)) = (RaindropServer::start(&[]), RaindropServer::start(&[])) else {
        return;
    };
    let nobody = somebody().0;
    let refused = nobody.replaces(&somebody().1, &next().0).await;
    assert!(matches!(refused, Err(ReplaceError::NoServer(_))));
    assert!(nobody.app.shared.replacing.current().is_none() && !nobody.app.was_replaced());

    let (phone, words) = somebody();
    let id = phone.add(&home, "Home", "alice").await;
    let other = phone.add(&away, "Away", "alice").await;
    phone.is_guarded(&id).await;
    phone.is_guarded(&other).await;
    // One that cannot be reached is seen to later.
    drop(away);
    phone.replaces(&next().1, &next().0).await.unwrap();
    phone.is_at(&id, Status::Refused).await;
    // It is signed in to with the old identity all the same, and never told of the new one.
    let open = phone.opens(&id).await;
    assert!(!phone.app.shared.vault.sync(&open.session, false).await.unwrap());
    phone.app.replace_with_words(&id, words).await.unwrap();
    phone.is_at(&id, Status::Done).await;
    phone.ready(&id).await;

    let phone = phone.restart().await;
    let journal = phone.app.shared.replacing.current().unwrap();
    assert_eq!(journal.servers[&other], Status::Pending);
    assert_eq!(journal.words.len(), 2, "the server that is left may need either");
    phone.app.remove(&other, Removal::Here).await.unwrap();
    assert!(phone.app.shared.replacing.current().unwrap().is_finished());
}

#[tokio::test(flavor = "multi_thread")]
async fn an_answer_that_was_lost_is_found_out_about() {
    let Some(server) = RaindropServer::start(&[]) else {
        return;
    };
    let (phone, words) = somebody();
    let id = phone.add(&server, "Home", "alice").await;
    phone.is_guarded(&id).await;
    let user = phone.ready(&id).await.session.user.user_id.clone();
    let mut identity = next().0;
    identity.authenticator = None;
    // It has made its next key by now, and been told no.
    phone.replaces(&next().1, &identity).await.unwrap();
    phone.is_at(&id, Status::Refused).await;
    let phone = phone.close().await;
    let before = phone.copy();

    let phone = phone.start();
    phone.app.replace_with_words(&id, words.clone()).await.unwrap();
    phone.is_at(&id, Status::Done).await;
    let device = device_ids(&*phone.ready(&id).await).await;
    drop(phone.close().await);

    // As if the yes had never arrived: the server has the new identity, and the phone does not know.
    let phone = before.start();
    phone.app.replace_with_words(&id, words).await.unwrap();
    phone.is_at(&id, Status::Done).await;
    let open = phone.ready(&id).await;
    assert_eq!(open.session.user.user_id, user);
    assert_eq!(
        device_ids(&open).await,
        device,
        "with the key it had made, not one more"
    );

    // Nor does it when the app closed before it wrote that down.
    let finished = phone.app.shared.replacing.current().unwrap();
    let pending = Replacement {
        servers: [(id.clone(), Status::Pending)].into(),
        words: vec![next().1],
        ..(*finished).clone()
    };
    phone.app.shared.replacing.begin(pending).unwrap();
    let phone = phone.restart().await;
    phone.is_at(&id, Status::Done).await;
    assert_eq!(device_ids(&*phone.ready(&id).await).await, device);
}

async fn device_ids(open: &OpenServer) -> Vec<String> {
    let request = ListDevicesRequest {
        user_ids: vec![open.session.user.user_id.clone()],
    };
    let users = open.session.api.list_devices(request).await.unwrap().users;
    let devices = users.into_iter().flat_map(|user| user.devices);
    devices.map(|device| device.device_id).collect()
}

#[tokio::test(flavor = "multi_thread")]
async fn with_no_device_left_the_words_are_enough() {
    let (Some(home), Some(away)) = (RaindropServer::start(&[]), RaindropServer::start(&[])) else {
        return;
    };
    let (phone, words) = somebody();
    let id = phone.add(&home, "Home", "alice").await;
    let other = phone.add(&away, "Away", "alice").await;
    let open = phone.ready(&id).await;
    phone.ready(&other).await;
    let codes = authenticator::new_backup_codes();
    phone
        .app
        .set_authenticator(authenticator::new_secret(), &codes)
        .await
        .unwrap();
    phone.is_guarded(&id).await;
    phone.is_guarded(&other).await;
    phone.app.sync_all().await;

    let port = home.address().port();
    let stolen = find_stolen("127.0.0.1", port, &words).await.unwrap();
    assert!(stolen.root.is_some());
    assert_eq!(
        stolen
            .others()
            .iter()
            .map(|server| server.name.as_str())
            .collect::<Vec<_>>(),
        ["Away"]
    );
    // The thief overwrites both copies. Who the account is, only the authority says, and that stays.
    let lookup_id = RecoverySeed::from_recovery_key(&RecoveryKey::from_words(&words).unwrap())
        .lookup_id(&open.session.server_key)
        .unwrap();
    let junk = PutIdentityVaultRequest {
        lookup_id,
        sealed_root: vec![1; 80],
        vault: vec![2; 80],
    };
    open.session.api.put_identity_vault(junk).await.unwrap();
    let bare = find_stolen("127.0.0.1", port, &words).await.unwrap();
    assert!(bare.root.is_none() && bare.others().is_empty());
    let both = stolen
        .keep(&[format!("127.0.0.1:{}", away.address().port())].into())
        .await
        .unwrap();
    assert_eq!(both.vault.servers.len(), 2);
    drop(both);

    let fresh = Device::new();
    let (identity, _) = next();
    let kept = bare.keep(&Default::default()).await.unwrap();
    fresh.replaces_stolen(kept, &identity, Some(codes[0].clone())).await;
    fresh.is_at(&id, Status::Done).await;
    let open = fresh.ready(&id).await;
    let status = open
        .session
        .api
        .get_authenticator_status(GetAuthenticatorStatusRequest {});
    assert!(status.await.unwrap().enabled);
    let entry = fresh.app.shared.vault.current().authenticator_id;
    assert_eq!(entry, authenticator_id(identity.authenticator.as_ref().unwrap()));
    assert_eq!(fresh.app.shared.identity.current().unwrap().root, identity.root);
    assert_eq!(phone.is_refused(&id).await, "identity_mismatch");
}

#[tokio::test(flavor = "multi_thread")]
async fn a_lost_device_is_signed_out_and_kept_out() {
    let Some(server) = RaindropServer::start(&[]) else {
        return;
    };
    let (laptop, _) = somebody();
    let id = laptop.add(&server, "Home", "alice").await;
    let open = laptop.ready(&id).await;
    let phone = Device::paired_with(&laptop).await;
    let phones = phone.ready(&id).await;
    // The phone writes down which device it is there a moment after it is ready.
    let knows_the_phone = async {
        let (own, theirs) = (&laptop.app.shared.vault, &phone.app.shared.vault);
        while (own.current().devices.get(&phone.install_id())).is_none_or(|device| device.device_ids.is_empty()) {
            theirs.sync(&phones.session, false).await.unwrap();
            own.sync(&open.session, false).await.unwrap();
        }
    };
    timeout(SOON, knows_the_phone).await.unwrap();
    let codes = authenticator::new_backup_codes();
    let set = laptop.app.set_authenticator(authenticator::new_secret(), &codes);
    set.await.unwrap();

    let results = laptop.app.remove_lost(Some(phone.install_id())).await.unwrap();
    let done = results[0].done.as_ref().unwrap();
    assert_eq!((done.devices, done.unidentified), (1, 0));
    assert!(laptop.app.shared.vault.other_devices().unwrap().is_empty());
    phone.is_refused(&id).await;
    // It adds itself back with what it knows of the authenticator.
    let lost = &laptop.app.shared.lost;
    assert!(lost.pending().unwrap().servers.contains(&id) && lost.new_authenticator().is_none());
    let phones = phone.app.server(&id).unwrap();
    assert!(phones.start_over().await.is_err());
    let answers = Answers {
        authenticator_code: Some(&codes[0]),
        ..Default::default()
    };
    phones.sign_in(answers).await.unwrap();
    let listed = async || {
        let user_ids = vec![open.session.user.user_id.clone()];
        let users = open.session.api.list_devices(ListDevicesRequest { user_ids });
        users.await.unwrap().users[0].devices.len()
    };
    assert_eq!(listed().await, 2);

    let new_codes = authenticator::new_backup_codes();
    let results = laptop
        .app
        .lock_out(authenticator::new_secret(), &new_codes)
        .await
        .unwrap();
    // Nobody in the vault says which one it is by now.
    assert_eq!(results[0].done.as_ref().unwrap().unidentified, 1);
    assert!(lost.pending().is_none());
    let results = laptop.app.remove_lost(None).await.unwrap();
    assert_eq!(results[0].done.as_ref().unwrap().devices, 1);
    let results = laptop
        .app
        .lock_out(authenticator::new_secret(), &new_codes)
        .await
        .unwrap();
    assert!(results[0].done.is_ok());
    assert_eq!(listed().await, 1);
    phone.is_refused(&id).await;
    assert!(phones.start_over().await.is_err());
    let answers = Answers {
        authenticator_code: Some(&codes[1]),
        ..Default::default()
    };
    assert!(
        phones.sign_in(answers).await.is_err(),
        "the codes it knows are good no more"
    );
}

#[tokio::test(flavor = "multi_thread")]
async fn a_copy_in_the_cloud_brings_the_person_back_and_goes_with_their_identity() {
    let Some(server) = RaindropServer::start(&[]) else {
        return;
    };
    let (phone, words) = somebody();
    let id = phone.add(&server, "Home", "alice").await;
    phone.ready(&id).await;
    let cloud = &phone.app.shared.cloud;
    assert_eq!(cloud.look().await, CloudStatus::Off);
    assert!(cloud.restorable().await.is_none());
    assert_eq!(cloud.turn_on().await, CloudStatus::On);

    let new = Device::with(phone.cloud.clone());
    assert_eq!(new.app.shared.cloud.look().await, CloudStatus::OtherIdentity);
    let copy = new.app.shared.cloud.restorable().await.unwrap();
    new.app.restore(copy).await.unwrap();
    new.ready(&id).await;
    assert_eq!(new.app.shared.cloud.look().await, CloudStatus::On);

    phone.replaces(&words, &next().0).await.unwrap();
    assert!(phone.cloud.0.lock().is_none(), "it was of the old one");
    assert_eq!(cloud.look().await, CloudStatus::Off);
    phone.is_at(&id, Status::Done).await;
    assert_eq!(cloud.turn_on().await, CloudStatus::On);
    assert_eq!(cloud.turn_off().await, CloudStatus::Off);
}
