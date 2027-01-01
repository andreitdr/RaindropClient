//! Authenticator codes, computed the way every authenticator app does: RFC 6238 with HMAC-SHA1, a 30-second step and
//! six digits. The server checks the same thing.
//!
//! This device computes codes only for the person's own secret, which it holds because it was paired: that lets it
//! join a new server, or enrol the authenticator there, without asking for anything to be typed.

use std::time::{Duration, SystemTime, UNIX_EPOCH};

use aws_lc_rs::hmac;
use zeroize::Zeroizing;

use crate::random;

const STEP: Duration = Duration::from_secs(30);

pub fn new_secret() -> Zeroizing<Vec<u8>> {
    Zeroizing::new(random::secret::<20>().to_vec())
}

/// The six digits at `time`.
pub fn code(secret: &[u8], time: SystemTime) -> String {
    let step = since_1970(time).as_secs() / STEP.as_secs();
    let key = hmac::Key::new(hmac::HMAC_SHA1_FOR_LEGACY_USE_ONLY, secret);
    let tag = hmac::sign(&key, &step.to_be_bytes());
    let tag = tag.as_ref();
    let offset = usize::from(tag[19] & 0x0f);
    let number = u32::from_be_bytes([tag[offset] & 0x7f, tag[offset + 1], tag[offset + 2], tag[offset + 3]]);
    format!("{:06}", number % 1_000_000)
}

/// How long until the code changes.
pub fn until_next_step(time: SystemTime) -> Duration {
    let into = since_1970(time).as_millis() % STEP.as_millis();
    STEP - Duration::from_millis(u64::try_from(into).unwrap_or(0))
}

fn since_1970(time: SystemTime) -> Duration {
    time.duration_since(UNIX_EPOCH).unwrap_or_default()
}

/// RFC 4648 base32 without padding: how an authenticator app is given a secret by hand.
pub fn base32(bytes: &[u8]) -> String {
    const ALPHABET: &[u8; 32] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZ234567";
    let mut out = String::new();
    let (mut buffer, mut bits) = (0_u32, 0);
    let mut push = |value: u32| out.push(char::from(ALPHABET[(value & 31) as usize]));
    for byte in bytes {
        buffer = buffer << 8 | u32::from(*byte);
        bits += 8;
        while bits >= 5 {
            push(buffer >> (bits - 5));
            bits -= 5;
        }
    }
    if bits > 0 {
        push(buffer << (5 - bits));
    }
    out
}

/// The link an authenticator app scans as a QR code.
pub fn provisioning_uri(secret: &[u8]) -> String {
    format!("otpauth://totp/Raindrop?secret={}&issuer=Raindrop", base32(secret))
}

/// Ten one-time backup codes, shaped `XXXX-XXXX-XXXX` from an alphabet without look-alikes: 60 bits each.
pub fn new_backup_codes() -> Vec<String> {
    const ALPHABET: &[u8; 32] = b"ABCDEFGHJKLMNPQRSTUVWXYZ23456789";
    let group = || -> String {
        (0..4)
            .map(|_| char::from(ALPHABET[random::below(32) as usize]))
            .collect()
    };
    (0..10).map(|_| [group(), group(), group()].join("-")).collect()
}

/// The failures of signing in that a code from the person answers.
pub fn is_wanted_by(code: &str) -> bool {
    matches!(code, "authenticator_required" | "invalid_authenticator_code")
}

#[cfg(test)]
mod tests {
    use std::collections::HashSet;

    use super::*;

    const SECRET: &[u8] = b"12345678901234567890";

    #[test]
    fn codes_match_rfc_6238_which_the_server_checks_against() {
        // The RFC lists eight digits; an authenticator shows the last six.
        for (seconds, digits) in [(59, "287082"), (1_111_111_109, "081804"), (1_234_567_890, "005924")] {
            assert_eq!(code(SECRET, UNIX_EPOCH + Duration::from_secs(seconds)), digits);
        }
        let near_the_end = UNIX_EPOCH + Duration::from_millis(59_500);
        assert_eq!(until_next_step(near_the_end), Duration::from_millis(500));
        assert_eq!(until_next_step(UNIX_EPOCH + Duration::from_secs(60)), STEP);
    }

    #[test]
    fn a_secret_is_base32_as_authenticator_apps_take_it() {
        assert_eq!(base32(SECRET), "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ");
        assert_eq!(base32(b"f"), "MY");
        assert_eq!(
            provisioning_uri(SECRET),
            "otpauth://totp/Raindrop?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ&issuer=Raindrop"
        );
        assert_eq!(new_secret().len(), 20);
    }

    #[test]
    fn backup_codes_are_ten_distinct_and_long_enough_for_the_server() {
        let codes = new_backup_codes();
        assert_eq!(codes.iter().collect::<HashSet<_>>().len(), 10);
        for code in codes {
            assert!((8..=32).contains(&code.replace('-', "").len()), "{code}");
        }
    }
}
