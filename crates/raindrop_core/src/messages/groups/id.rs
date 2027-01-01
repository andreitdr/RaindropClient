//! The names of a channel's encryption groups. Each generation of a channel has a group of its own.

use raindrop_crypto::CryptoError;
use uuid::Uuid;

/// The channel's id, and after it the generation unless that is the first, 0.
pub fn group_id(channel: &str, generation: i64) -> Result<Vec<u8>, CryptoError> {
    let malformed = |what: &str| CryptoError::Malformed(format!("not a {what}"));
    let channel = Uuid::try_parse(channel).map_err(|_| malformed("channel's id"))?;
    let mut id = channel.as_bytes().to_vec();
    match generation {
        0 => {}
        1.. => id.extend(generation.to_be_bytes()),
        _ => return Err(malformed("generation")),
    }
    Ok(id)
}

/// The channel a group is of, whichever its generation. `None` when it is none's.
pub fn channel_of(group: &[u8]) -> Option<String> {
    let is_one = matches!(group.len(), 16 | 24);
    let channel = Uuid::from_slice(group.get(..16)?).ok()?;
    is_one.then(|| channel.hyphenated().to_string())
}

/// The generation of `channel`'s group that `message` was encrypted in, read from its outside as the server reads it.
/// `None` when it is no message to a group of that channel.
pub fn generation_of(channel: &str, message: &[u8]) -> Option<i64> {
    // MLS 1.0, a private message, then the group's id after its length, which one byte holds.
    let rest = message.strip_prefix(&[0, 1, 0, 2])?;
    let (&length, rest) = rest.split_first()?;
    let id = rest.get(..length.into())?;
    if length & 0xc0 != 0 || !channel_of(id)?.eq_ignore_ascii_case(channel) {
        return None;
    }
    match id[16..] {
        [] => Some(0),
        ref generation => generation.try_into().ok().map(i64::from_be_bytes),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const CHANNEL: &str = "6f1c2d3e-4a5b-4c6d-8e7f-001122334455";

    #[test]
    fn a_group_says_which_channel_and_generation_it_is_of() {
        let first = group_id(CHANNEL, 0).unwrap();
        let third = group_id(&CHANNEL.to_uppercase(), 2).unwrap();
        assert_eq!((first.len(), third.len()), (16, 24));
        assert_eq!(third[16..], [0, 0, 0, 0, 0, 0, 0, 2]);
        for group in [&first, &third] {
            assert_eq!(channel_of(group).as_deref(), Some(CHANNEL));
        }
        assert_eq!(channel_of(&first[..15]), None);
        assert_eq!(channel_of(&third[..20]), None);
        assert!(group_id("general", 0).is_err() && group_id(CHANNEL, -1).is_err());

        let message = |group: &[u8]| [&[0, 1, 0, 2, group.len() as u8], group, &[9; 40]].concat();
        assert_eq!(generation_of(CHANNEL, &message(&first)), Some(0));
        assert_eq!(generation_of(CHANNEL, &message(&third)), Some(2));
        assert_eq!(generation_of(CHANNEL, &message(&[7; 16])), None, "another channel's");
        assert_eq!(generation_of(CHANNEL, &message(&first)[..12]), None);
        assert_eq!(generation_of(CHANNEL, &[]), None);
    }
}
