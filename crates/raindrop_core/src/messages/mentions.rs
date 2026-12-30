//! Who a message is for: "@" and a username, found as the message is sent and kept with it as the member's id.

use std::ops::Range;

use raindrop_proto::v1;

/// More than these in one message are not read.
const MOST: usize = 50;
/// How many are offered while a name is being written.
const OFFERED: usize = 6;

/// A member mentioned in a text. What is shown is the name they go by now, so that a mention cannot claim to be of
/// somebody it is not.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Mention {
    pub user_id: String,
    /// Where it is in the text, in bytes, with the "@".
    pub range: Range<usize>,
}

impl Mention {
    /// On the wire they are counted in UTF-16 units.
    pub(super) fn to_proto(&self, body: &str) -> v1::Mention {
        let units = |text: &str| u32::try_from(text.encode_utf16().count()).unwrap_or(u32::MAX);
        v1::Mention {
            user_id: self.user_id.clone(),
            start: units(&body[..self.range.start]),
            length: units(&body[self.range.clone()]),
        }
    }

    /// Those that `body` can have, in order: within it, from an "@" on, and not over one another.
    pub(super) fn read_all(body: &str, mentions: &[v1::Mention]) -> Vec<Self> {
        let mut sorted: Vec<_> = mentions.iter().collect();
        sorted.sort_by_key(|mention| mention.start);
        let mut read: Vec<Self> = Vec::new();
        for mention in sorted {
            if read.len() == MOST {
                break;
            }
            let start = mention.start as usize;
            let range = byte_at(body, start).zip(byte_at(body, start + mention.length as usize));
            let Some((start, end)) = range else {
                continue;
            };
            let after = read.last().map_or(0, |last| last.range.end);
            if start >= after && mention.length >= 2 && body[start..].starts_with('@') {
                read.push(Self {
                    user_id: mention.user_id.clone(),
                    range: start..end,
                });
            }
        }
        read
    }
}

/// `None` past the end, or in the middle of a character.
fn byte_at(text: &str, unit: usize) -> Option<usize> {
    let mut units = 0;
    for (byte, character) in text.char_indices() {
        if units >= unit {
            return (units == unit).then_some(byte);
        }
        units += character.len_utf16();
    }
    (units == unit).then_some(text.len())
}

fn is_in_a_word(character: char) -> bool {
    character.is_ascii_alphanumeric() || character == '_'
}

fn is_in_a_name(character: char) -> bool {
    is_in_a_word(character) || matches!(character, '.' | '-')
}

/// The members that `body` mentions. `member` gives the id of who goes by a name, which is given in lower case.
pub fn find(body: &str, member: impl Fn(&str) -> Option<String>) -> Vec<Mention> {
    let mut found: Vec<Mention> = Vec::new();
    let mut end = 0;
    for (start, _) in body.match_indices('@') {
        if found.len() == MOST {
            break;
        }
        let name = &body[start + 1..];
        if start < end
            || body[..start].chars().next_back().is_some_and(is_in_a_word)
            || !name.starts_with(|first: char| first.is_ascii_alphanumeric())
        {
            continue;
        }
        let length = name.find(|character| !is_in_a_name(character)).unwrap_or(name.len());
        end = start + 1 + length;
        let mut name = &name[..length];
        // A name may end in one of these, but most often it is the sentence that does.
        let user_id = loop {
            match member(&name.to_ascii_lowercase()) {
                None if name.ends_with(['_', '.', '-']) => name = &name[..name.len() - 1],
                id => break id,
            }
        };
        if let Some(user_id) = user_id {
            found.push(Mention {
                user_id,
                range: start..start + 1 + name.len(),
            });
        }
    }
    found
}

/// What is written of a name so far, when `before`, the text up to the cursor, ends in one.
pub fn unfinished(before: &str) -> Option<&str> {
    let start = before.rfind('@')?;
    let name = &before[start + 1..];
    let is_one = name.chars().all(is_in_a_name) && !before[..start].chars().next_back().is_some_and(is_in_a_word);
    is_one.then_some(name)
}

/// Writes `username` where [`unfinished`] found the beginning of one. Returns what is then before and after the cursor.
pub fn complete(before: &str, after: &str, username: &str) -> (String, String) {
    let start = before.rfind('@').unwrap_or(before.len());
    let before = format!("{}@{username} ", &before[..start]);
    (before, after.strip_prefix(' ').unwrap_or(after).to_owned())
}

/// Somebody who can be mentioned.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Candidate {
    pub user_id: String,
    pub username: String,
    pub is_online: bool,
}

/// The members whose name starts with `written`, those who are online first.
pub fn suggest(written: &str, members: impl IntoIterator<Item = Candidate>, me: &str) -> Vec<Candidate> {
    let written = written.to_lowercase();
    let mut matching: Vec<_> = members
        .into_iter()
        .filter(|member| member.user_id != me && member.username.to_lowercase().starts_with(&written))
        .collect();
    matching.sort_by_cached_key(|member| (!member.is_online, member.username.to_lowercase()));
    matching.truncate(OFFERED);
    matching
}

#[cfg(test)]
mod tests {
    use super::*;

    fn named(name: &str) -> Option<String> {
        ["ana", "bob", "bob.", "ana-maria", "x_y"]
            .contains(&name)
            .then(|| format!("id-{name}"))
    }

    fn found(body: &str) -> Vec<(String, &str)> {
        find(body, named)
            .into_iter()
            .map(|mention| (mention.user_id, &body[mention.range]))
            .collect()
    }

    #[test]
    fn mentions_are_found_where_people_write_them() {
        assert_eq!(
            found("hé 👋 @Ana, and (@bob) or @ana-maria!"),
            [
                ("id-ana".into(), "@Ana"),
                ("id-bob".into(), "@bob"),
                ("id-ana-maria".into(), "@ana-maria"),
            ]
        );
        assert_eq!(
            found("ask @ana."),
            [("id-ana".into(), "@ana")],
            "the full stop is not hers"
        );
        assert_eq!(
            found("ask @bob."),
            [("id-bob.".into(), "@bob.")],
            "but it is part of this one"
        );
        assert_eq!(found("@ana-"), [("id-ana".into(), "@ana")]);
        assert_eq!(found("mail@ana @nobody @ @.ana @ana@bob"), [("id-ana".into(), "@ana")]);
        assert_eq!(find(&"@ana ".repeat(60), named).len(), 50);
    }

    #[test]
    fn mentions_are_counted_in_utf_16_on_the_wire() {
        let body = "👋 é @ana hi";
        let mention = find(body, named).remove(0);
        let wire = mention.to_proto(body);
        assert_eq!((wire.start, wire.length), (5, 4));
        assert_eq!(Mention::read_all(body, &[wire]), [mention]);
    }

    #[test]
    fn mentions_that_cannot_be_are_not_read() {
        let mention = |start, length| v1::Mention {
            user_id: "ana".into(),
            start,
            length,
        };
        let body = "👋@ana@bob";
        for wrong in [
            mention(0, 3),
            mention(1, 4),
            mention(2, 1),
            mention(2, 40),
            mention(u32::MAX, u32::MAX),
        ] {
            assert_eq!(Mention::read_all(body, std::slice::from_ref(&wrong)), [], "{wrong:?}");
        }
        let read = Mention::read_all(body, &[mention(6, 4), mention(2, 4), mention(3, 4), mention(2, 5)]);
        let texts: Vec<_> = read.iter().map(|mention| &body[mention.range.clone()]).collect();
        assert_eq!(texts, ["@ana", "@bob"], "in order, and never over one another");
        let many = vec![mention(2, 4); 3];
        assert_eq!(Mention::read_all(body, &many).len(), 1);
    }

    #[test]
    fn a_name_is_completed_as_it_is_written() {
        assert_eq!(unfinished("hi @an"), Some("an"));
        assert_eq!(unfinished("@"), Some(""));
        assert_eq!(unfinished("hi @ana "), None);
        assert_eq!(unfinished("mail@an"), None);
        assert_eq!(unfinished("nobody"), None);
        assert_eq!(complete("hi @an", " there", "ana"), ("hi @ana ".into(), "there".into()));
        assert_eq!(complete("@", "", "ana"), ("@ana ".into(), String::new()));
    }

    #[test]
    fn those_who_are_there_are_offered_first() {
        let member = |name: &str, is_online| Candidate {
            user_id: name.to_lowercase(),
            username: name.into(),
            is_online,
        };
        let members = [
            member("Anton", false),
            member("ana", false),
            member("Andy", true),
            member("bob", true),
            member("anja", true),
        ];
        let names = |written: &str| -> Vec<_> {
            suggest(written, members.clone(), "anja")
                .into_iter()
                .map(|member| member.username)
                .collect()
        };
        assert_eq!(names("AN"), ["Andy", "ana", "Anton"]);
        assert_eq!(names("c"), [""; 0]);
    }
}
