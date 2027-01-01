//! Searching the messages that this device has read. The server cannot read them, so nobody else could.

pub use raindrop_crypto::search::{MATCH_END, MATCH_START};
use raindrop_crypto::{
    CryptoError, Session,
    search::{SearchContent, SearchEntry},
    store::CachedMessage,
};
use uuid::Uuid;

use crate::{
    messages::{
        groups::channel_of,
        payload::{Payload, PayloadKind},
        proof::{Sender, is_unproven},
    },
    storage::CryptoStore,
    time::now_ms,
};

const AT_ONCE: u32 = 200;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SearchHit {
    pub channel: String,
    pub message: String,
    pub author: String,
    pub sent_at_ms: i64,
    /// What matched is between [`MATCH_START`] and [`MATCH_END`].
    pub snippet: String,
}

/// One server's messages.
pub struct Search(CryptoStore);

impl Search {
    pub(crate) fn new(store: CryptoStore) -> Self {
        Self(store)
    }

    /// The messages in `channels` with every word of `query`, newest first: `limit` of them after the first `offset`.
    pub async fn find(
        &self,
        query: &str,
        channels: &[String],
        limit: u32,
        offset: u32,
    ) -> Result<Vec<SearchHit>, CryptoError> {
        // Nothing is indexed until somebody searches.
        while self.0.run(index_some).await? {}
        let prefixes = channels.iter().filter_map(|channel| Uuid::try_parse(channel).ok());
        let prefixes: Vec<_> = prefixes.map(|channel| channel.as_bytes().to_vec()).collect();
        let query = query.to_owned();
        let find = move |store: &mut Session| store.store().search(&query, &prefixes, limit, offset);
        let hit = |hit: raindrop_crypto::search::SearchHit| {
            Some(SearchHit {
                channel: channel_of(&hit.group_id)?,
                message: hit.message_id,
                author: hit.sender_user_id,
                sent_at_ms: hit.sent_at_unix_ms,
                snippet: hit.snippet,
            })
        };
        Ok(self.0.run(find).await?.into_iter().filter_map(hit).collect())
    }
}

/// Whether there may be more.
fn index_some(session: &mut Session) -> Result<bool, CryptoError> {
    let store = session.store();
    store.forget_expired(now_ms())?;
    let pending = store.search_pending(AT_ONCE)?;
    if pending.is_empty() {
        return Ok(false);
    }
    let certificates = session.sender_certificates(&pending)?;
    let entry = |(message, certificate): (CachedMessage, Option<Vec<u8>>)| SearchEntry {
        content: content_of(&message, certificate.as_deref()),
        group_id: message.group_id,
        message_id: message.message_id,
    };
    let entries: Vec<_> = pending.into_iter().zip(certificates).map(entry).collect();
    session.store().index_for_search(&entries)?;
    Ok(true)
}

/// Nothing is found that is not shown either.
fn content_of(message: &CachedMessage, certificate: Option<&[u8]>) -> SearchContent {
    let payload = Payload::decode(&message.payload).zip(channel_of(&message.group_id));
    let Some((payload, channel)) = payload else {
        return SearchContent::Nothing;
    };
    let sender = Sender {
        device_id: &message.sender_device_id,
        certificate,
    };
    if is_unproven(&payload, &channel, &sender, None) {
        return SearchContent::Nothing;
    }
    match payload.kind {
        PayloadKind::Text | PayloadKind::Files => {
            let files: Vec<_> = payload.files.iter().map(|file| file.name.as_str()).collect();
            SearchContent::Message {
                files: files.join("\n"),
                text: payload.body,
            }
        }
        PayloadKind::Edit => match payload.target {
            Some(target_message_id) => SearchContent::Edit {
                target_message_id,
                text: payload.body,
            },
            None => SearchContent::Nothing,
        },
        _ => SearchContent::Nothing,
    }
}
