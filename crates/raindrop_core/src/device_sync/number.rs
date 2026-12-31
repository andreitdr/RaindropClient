//! The number that the person compares on two devices before they approve one that was not paired from here. It is the
//! same on both only if each sees the other's real key.
//!
//! Both sides add a nonce, and bind themselves to it before they see the other's. A device between two others would
//! otherwise choose its own after seeing theirs, until both screens show one number, and one with the keys alone could
//! be looked for beforehand.

use sha2::{Digest, Sha256};

use super::peers::PeerKey;

pub const LENGTH: usize = 32;

pub type Nonce = [u8; LENGTH];
pub type Commitment = [u8; LENGTH];

/// What the device with the key `from` says to the one with `to` before either shows its nonce. With both keys in it,
/// it cannot be passed on as somebody else's either.
pub fn commitment(from: &PeerKey, to: &PeerKey, nonce: &Nonce) -> Commitment {
    let hash = Sha256::new().chain_update(b"raindrop/device-sync/check-commitment/v1\n");
    hash.chain_update(from)
        .chain_update(to)
        .chain_update(nonce)
        .finalize()
        .into()
}

/// Twenty digits, in four groups.
pub fn number(own: (&PeerKey, &Nonce), peer: (&PeerKey, &Nonce)) -> String {
    let mut sides = [own, peer];
    sides.sort();
    let [(key, nonce), (other_key, other_nonce)] = sides;
    let hash = Sha256::new().chain_update(b"raindrop/device-sync/check-number/v1\n");
    let hash = hash.chain_update(key).chain_update(other_key);
    let hash = hash.chain_update(nonce).chain_update(other_nonce).finalize();
    // Five bytes are far more than five digits need, so each group is even.
    let (fives, _) = hash.as_chunks::<5>();
    let groups = fives.iter().take(4).map(|bytes| {
        let value = bytes.iter().fold(0_u64, |value, byte| value << 8 | u64::from(*byte));
        format!("{:05}", value % 100_000)
    });
    groups.collect::<Vec<_>>().join(" ")
}

#[cfg(test)]
mod tests {
    use super::*;

    fn from(first: u8) -> [u8; 32] {
        std::array::from_fn(|n| first + n as u8)
    }

    fn hex(bytes: &[u8]) -> String {
        bytes.iter().map(|byte| format!("{byte:02x}")).collect()
    }

    /// Worked out with Python, where the keys and nonces are `bytes(range(n, n + 32))` for 0, 0xe0, 0x40 and 0x60:
    ///
    /// ```text
    /// d = hashlib.sha256(b'raindrop/device-sync/check-number/v1\n' + low + high + low_nonce + high_nonce).digest()
    /// [int.from_bytes(d[i:i + 5], 'big') % 100000 for i in (0, 5, 10, 15)]
    /// hashlib.sha256(b'raindrop/device-sync/check-commitment/v1\n' + sender + receiver + nonce).hexdigest()
    /// ```
    #[test]
    fn it_is_what_two_versions_of_the_app_have_to_agree_on() {
        let (low, high, low_nonce, high_nonce) = (from(0), from(0xe0), from(0x40), from(0x60));
        let shown = number((&low, &low_nonce), (&high, &high_nonce));
        assert_eq!(shown, "42161 46860 97397 15464");
        assert_eq!(number((&high, &high_nonce), (&low, &low_nonce)), shown, "on both");
        assert_eq!(
            hex(&commitment(&low, &high, &low_nonce)),
            "8a1489404a931717708aa47e3bc5640b061c857b6a646a8909c4fb4bea5881f9"
        );
        assert_eq!(
            hex(&commitment(&high, &low, &high_nonce)),
            "f05c79de08f9419598637e47cab4f01de72b942c542e72b0352d280218d1907e"
        );

        let one = [1; 32];
        let others = [
            number((&low, &low_nonce), (&one, &high_nonce)),
            number((&low, &one), (&high, &high_nonce)),
            number((&low, &low_nonce), (&high, &one)),
            // A nonce goes with its key.
            number((&low, &high_nonce), (&high, &low_nonce)),
        ];
        assert!(!others.contains(&shown));
    }
}
