//! Whose media is played and shown in an encrypted call.

use std::collections::{BTreeMap, BTreeSet};

use livekit::{e2ee::EncryptionType, webrtc::native::frame_cryptor::EncryptionState};
use raindrop_media_api::Encryption;

/// LiveKit does not encrypt these at all, though it says it does.
const NEVER_ENCRYPTED: [&str; 1] = ["av1"];

/// What was seen of each member's encryption. The two verdicts reach differently far.
#[derive(Default)]
pub struct Trust {
    is_encrypted: bool,
    /// Members who sent something in the clear. Whoever did so once does not use the group's key: they are silent and
    /// unseen for as long as they are in the call, whatever they send later.
    in_the_clear: BTreeSet<String>,
    /// Tracks that cannot be decrypted now, and whose they are. Each has a key schedule of its own, so a member's
    /// camera may fail while their voice does not. It passes with the next key, or the first picture that is fine.
    failing: BTreeMap<String, String>,
}

impl Trust {
    pub fn new(is_encrypted: bool) -> Self {
        Self {
            is_encrypted,
            ..Self::default()
        }
    }

    /// Whether what is published so may be sent or received at all.
    pub fn allows(&self, encryption: EncryptionType, codec: &str) -> bool {
        !self.is_encrypted || encryption != EncryptionType::None && !is_never_encrypted(codec)
    }

    /// Returns whether that is news.
    pub fn sent_in_the_clear(&mut self, member: &str) -> bool {
        self.in_the_clear.insert(member.to_owned())
    }

    /// Returns whether that changes what is trusted.
    pub fn state(&mut self, track: &str, member: &str, state: EncryptionState) -> bool {
        match state {
            EncryptionState::Ok => self.failing.remove(track).is_some(),
            EncryptionState::New | EncryptionState::KeyRatcheted => false,
            EncryptionState::EncryptionFailed
            | EncryptionState::DecryptionFailed
            | EncryptionState::MissingKey
            | EncryptionState::InternalError => self.failing.insert(track.to_owned(), member.to_owned()).is_none(),
        }
    }

    /// Whoever could not be read may just have been ahead with the key.
    pub fn has_new_key(&mut self) {
        self.failing.clear();
    }

    pub fn forget_track(&mut self, track: &str) {
        self.failing.remove(track);
    }

    pub fn forget_member(&mut self, member: &str) {
        self.in_the_clear.remove(member);
        self.failing.retain(|_, whose| whose != member);
    }

    pub fn trusts_member(&self, member: &str) -> bool {
        !self.in_the_clear.contains(member)
    }

    pub fn trusts(&self, track: &str, member: &str) -> bool {
        self.trusts_member(member) && !self.failing.contains_key(track)
    }

    pub fn encryption(&self) -> Encryption {
        match (
            self.is_encrypted,
            self.in_the_clear.is_empty() && self.failing.is_empty(),
        ) {
            (false, _) => Encryption::None,
            (true, true) => Encryption::Active,
            (true, false) => Encryption::Degraded,
        }
    }
}

/// Of a name such as `video/AV1`, or `av1`.
fn is_never_encrypted(codec: &str) -> bool {
    let name = codec.rsplit('/').next().unwrap_or_default();
    NEVER_ENCRYPTED.iter().any(|never| name.eq_ignore_ascii_case(never))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn whoever_sent_something_in_the_clear_is_not_trusted_again() {
        let mut trust = Trust::new(true);
        assert_eq!(trust.encryption(), Encryption::Active);
        assert!(trust.sent_in_the_clear("eve") && !trust.sent_in_the_clear("eve"));
        trust.has_new_key();
        assert!(!trust.trusts("eve's voice", "eve") && trust.trusts("bob's voice", "bob"));
        assert_eq!(trust.encryption(), Encryption::Degraded);
        // Whoever comes back starts afresh.
        trust.forget_member("eve");
        assert!(trust.trusts("eve's voice", "eve"));
    }

    #[test]
    fn a_track_that_fails_does_not_take_the_others_along() {
        let mut trust = Trust::new(true);
        assert!(trust.state("camera", "bob", EncryptionState::MissingKey));
        assert!(
            !trust.state("camera", "bob", EncryptionState::DecryptionFailed),
            "that is known"
        );
        assert!(!trust.trusts("camera", "bob") && trust.trusts("voice", "bob"));
        assert!(!trust.state("camera", "bob", EncryptionState::New));
        assert!(trust.state("camera", "bob", EncryptionState::Ok));
        assert!(trust.trusts("camera", "bob"));
        trust.state("camera", "bob", EncryptionState::DecryptionFailed);
        trust.has_new_key();
        assert_eq!(trust.encryption(), Encryption::Active);
    }

    #[test]
    fn what_is_never_encrypted_counts_as_in_the_clear_whatever_it_says() {
        let encrypted = Trust::new(true);
        for codec in ["av1", "AV1", "video/AV1"] {
            assert!(!encrypted.allows(EncryptionType::Gcm, codec), "{codec}");
        }
        for codec in ["video/VP8", "vp8", "audio/opus", "video/H264", ""] {
            assert!(encrypted.allows(EncryptionType::Gcm, codec), "{codec}");
            assert!(!encrypted.allows(EncryptionType::None, codec), "{codec}");
        }
        assert!(Trust::new(false).allows(EncryptionType::None, "av1"));
        assert_eq!(Trust::new(false).encryption(), Encryption::None);
    }
}
