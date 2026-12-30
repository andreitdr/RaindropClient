//! A code from a server's owner that hands an account over to a new identity.

/// `RDC1-<account id>-<secret>`, from the server's console (`reclaim`): the last way back for a person who lost every
/// device, their recovery words and any backup.
#[derive(Clone, PartialEq, Eq)]
pub struct ClaimCode {
    /// The account it hands over. The new identity certifies its device for this one, not for the one its root derives.
    pub account_id: String,
    /// The code as the server reads it.
    pub text: String,
}

impl ClaimCode {
    /// Reads a typed or pasted code, forgiving case and spaces.
    pub fn parse(typed: &str) -> Option<Self> {
        let text: String = typed.split_whitespace().collect::<String>().to_lowercase();
        let (account_id, secret) = text.strip_prefix("rdc1-")?.rsplit_once('-')?;
        let is_hex = |part: &str, length| part.len() == length && part.bytes().all(|byte| byte.is_ascii_hexdigit());
        let groups: Vec<_> = account_id.split('-').collect();
        let shaped = groups.len() == 5
            && groups
                .iter()
                .zip([8, 4, 4, 4, 12])
                .all(|(group, length)| is_hex(group, length))
            && is_hex(secret, 32);
        shaped.then(|| Self {
            account_id: account_id.to_owned(),
            text: text.clone(),
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const ID: &str = "0f8fad5b-d9cb-469f-a165-70867728950e";
    const SECRET: &str = "0123456789abcdef0123456789abcdef";

    #[test]
    fn it_names_the_account_it_hands_over_however_it_was_copied() {
        for typed in [
            format!("RDC1-{ID}-{SECRET}"),
            format!("  rdc1-{}-\n{} ", ID.to_uppercase(), SECRET.to_uppercase()),
        ] {
            let claim = ClaimCode::parse(&typed).expect(&typed);
            assert_eq!(claim.account_id, ID);
            assert_eq!(claim.text, format!("rdc1-{ID}-{SECRET}"));
        }
    }

    #[test]
    fn it_is_nothing_else() {
        for typed in [
            format!("RDC1-{ID}-0123"),
            format!("RDC2-{ID}-{SECRET}"),
            format!("RDC1-{}-{SECRET}", ID.replace('-', "")),
            "RDP1-abc-def".into(),
            String::new(),
        ] {
            assert!(ClaimCode::parse(&typed).is_none(), "{typed}");
        }
    }
}
