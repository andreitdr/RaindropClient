//! The person's own name on one server.

use std::sync::Arc;

use raindrop_proto::v1::{ChangeUsernameRequest, GetMeRequest, server_event::Event};
use tokio::sync::watch;

use super::{OpenServer, ServerSession};
use crate::{
    error::ApiResult,
    net::{Update, Updates},
};

const SHORTEST: usize = 3;
const LONGEST: usize = 32;
const SEPARATORS: [char; 3] = ['_', '.', '-'];

impl OpenServer {
    pub fn username(&self) -> watch::Receiver<String> {
        self.username.subscribe()
    }

    /// Claims another name, which frees the one before for somebody else.
    pub async fn change_username(&self, username: &str) -> ApiResult<()> {
        let username = username.to_owned();
        let changed = self.session.api.change_username(ChangeUsernameRequest { username });
        if let Some(user) = changed.await?.user {
            // The event says so too, but only while the stream is up.
            self.username.send_replace(user.username);
        }
        Ok(())
    }
}

pub(super) async fn follow(session: Arc<ServerSession>, username: Arc<watch::Sender<String>>, mut updates: Updates) {
    let own = &session.user.user_id;
    // The first of these is the session's own beginning, which already said it.
    let mut has_begun = false;
    while let Some(update) = updates.next().await {
        let now = match update {
            Update::Event(event) => match &*event {
                Event::MemberRenamed(renamed) if renamed.user_id == *own => renamed.username.clone(),
                _ => None,
            },
            Update::Resync if std::mem::replace(&mut has_begun, true) => {
                let me = session.api.get_me(GetMeRequest {}).await;
                me.ok().and_then(|me| me.user).map(|user| user.username)
            }
            Update::Resync => None,
        };
        if let Some(now) = now {
            username.send_if_modified(|before| {
                let changed = *before != now;
                *before = now;
                changed
            });
        }
    }
}

/// Why the server would refuse `username`, or `None` for one that it takes, if nobody has it.
pub fn problem(username: &str) -> Option<&'static str> {
    let username = username.trim();
    let mut letters = username.chars();
    let (first, last) = (letters.next(), letters.next_back());
    let is_separator = |letter: char| SEPARATORS.contains(&letter);
    if username.is_empty() {
        Some("A username is required.")
    } else if !(SHORTEST..=LONGEST).contains(&username.encode_utf16().count()) {
        Some("A username must be between 3 and 32 characters long.")
    } else if !username
        .chars()
        .all(|letter| letter.is_ascii_alphanumeric() || is_separator(letter))
    {
        Some("A username may only contain letters, digits, and the characters _ . -")
    } else if [first, last].into_iter().flatten().any(is_separator) {
        Some("A username must start and end with a letter or a digit.")
    } else if username
        .as_bytes()
        .windows(2)
        .any(|pair| pair.iter().all(|byte| is_separator((*byte).into())))
    {
        Some("A username may not contain two separators in a row.")
    } else {
        None
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn names_are_judged_as_the_server_does() {
        for (username, good) in [
            ("ada", true),
            ("Ada.Lovelace-1815", true),
            ("  ada  ", true),
            ("", false),
            ("ad", false),
            ("a".repeat(32).as_str(), true),
            ("a".repeat(33).as_str(), false),
            ("ada lovelace", false),
            ("adá", false),
            ("_ada", false),
            ("ada.", false),
            ("ada__l", false),
            ("ada._l", false),
        ] {
            assert_eq!(problem(username).is_none(), good, "{username:?}");
        }
    }
}
