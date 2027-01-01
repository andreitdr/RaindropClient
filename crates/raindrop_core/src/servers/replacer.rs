//! Puts the person's new identity in the old one's place on one server, and signs this device in with it.
//!
//! The account's recovery authority approves it, opened with the old words. An account that never had one is given it
//! first, through this device's old place on the account. The new device key is *staged* beside the old one until the
//! server has said yes. When its answer was lost, signing in with the staged key is how the next try finds out which it
//! was.

use raindrop_crypto::{
    CryptoError, DeviceIdentity, Session as Store,
    authority::{self, RecoveryRecipient},
    profile::{open_profile, seal_profile},
    recovery::RecoveryKey,
    root::{RecoverySeed, RootSecret},
};
use raindrop_proto::v1::{
    GetProfilesRequest, GetRecoveryAuthorityRequest, GetServerInfoRequest, IdentityReplacement,
    PutRecoveryAuthorityRequest, RecoveryAuthority, Session, SetProfileRequest,
};
use zeroize::Zeroizing;

use super::{
    capabilities, device,
    sign_in::{Account, Answers, SignInError, new_id, with_authenticator_code},
};
use crate::{
    identity::{
        Secret,
        replacement::{Replacement, Status},
    },
    net::Api,
    storage::CryptoStore,
};

type Result<T> = std::result::Result<T, SignInError>;

pub(super) struct Outcome {
    pub status: Status,
    /// `None` when the server stays with the old identity.
    pub session: Option<Session>,
    /// Whether the server has the new authenticator, or needs none.
    pub is_enrolled: bool,
}

impl From<Status> for Outcome {
    fn from(status: Status) -> Self {
        Self {
            status,
            session: None,
            is_enrolled: true,
        }
    }
}

pub(super) struct Replacer<'a> {
    pub api: &'a Api,
    pub store: &'a CryptoStore,
    pub server_key: &'a [u8],
    /// The account.
    pub id: &'a str,
    pub replacement: &'a Replacement,
    pub typed_code: Option<&'a str>,
}

/// The account's authority, and which of the old words open it.
struct Approval {
    words: Zeroizing<String>,
    authority: RecoveryAuthority,
}

impl Replacer<'_> {
    /// Fails with what has to be tried again: no connection, or a server that wants a code from the old authenticator.
    pub async fn run(&self) -> Result<Outcome> {
        let info = self.api.get_server_info(GetServerInfoRequest {}).await?;
        let offers = |capability: &str| info.capabilities.iter().any(|offered| offered == capability);
        if !offers(capabilities::IDENTITY_REPLACEMENT) {
            return Ok(Status::Unsupported.into());
        }
        let has_profiles = offers(capabilities::PROFILES);
        if let Some(landed) = self.sign_in_if_replaced().await? {
            return self.finish(landed, has_profiles).await;
        }
        let approval = match self.find_authority().await? {
            Some(found) => Some(found),
            None => self.give_authority().await?,
        };
        let Some(approval) = approval else {
            return Ok(Status::Refused.into());
        };
        match self.replace(&approval).await {
            Ok(session) => self.finish(session, has_profiles).await,
            Err(SignInError::Api(error)) if error.is("invalid_replacement") => Ok(Status::Refused.into()),
            Err(SignInError::Crypto(CryptoError::BackupLocked)) => Ok(Status::Refused.into()),
            Err(error) => Err(error),
        }
    }

    async fn replace(&self, approval: &Approval) -> Result<Session> {
        let next = &self.replacement.next;
        let device = self.stage(&next.root).await?;
        let recipient = next.recovery_recipient.unwrap_or_default();
        let next_authority = self.new_authority(&recipient, &next.recovery_seed)?;
        let words = RecoveryKey::from_words(&approval.words)?;
        let approve = |nonce: &[u8]| {
            let replacing = authority::Replacement {
                server_key: self.server_key,
                user_id: self.id,
                nonce,
                certificate: &device.certificate,
                next: &next_authority,
            };
            let current = &approval.authority;
            let signature = words.sign_replacement(&current.public_key, &current.sealed_key, &replacing)?;
            Ok(Some(IdentityReplacement {
                signature,
                next: Some(device::written(&next_authority)),
            }))
        };
        self.with_old_code(async |code| {
            let account = self.account();
            account.sign_in_staged(&device, code, approve).await
        })
        .await
    }

    fn account(&self) -> Account<'_> {
        Account {
            api: self.api,
            store: self.store,
            identity: &self.replacement.next,
            server_key: self.server_key,
            id: Some(self.id),
        }
    }

    async fn device(&self) -> Result<Option<DeviceIdentity>> {
        Ok(device::keys(self.store).await?)
    }

    async fn stage(&self, root: &Secret) -> Result<DeviceIdentity> {
        let root = RootSecret::from_bytes(root.as_slice())?;
        let (server_key, id) = (self.server_key.to_vec(), self.id.to_owned());
        let staged = self
            .store
            .run(move |store| store.stage_identity_from_root_for(&root, &server_key, &id, &new_id()));
        Ok(staged.await?)
    }

    fn has_next_identity(&self, device: &DeviceIdentity) -> Result<bool> {
        let root = RootSecret::from_bytes(self.replacement.next.root.as_slice())?;
        let account = root.account(self.server_key)?;
        Ok(account.identity.public_key().as_slice() == device.user_identity_key)
    }

    fn new_authority(&self, recipient: &[u8; 32], seed: &Secret) -> Result<authority::RecoveryAuthority> {
        let seed = RecoverySeed::from_bytes(seed.as_slice())?;
        Ok(RecoveryRecipient::from_bytes(recipient)?.new_authority(&seed, self.server_key, self.id)?)
    }

    /// A session as the new identity, when the account is already its: an earlier answer was lost, or the app closed
    /// before it was written down.
    async fn sign_in_if_replaced(&self) -> Result<Option<Session>> {
        let account = self.account();
        let signed = match self.device().await? {
            Some(device) if self.has_next_identity(&device)? => account.sign_in(Answers::default()).await,
            _ => {
                let staged = self.stage(&self.replacement.next.root).await?;
                account.sign_in_staged(&staged, None, |_| Ok(None)).await
            }
        };
        match signed {
            Ok(session) => Ok(Some(session)),
            Err(SignInError::Api(error)) if error.is("identity_mismatch") => Ok(None),
            Err(error) => Err(error),
        }
    }

    async fn find_authority(&self) -> Result<Option<Approval>> {
        for words in &self.replacement.words {
            let seed = RecoverySeed::from_recovery_key(&RecoveryKey::from_words(words)?);
            let lookup_id = seed.authority_lookup_id(self.server_key)?;
            match self
                .api
                .get_recovery_authority(GetRecoveryAuthorityRequest { lookup_id })
                .await
            {
                Ok(found) if found.user_id == self.id => {
                    return Ok(found.authority.map(|authority| Approval {
                        words: words.clone(),
                        authority,
                    }));
                }
                Ok(_) => {}
                Err(error) if error.is("authority_not_found") => {}
                Err(error) => return Err(error.into()),
            }
        }
        Ok(None)
    }

    /// Gives an account that has no authority one that the old words open. `None` when it has one after all, which they
    /// do not open, or when nothing here can speak for the account any more.
    async fn give_authority(&self) -> Result<Option<Approval>> {
        let Some(words) = self.replacement.words.first() else {
            return Ok(None);
        };
        let Some(session) = self.old_session().await? else {
            return Ok(None);
        };
        let key = RecoveryKey::from_words(words)?;
        let seed = Zeroizing::new(*RecoverySeed::from_recovery_key(&key).as_bytes());
        let authority = device::written(&self.new_authority(key.recipient().as_bytes(), &seed)?);
        let put = PutRecoveryAuthorityRequest {
            authority: Some(authority.clone()),
        };
        match self.api.signed_in(&session.token).put_recovery_authority(put).await {
            Ok(_) => Ok(Some(Approval {
                words: words.clone(),
                authority,
            })),
            Err(error) if error.is("authority_exists") => Ok(None),
            Err(error) => Err(error.into()),
        }
    }

    /// A session as the old identity: this device's own, or, on a device new to the account or one that a thief took
    /// off it, as a new one.
    async fn old_session(&self) -> Result<Option<Session>> {
        const GONE: [&str; 4] = [
            "identity_mismatch",
            "invalid_credentials",
            "device_exists",
            "authenticator_required",
        ];
        if let Some(device) = self.device().await? {
            match self.account().sign_in_as(&device, None, Answers::default()).await {
                Err(SignInError::Api(error)) if GONE.iter().any(|gone| error.is(gone)) => {}
                signed => return signed.map(Some),
            }
        }
        let Some(root) = &self.replacement.old_root else {
            return Ok(None);
        };
        let staged = self.stage(root).await?;
        let signed = self.with_old_code(async |code| {
            let account = self.account();
            account.sign_in_staged(&staged, code, |_| Ok(None)).await
        });
        match signed.await {
            Ok(session) => Ok(Some(session)),
            Err(SignInError::Api(error)) if error.is("identity_mismatch") => Ok(None),
            Err(error) => Err(error),
        }
    }

    /// With the code the person typed, or one from the old authenticator.
    async fn with_old_code<F: Future<Output = Result<Session>>>(
        &self,
        attempt: impl Fn(Option<String>) -> F,
    ) -> Result<Session> {
        with_authenticator_code(&self.replacement.previous(), self.typed_code, attempt).await
    }

    async fn finish(&self, session: Session, has_profiles: bool) -> Result<Outcome> {
        // Nothing staged is left when signing in found it committed already.
        let is_committed = match self.device().await? {
            Some(device) => self.has_next_identity(&device)?,
            None => false,
        };
        if !is_committed {
            self.store.run(Store::commit_staged_identity).await?;
        }
        // The account is safe from here on. The rest is put right later if it fails now.
        let api = self.api.signed_in(&session.token);
        let mut is_enrolled = true;
        if let Some(secret) = &self.replacement.next.authenticator {
            let codes = self.replacement.backup_codes.clone();
            if let Err(error) = device::enrol_with(&api, secret, codes).await {
                log::warn!("identity: the new authenticator is not enrolled yet: {error}");
                is_enrolled = false;
            }
        }
        if let Some(old_root) = self.replacement.old_root.as_ref().filter(|_| has_profiles)
            && let Err(error) = self.carry_profile(&api, old_root).await
        {
            log::warn!("identity: the profile is not carried over: {error}");
        }
        Ok(Outcome {
            status: Status::Done,
            session: Some(session),
            is_enrolled,
        })
    }

    /// Seals the person's profile again under the key that comes with the new root, as nobody would open the old one
    /// from now on.
    async fn carry_profile(&self, api: &Api, old_root: &Secret) -> Result<()> {
        let key = |root: &Secret| RootSecret::from_bytes(root.as_slice())?.profile_key(self.server_key);
        let request = GetProfilesRequest {
            user_ids: vec![self.id.to_owned()],
        };
        let Some(stored) = api.get_profiles(request).await?.profiles.pop() else {
            return Ok(());
        };
        let profile = open_profile(key(old_root)?.as_slice(), self.id, &stored.sealed_profile)?;
        let sealed_profile = seal_profile(key(&self.replacement.next.root)?.as_slice(), self.id, &profile)?;
        api.set_profile(SetProfileRequest { sealed_profile }).await?;
        Ok::<_, SignInError>(())
    }
}
