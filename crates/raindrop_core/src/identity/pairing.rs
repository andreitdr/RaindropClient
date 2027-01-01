//! Making a new device one of the person's: the code it shows, and what a paired device hands it.

use std::fmt;

use base64::{Engine, prelude::BASE64_STANDARD};
use raindrop_crypto::pairing::{CODE_SECRET_LENGTH, COMMITMENT_LENGTH};
use serde::{Deserialize, Serialize};
use serde_json::value::{RawValue, to_raw_value};
use zeroize::Zeroizing;

use super::{ClientIdentity, authenticator, vault::Vault};
use crate::device_sync::Invitation;

/// What a new device shows for a paired one to scan or type: `RDP2-<pairing id>-<commitment>-<code secret>`, the last
/// two in base32.
///
/// The commitment is to the offer the new device made, so a relay that swaps in one of its own is caught. The approval
/// is sealed to the code secret, which never goes to the relay, so one that seals a payload of its own is caught too.
#[derive(Clone, PartialEq, Eq)]
pub struct PairingCode {
    pub pairing_id: String,
    pub commitment: [u8; COMMITMENT_LENGTH],
    pub code_secret: Zeroizing<[u8; CODE_SECRET_LENGTH]>,
}

impl fmt::Display for PairingCode {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        let (commitment, secret) = (
            authenticator::base32(&self.commitment),
            authenticator::base32(self.code_secret.as_slice()),
        );
        write!(f, "RDP2-{}-{commitment}-{secret}", self.pairing_id)
    }
}

impl PairingCode {
    /// Forgives case, spaces and line breaks: half the time it is typed by hand.
    pub fn parse(typed: &str) -> Option<Self> {
        let text = typed.split_whitespace().collect::<String>().to_uppercase();
        let mut parts = text.strip_prefix("RDP2-")?.split('-');
        let (pairing_id, commitment, secret) = (parts.next()?, parts.next()?, parts.next()?);
        if pairing_id.is_empty() || parts.next().is_some() {
            return None;
        }
        Some(Self {
            pairing_id: pairing_id.to_owned(),
            commitment: from_base32(commitment)?.try_into().ok()?,
            code_secret: Zeroizing::new(from_base32(secret)?.try_into().ok()?),
        })
    }
}

fn from_base32(text: &str) -> Option<Vec<u8>> {
    let mut bytes = Vec::new();
    let (mut buffer, mut bits) = (0_u32, 0);
    for letter in text.bytes() {
        let value = match letter {
            b'A'..=b'Z' => letter - b'A',
            b'2'..=b'7' => letter - b'2' + 26,
            _ => return None,
        };
        buffer = buffer << 5 | u32::from(value);
        bits += 5;
        if bits >= 8 {
            bits -= 8;
            bytes.push((buffer >> bits & 0xff) as u8);
        }
    }
    Some(bytes)
}

/// What a paired device hands a new one, sealed to it: the whole identity, and the vault as that device knows it. The
/// only thing that ever carries the authenticator's secret between devices.
pub struct PairingPayload {
    pub identity: ClientIdentity,
    pub vault: Vault,
    /// How the new device gets the message history from the one that paired it. `None` when the person chose not to
    /// copy their messages.
    pub sync: Option<Invitation>,
}

#[derive(Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
struct Written {
    v: i64,
    root: Zeroizing<String>,
    recovery_seed: Zeroizing<String>,
    #[serde(default, skip_serializing_if = "is_zero")]
    recovery_updated_at: i64,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    recovery_recipient: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    authenticator: Option<Zeroizing<String>>,
    vault: Box<RawValue>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    sync: Option<Box<RawValue>>,
}

fn is_zero(number: &i64) -> bool {
    *number == 0
}

impl PairingPayload {
    pub fn to_bytes(&self) -> Zeroizing<Vec<u8>> {
        let text = |bytes: &[u8]| Zeroizing::new(BASE64_STANDARD.encode(bytes));
        let identity = &self.identity;
        let written = Written {
            v: 1,
            root: text(identity.root.as_slice()),
            recovery_seed: text(identity.recovery_seed.as_slice()),
            recovery_updated_at: identity.recovery_updated_at_ms.max(0),
            recovery_recipient: identity
                .recovery_recipient
                .map(|recipient| BASE64_STANDARD.encode(recipient)),
            authenticator: identity.authenticator.as_ref().map(|secret| text(secret)),
            vault: RawValue::from_string(self.vault.to_json()).unwrap_or_default(),
            sync: self.sync.as_ref().and_then(|sync| to_raw_value(sync).ok()),
        };
        Zeroizing::new(serde_json::to_vec(&written).unwrap_or_default())
    }

    /// `None` for bytes that are not a payload this version understands.
    pub fn from_bytes(bytes: &[u8], now_ms: i64) -> Option<Self> {
        let read: Written = serde_json::from_slice(bytes).ok()?;
        if read.v != 1 {
            return None;
        }
        let bytes = |text: &str| BASE64_STANDARD.decode(text).map(Zeroizing::new).ok();
        let secret = |text: &str| Some(Zeroizing::new(<[u8; 32]>::try_from(bytes(text)?.as_slice()).ok()?));
        let recipient = match &read.recovery_recipient {
            Some(text) => Some(*secret(text)?),
            None => None,
        };
        let authenticator = match &read.authenticator {
            Some(text) => Some(bytes(text)?),
            None => None,
        };
        Some(Self {
            identity: ClientIdentity {
                root: secret(&read.root)?,
                recovery_seed: secret(&read.recovery_seed)?,
                recovery_updated_at_ms: read.recovery_updated_at,
                recovery_recipient: recipient,
                authenticator,
            },
            vault: Vault::from_bytes(read.vault.get().as_bytes(), now_ms)?,
            // The identity is worth having without it.
            sync: read.sync.and_then(|sync| serde_json::from_str(sync.get()).ok()),
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_code_survives_being_typed_back_by_hand() {
        let code = PairingCode {
            pairing_id: "ABCDEFGH23".into(),
            commitment: std::array::from_fn(|index| index as u8 * 7),
            code_secret: Zeroizing::new(std::array::from_fn(|index| 200 - index as u8)),
        };
        let typed = format!(" {}\n", code.to_string().to_lowercase().replace('-', " -\n "));
        assert!(PairingCode::parse(&typed) == Some(code));
    }

    #[test]
    fn anything_else_is_no_code() {
        let part = "A".repeat(26);
        for typed in [
            format!("RDL2-ABC-{part}-{part}"),
            format!("RDP2-ABC-AAAA-{part}"),
            format!("RDP2-ABC-{part}-AAAA"),
            format!("RDP2--{part}-{part}"),
            format!("RDP2-ABC-{part}-{part}-A"),
            format!("RDP2-ABC-{part}-{}1", "A".repeat(25)),
            // One without a code secret, as the first version was, is refused.
            format!("RDP2-ABC-{part}"),
            format!("RDP1-ABC-{part}"),
            "hello".into(),
        ] {
            assert!(PairingCode::parse(&typed).is_none(), "{typed}");
        }
    }

    #[test]
    fn a_payload_is_what_the_first_version_of_the_app_wrote() {
        const NOW: i64 = 1_780_315_200_000;
        let samples: Vec<_> = include_str!("../../tests/samples/pairing.jsonl").lines().collect();
        let read = |sample: &str| PairingPayload::from_bytes(sample.as_bytes(), NOW).unwrap();
        for sample in &samples {
            assert_eq!(std::str::from_utf8(&read(sample).to_bytes()).unwrap(), *sample);
        }
        let (full, least) = (read(samples[0]), read(samples[1]));
        assert_eq!(full.identity.root[..], [1; 32]);
        assert_eq!(full.identity.recovery_recipient, Some([5; 32]));
        assert_eq!(full.identity.authenticator.unwrap()[..], [3; 20]);
        assert!(full.vault.servers.keys().eq(["a.example:5001"]));
        let sync = full.sync.unwrap();
        assert_eq!((sync.from.install_id.as_str(), sync.peers.len()), ("phone", 1));
        assert!(least.identity.recovery_recipient.is_none() && least.sync.is_none());

        // One without a way to the history that can be read is as good as one that says none.
        let start = samples[0].find("\"sync\":").unwrap();
        let odd = format!("{}\"sync\":{{\"from\":5}}}}", &samples[0][..start]);
        assert!(read(&odd).sync.is_none());

        for damaged in ["", "{}", r#"{"v":1}"#, &samples[1].replacen("\"v\":1", "\"v\":2", 1)] {
            assert!(
                PairingPayload::from_bytes(damaged.as_bytes(), NOW).is_none(),
                "{damaged}"
            );
        }
    }
}
