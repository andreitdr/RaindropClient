//! Randomness from the system.

use zeroize::Zeroizing;

pub fn fill(bytes: &mut [u8]) {
    // Every key would be guessable if this went on without it.
    aws_lc_rs::rand::fill(bytes).expect("the system has randomness");
}

pub fn secret<const N: usize>() -> Zeroizing<[u8; N]> {
    let mut secret = Zeroizing::new([0; N]);
    fill(secret.as_mut());
    secret
}

pub fn bytes<const N: usize>() -> [u8; N] {
    let mut bytes = [0; N];
    fill(&mut bytes);
    bytes
}

/// A number below `limit`, each as likely as the others.
pub fn below(limit: u32) -> u32 {
    assert!(limit > 0, "nothing is below 0");
    // The numbers past the last whole run of `limit` would favour the small ones.
    let fair = u32::MAX - u32::MAX % limit;
    loop {
        let mut bytes = [0; 4];
        fill(&mut bytes);
        let number = u32::from_ne_bytes(bytes);
        if number < fair {
            return number % limit;
        }
    }
}
