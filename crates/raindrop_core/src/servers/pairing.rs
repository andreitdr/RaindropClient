//! Pairing a new device through a server both can reach. The server only carries bytes it can neither read nor forge:
//! the code on the new device's screen, which it never sees, is what protects them.

use std::time::Duration;

use raindrop_crypto::{
    CryptoError,
    pairing::{self, Begun, Offer},
};
use raindrop_proto::v1::{
    ApprovePairingRequest, GetPairingOfferRequest, GetServerInfoRequest, StartPairingRequest,
    TakePairingApprovalRequest,
};
use tokio::time::{Instant, sleep};

use super::trust;
use crate::{
    error::ApiError,
    identity::pairing::{PairingCode, PairingPayload},
    net::Api,
    time::now_ms,
};

/// How long a code works. The server forgets the offer then.
const LIFETIME: Duration = Duration::from_secs(5 * 60);
const ASKING_EVERY: Duration = Duration::from_secs(2);

/// Its messages are for the person.
#[derive(Debug, thiserror::Error)]
pub enum PairingError {
    #[error(transparent)]
    Api(#[from] ApiError),
    #[error("The code expired. Start again for a new one.")]
    Expired,
    #[error("The approval could not be opened: {0}")]
    Unopened(CryptoError),
    #[error("The other device sent something this app cannot read.")]
    Unreadable,
    #[error(
        "No server you are signed in to has that code. Check it, and that the new device used one of your servers. \
         Codes last five minutes."
    )]
    UnknownCode,
    #[error(
        "That code does not match the device asking to pair. Do not pair it: check the code, or start again on the \
         new device."
    )]
    WrongDevice,
    #[error(transparent)]
    Crypto(#[from] CryptoError),
}

/// The new device's side. It has no account anywhere, so the person tells it one server they are on.
pub struct Asking {
    api: Api,
    begun: Begun,
    take_token: String,
    code: PairingCode,
    until: Instant,
}

impl Asking {
    /// Leaves an offer on the server `api` speaks to. `platform` and `device_name` are shown on the other device.
    pub async fn start(api: Api, device_name: &str, platform: &str) -> Result<Self, PairingError> {
        // Nothing is pinned yet, so what the server says of itself should at least hold together.
        let info = api.get_server_info(GetServerInfoRequest {}).await?;
        trust::check_first_contact(&info, api.channel().pinner())?;
        let begun = pairing::begin(device_name, platform)?;
        let offer = begun.offer.clone();
        let started = api.start_pairing(StartPairingRequest { offer }).await?;
        Ok(Self {
            api,
            code: PairingCode {
                pairing_id: started.pairing_id,
                commitment: begun.commitment,
                code_secret: begun.code_secret.clone(),
            },
            begun,
            take_token: started.take_token,
            until: Instant::now() + LIFETIME,
        })
    }

    /// What to show, as text and as a QR code.
    pub fn code(&self) -> &PairingCode {
        &self.code
    }

    /// Waits for a paired device to approve, for as long as the code works. Dropping it gives up.
    pub async fn approval(&self) -> Result<PairingPayload, PairingError> {
        loop {
            sleep(ASKING_EVERY).await;
            if Instant::now() > self.until {
                return Err(PairingError::Expired);
            }
            // A dropped connection says nothing about the approval, so any failure is simply asked again.
            if let Ok(Some(approval)) = self.take().await {
                return self.open(&approval);
            }
        }
    }

    /// The approval, once: the server forgets it as it hands it over.
    async fn take(&self) -> Result<Option<Vec<u8>>, ApiError> {
        let request = TakePairingApprovalRequest {
            pairing_id: self.code.pairing_id.clone(),
            take_token: self.take_token.clone(),
        };
        Ok(self.api.take_pairing_approval(request).await?.approval)
    }

    fn open(&self, approval: &[u8]) -> Result<PairingPayload, PairingError> {
        let Begun {
            offer,
            exchange_secret,
            code_secret,
            ..
        } = &self.begun;
        let opened = pairing::complete(approval, offer, exchange_secret.as_slice(), code_secret.as_slice())
            .map_err(PairingError::Unopened)?;
        PairingPayload::from_bytes(&opened, now_ms()).ok_or(PairingError::Unreadable)
    }
}

/// The paired device's side: a new device's offer that the code belongs to.
pub struct Approving {
    api: Api,
    code: PairingCode,
    offer: Vec<u8>,
    /// What the new device calls itself: to recognise it by, and never a reason to approve it.
    pub device_name: String,
}

impl Approving {
    /// Looks for the offer on each of the person's servers in turn, as the code does not say which one has it.
    pub async fn find(code: PairingCode, signed_in: impl IntoIterator<Item = Api>) -> Result<Self, PairingError> {
        for api in signed_in {
            let pairing_id = code.pairing_id.clone();
            let offer = match api.get_pairing_offer(GetPairingOfferRequest { pairing_id }).await {
                Ok(found) => found.offer,
                Err(error) if error.is("pairing_not_found") => continue,
                Err(error) => return Err(error.into()),
            };
            if pairing::commitment(&offer) != code.commitment {
                return Err(PairingError::WrongDevice);
            }
            return Ok(Self {
                device_name: Offer::from_bytes(&offer)?.device_name,
                api,
                code,
                offer,
            });
        }
        Err(PairingError::UnknownCode)
    }

    /// Hands the person's identity to the new device. Only once they have said yes and proven that it is them.
    pub async fn approve(self, payload: &PairingPayload) -> Result<(), PairingError> {
        let approval = pairing::approve(
            &self.offer,
            &self.code.commitment,
            self.code.code_secret.as_slice(),
            &payload.to_bytes(),
        )?;
        let request = ApprovePairingRequest {
            pairing_id: self.code.pairing_id,
            approval,
        };
        self.api.approve_pairing(request).await?;
        Ok(())
    }
}
