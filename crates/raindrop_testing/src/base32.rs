/// The secret of the authenticator key that somebody would type into their app.
pub fn secret_of(base32: &str) -> Vec<u8> {
    let letters = base32.chars().filter(|letter| !letter.is_whitespace());
    let values = letters.map(|letter| match letter {
        'A'..='Z' => letter as u32 - 'A' as u32,
        _ => letter as u32 - '2' as u32 + 26,
    });
    let bits: Vec<_> = values
        .flat_map(|value| (0..5).rev().map(move |bit| value >> bit & 1))
        .collect();
    let (bytes, _) = bits.as_chunks::<8>();
    let whole = |bits: &[u32; 8]| bits.iter().fold(0, |byte, bit| byte << 1 | *bit as u8);
    bytes.iter().map(whole).collect()
}
