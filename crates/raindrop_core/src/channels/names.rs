//! What a channel may be called. The server decides; this only says so while the person is still writing.

const SHORTEST: usize = 2;
const LONGEST: usize = 64;

/// What is wrong with `name`, in words for the person.
pub fn why_not_a_name(name: &str) -> Option<String> {
    let name = name.trim();
    let is_in_one = |character: char| character.is_ascii_alphanumeric() || "_.-".contains(character);
    let why = if name.is_empty() {
        "A channel name is required.".into()
    } else if !(SHORTEST..=LONGEST).contains(&name.encode_utf16().count()) {
        format!("A channel name must be between {SHORTEST} and {LONGEST} characters long.")
    } else if !name.chars().all(is_in_one) {
        "A channel name may only contain letters, digits, and the characters _ . -".into()
    } else if !name.starts_with(|c: char| c.is_ascii_alphanumeric())
        || !name.ends_with(|c: char| c.is_ascii_alphanumeric())
    {
        "A channel name must start and end with a letter or a digit.".into()
    } else {
        return None;
    };
    Some(why)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_name_is_checked_as_the_server_does() {
        for name in ["general", " a1 ", "a_b.c-d", &"x".repeat(64)] {
            assert_eq!(why_not_a_name(name), None, "{name}");
        }
        for (name, why) in [
            ("  ", "required"),
            ("a", "between"),
            (&"x".repeat(65), "between"),
            ("two words", "only contain"),
            ("café", "only contain"),
            ("-ab", "start and end"),
            ("ab.", "start and end"),
        ] {
            assert!(why_not_a_name(name).unwrap().contains(why), "{name}");
        }
    }
}
