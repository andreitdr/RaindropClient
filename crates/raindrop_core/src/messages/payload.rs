//! What is inside an encrypted message: the bytes that only its sender and its readers ever see.
//!
//! One is a version byte, `2`, and then a protobuf message. Version 1 was MessagePack, whose first byte is never `2`;
//! it is only read, as another of the person's devices may still hand such a message over.

use prost::Message as _;
use raindrop_proto::v1;

use super::mentions::Mention;

const VERSION: u8 = 2;

/// The furthest from 1970 that a time may be, in milliseconds. A message that claims another is not read.
const FURTHEST: i64 = 8_640_000_000_000_000;

/// What a payload is for. A message is `Text` or `Files`; the others change one.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum PayloadKind {
    Text,
    Files,
    Edit,
    Reaction,
    /// From a newer version of the app.
    Unknown(String),
}

impl PayloadKind {
    pub fn as_str(&self) -> &str {
        match self {
            Self::Text => "text",
            Self::Files => "files",
            Self::Edit => "edit",
            Self::Reaction => "reaction",
            Self::Unknown(name) => name,
        }
    }
}

impl From<String> for PayloadKind {
    fn from(name: String) -> Self {
        match name.as_str() {
            "text" => Self::Text,
            "files" => Self::Files,
            "edit" => Self::Edit,
            "reaction" => Self::Reaction,
            _ => Self::Unknown(name),
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Payload {
    pub kind: PayloadKind,
    /// The text, a caption, an edit's new text, or a reaction's emoji.
    pub body: String,
    /// Chosen by the sender, so that it knows its own message when the server sends it back.
    pub client_id: String,
    /// By the sender's clock. The server's time is what orders messages.
    pub sent_at_ms: i64,
    pub files: Vec<FileDescriptor>,
    /// The message that this one answers or changes.
    pub target: Option<String>,
    pub mentions: Vec<Mention>,
    /// The sending device's signature over [`attested`](Self::attested): what lets a reader report the message.
    pub attestation: Option<Vec<u8>>,
    /// What opens the sender's profile.
    pub profile_key: Option<Vec<u8>>,
}

/// An encrypted file as a message describes it. The server sees nothing of this but the id.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct FileDescriptor {
    pub id: String,
    pub key: [u8; 32],
    /// As the sender named it. Never to be trusted as a path.
    pub name: String,
    pub mime_type: String,
    /// Of the file itself, in bytes.
    pub size: u64,
    /// The hash of the encrypted file.
    pub sha256: [u8; 32],
    pub thumbnail: Option<Thumbnail>,
    /// In pixels, for a picture or a video.
    pub width: Option<u32>,
    pub height: Option<u32>,
    /// For sound or a video.
    pub duration_ms: Option<i64>,
}

/// A small picture of a file, which its sender made and uploaded as a file of its own.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Thumbnail {
    pub id: String,
    pub key: [u8; 32],
    pub sha256: [u8; 32],
}

impl Payload {
    pub fn new(kind: PayloadKind, body: impl Into<String>, client_id: impl Into<String>, sent_at_ms: i64) -> Self {
        Self {
            kind,
            body: body.into(),
            client_id: client_id.into(),
            sent_at_ms,
            files: Vec::new(),
            target: None,
            mentions: Vec::new(),
            attestation: None,
            profile_key: None,
        }
    }

    /// Whether the attestation covers the files too.
    pub fn attests_files(&self) -> bool {
        self.kind == PayloadKind::Files && !self.files.is_empty()
    }

    /// Every file with its hash, in order, each followed by its thumbnail: what is uploaded and what is attested.
    pub fn attested_files(&self) -> impl Iterator<Item = (&str, &[u8; 32])> {
        self.files.iter().flat_map(|file| {
            let thumbnail = file.thumbnail.as_ref();
            std::iter::once((file.id.as_str(), &file.sha256))
                .chain(thumbnail.map(|thumbnail| (thumbnail.id.as_str(), &thumbnail.sha256)))
        })
    }

    /// The bytes that the sending device signs, for a message in `channel`. The server puts the same together from the
    /// fields of a report, so they depend on no encoding.
    pub fn attested(&self, channel: &str) -> Vec<u8> {
        let mut bytes = Vec::new();
        let field = |bytes: &mut Vec<u8>, value: &str| {
            bytes.extend(length(value.len()));
            bytes.extend(value.as_bytes());
        };
        field(&mut bytes, &channel.to_lowercase());
        field(&mut bytes, &self.client_id);
        bytes.extend(self.sent_at_ms.to_be_bytes());
        field(&mut bytes, self.kind.as_str());
        field(&mut bytes, &self.body);
        if self.attests_files() {
            bytes.extend(length(self.attested_files().count()));
            for (id, sha256) in self.attested_files() {
                field(&mut bytes, &id.to_lowercase());
                bytes.extend(sha256);
            }
        }
        bytes
    }

    pub fn encode(&self) -> Vec<u8> {
        let message = v1::MessagePayload {
            r#type: self.kind.as_str().into(),
            body: self.body.clone(),
            client_message_id: self.client_id.clone(),
            sent_at_unix_ms: self.sent_at_ms,
            attestation: self.attestation.clone(),
            files: self.files.iter().map(FileDescriptor::to_proto).collect(),
            target_message_id: self.target.clone(),
            mentions: self
                .mentions
                .iter()
                .map(|mention| mention.to_proto(&self.body))
                .collect(),
            profile_key: self.profile_key.clone(),
        };
        let mut bytes = vec![VERSION];
        bytes.extend(message.encode_to_vec());
        bytes
    }

    /// `None` for what this version cannot read, or nobody wrote.
    pub fn decode(bytes: &[u8]) -> Option<Self> {
        let payload = match bytes.split_first()? {
            (&VERSION, message) => Self::from_proto(v1::MessagePayload::decode(message).ok()?),
            _ => version_1::decode(bytes)?,
        };
        (-FURTHEST..=FURTHEST).contains(&payload.sent_at_ms).then_some(payload)
    }

    fn from_proto(message: v1::MessagePayload) -> Self {
        Self {
            mentions: Mention::read_all(&message.body, &message.mentions),
            kind: message.r#type.into(),
            body: message.body,
            client_id: message.client_message_id,
            sent_at_ms: message.sent_at_unix_ms,
            files: message
                .files
                .into_iter()
                .filter_map(FileDescriptor::from_proto)
                .collect(),
            target: message.target_message_id,
            attestation: message.attestation,
            profile_key: message.profile_key,
        }
    }
}

impl FileDescriptor {
    fn to_proto(&self) -> v1::AttachmentDescriptor {
        v1::AttachmentDescriptor {
            attachment_id: self.id.clone(),
            key: self.key.to_vec(),
            name: self.name.clone(),
            mime_type: self.mime_type.clone(),
            size: self.size.try_into().unwrap_or(i64::MAX),
            ciphertext_sha256: self.sha256.to_vec(),
            thumbnail: self.thumbnail.as_ref().map(|thumbnail| v1::ThumbnailDescriptor {
                attachment_id: thumbnail.id.clone(),
                key: thumbnail.key.to_vec(),
                ciphertext_sha256: thumbnail.sha256.to_vec(),
            }),
            width: self.width,
            height: self.height,
            duration_ms: self.duration_ms,
        }
    }

    /// `None` when it could not be opened anyway.
    fn from_proto(file: v1::AttachmentDescriptor) -> Option<Self> {
        Some(Self {
            id: file.attachment_id,
            key: file.key.try_into().ok()?,
            name: file.name,
            mime_type: file.mime_type,
            size: file.size.try_into().ok()?,
            sha256: file.ciphertext_sha256.try_into().ok()?,
            thumbnail: file.thumbnail.and_then(|thumbnail| {
                Some(Thumbnail {
                    id: thumbnail.attachment_id,
                    key: thumbnail.key.try_into().ok()?,
                    sha256: thumbnail.ciphertext_sha256.try_into().ok()?,
                })
            }),
            width: file.width,
            height: file.height,
            duration_ms: file.duration_ms,
        })
    }
}

fn length(length: usize) -> [u8; 4] {
    u32::try_from(length).unwrap_or(u32::MAX).to_be_bytes()
}

/// MessagePack maps with keys of one or two letters.
mod version_1 {
    use rmpv::{Value, decode::read_value};

    use super::{FileDescriptor, Payload, Thumbnail};

    pub fn decode(mut bytes: &[u8]) -> Option<Payload> {
        let map = Map(read_value(&mut bytes).ok()?);
        if map.number("v")? != 1 {
            return None;
        }
        let mut payload = Payload::new(map.text("t")?.into(), map.text("b")?, map.text("c")?, map.number("s")?);
        payload.attestation = map.bytes("a").map(<[u8]>::to_vec);
        let files = map.map("x").and_then(|more| more.get("f").cloned());
        if let Some(Value::Array(files)) = files {
            payload.files = files.into_iter().filter_map(|file| descriptor(&Map(file))).collect();
        }
        Some(payload)
    }

    fn descriptor(file: &Map) -> Option<FileDescriptor> {
        Some(FileDescriptor {
            id: file.text("i")?,
            key: file.array("k")?,
            name: file.text("n")?,
            mime_type: file.text("m")?,
            size: file.number("s")?.try_into().ok()?,
            sha256: file.array("h")?,
            thumbnail: file.map("t").and_then(|thumbnail| {
                Some(Thumbnail {
                    id: thumbnail.text("i")?,
                    key: thumbnail.array("k")?,
                    sha256: thumbnail.array("h")?,
                })
            }),
            width: file.number("pw").and_then(|width| width.try_into().ok()),
            height: file.number("ph").and_then(|height| height.try_into().ok()),
            duration_ms: file.number("d"),
        })
    }

    struct Map(Value);

    impl Map {
        fn get(&self, key: &str) -> Option<&Value> {
            let entries = self.0.as_map()?;
            entries
                .iter()
                .find(|(name, _)| name.as_str() == Some(key))
                .map(|(_, value)| value)
        }

        fn text(&self, key: &str) -> Option<String> {
            self.get(key)?.as_str().map(str::to_owned)
        }

        fn number(&self, key: &str) -> Option<i64> {
            self.get(key)?.as_i64()
        }

        fn bytes(&self, key: &str) -> Option<&[u8]> {
            match self.get(key)? {
                Value::Binary(bytes) => Some(bytes),
                _ => None,
            }
        }

        fn array(&self, key: &str) -> Option<[u8; 32]> {
            self.bytes(key)?.try_into().ok()
        }

        fn map(&self, key: &str) -> Option<Map> {
            self.get(key).filter(|value| value.is_map()).cloned().map(Map)
        }
    }
}

#[cfg(test)]
mod tests {
    use rmpv::Value;

    use super::*;

    const FILE: &str = "0f8fad5b-d9cb-469f-a165-70867728950e";
    const THUMBNAIL: &str = "7c9e6679-7425-40de-944b-e07fc1f90ae7";

    fn text(body: &str) -> Payload {
        Payload::new(PayloadKind::Text, body, "local-1", 1_700_000_000_000)
    }

    fn file(id: &str) -> FileDescriptor {
        FileDescriptor {
            id: id.into(),
            key: [7; 32],
            name: "holiday.jpg".into(),
            mime_type: "image/jpeg".into(),
            size: 123_456,
            sha256: std::array::from_fn(|i| i as u8),
            thumbnail: Some(Thumbnail {
                id: THUMBNAIL.into(),
                key: [9; 32],
                sha256: [1; 32],
            }),
            width: Some(4000),
            height: Some(3000),
            duration_ms: None,
        }
    }

    fn files(files: Vec<FileDescriptor>) -> Payload {
        Payload {
            kind: PayloadKind::Files,
            files,
            ..text("look")
        }
    }

    fn map(entries: &[(&str, Value)]) -> Value {
        Value::Map(
            entries
                .iter()
                .map(|(key, value)| ((*key).into(), value.clone()))
                .collect(),
        )
    }

    fn packed(value: &Value) -> Vec<u8> {
        let mut bytes = Vec::new();
        rmpv::encode::write_value(&mut bytes, value).unwrap();
        bytes
    }

    fn old_file(id: &str, key: usize) -> Value {
        let bytes = |byte: u8, length: usize| Value::Binary(vec![byte; length]);
        let thumbnail = map(&[("i", THUMBNAIL.into()), ("k", bytes(9, 32)), ("h", bytes(1, 32))]);
        map(&[
            ("i", id.into()),
            ("k", bytes(7, key)),
            ("n", "holiday.jpg".into()),
            ("m", "image/jpeg".into()),
            ("s", 123_456.into()),
            ("h", bytes(3, 32)),
            ("t", thumbnail),
        ])
    }

    fn old(entries: &[(&str, Value)]) -> Vec<u8> {
        let mut all = vec![
            ("v", 1.into()),
            ("t", "text".into()),
            ("b", "from before".into()),
            ("c", "old-1".into()),
            ("s", 1_700_000_000_000_i64.into()),
        ];
        all.retain(|(key, _)| entries.iter().all(|(other, _)| key != other));
        all.extend(entries.iter().cloned());
        packed(&map(&all))
    }

    #[test]
    fn everything_in_a_payload_comes_back() {
        let mut payload = files(vec![file(FILE), file(THUMBNAIL)]);
        payload.body = "héllo 👋 @ana".into();
        let at = payload.body.find('@').unwrap();
        payload.mentions = vec![Mention {
            user_id: "ana".into(),
            range: at..at + 4,
        }];
        payload.target = Some(FILE.into());
        payload.attestation = Some(vec![9; 64]);
        payload.profile_key = Some(vec![4; 32]);
        let bytes = payload.encode();
        assert_eq!(bytes[0], 2);
        assert_eq!(Payload::decode(&bytes), Some(payload));
        let unknown = Payload {
            kind: PayloadKind::Unknown("poll".into()),
            ..text("")
        };
        assert_eq!(Payload::decode(&unknown.encode()), Some(unknown));
    }

    #[test]
    fn what_is_no_payload_is_not_read() {
        let mut timeless = text("x");
        timeless.sent_at_ms = 1 << 62;
        for bytes in [
            &[] as &[u8],
            &[1, 2, 3],
            &[3, 10, 1, 120],
            &old(&[("v", 2.into())]),
            &old(&[("s", "never".into())]),
            &timeless.encode(),
        ] {
            assert_eq!(Payload::decode(bytes), None, "{bytes:?}");
        }
    }

    #[test]
    fn version_1_is_still_read() {
        let decoded = Payload::decode(&old(&[("a", Value::Binary(vec![5; 64]))])).unwrap();
        assert_eq!(decoded.kind, PayloadKind::Text);
        assert_eq!(
            (decoded.body.as_str(), decoded.client_id.as_str()),
            ("from before", "old-1")
        );
        assert_eq!(decoded.sent_at_ms, 1_700_000_000_000);
        assert_eq!(decoded.attestation, Some(vec![5; 64]));

        let extra = map(&[("f", Value::Array(vec![old_file("a", 16), old_file("b", 32)]))]);
        let decoded = Payload::decode(&old(&[("t", "files".into()), ("x", extra)])).unwrap();
        assert_eq!(decoded.files.len(), 1, "one whose key cannot be is left out");
        assert_eq!(decoded.files[0].id, "b");
        assert_eq!(decoded.files[0].thumbnail.as_ref().unwrap().id, THUMBNAIL);
    }

    #[test]
    fn a_file_that_could_not_be_opened_is_left_out() {
        let mut proto = files(vec![file("a"), file("b")]);
        proto.body = String::new();
        let mut message = v1::MessagePayload::decode(&proto.encode()[1..]).unwrap();
        message.files[0].key.truncate(16);
        let mut bytes = vec![VERSION];
        bytes.extend(message.encode_to_vec());
        let decoded = Payload::decode(&bytes).unwrap();
        assert_eq!(
            decoded.files.iter().map(|file| file.id.as_str()).collect::<Vec<_>>(),
            ["b"]
        );
    }

    /// The same bytes that RaindropServer's tests expect for this message.
    #[test]
    fn what_is_attested_is_what_the_server_puts_together() {
        let mut payload = Payload::new(PayloadKind::Files, "hi", "c1", 1_700_000_000_000);
        payload.files = vec![FileDescriptor {
            thumbnail: None,
            ..file(&FILE.to_uppercase())
        }];
        let expected = "0000002436663163326433652d346135622d346336642d386537662d3030313132323333343435350000000263310000018bcfe568\
                        000000000566696c6573000000026869000000010000002430663866616435622d643963622d343639662d613136352d37303836\
                        3737323839353065000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f";
        let bytes = payload.attested("6F1C2D3E-4A5B-4C6D-8E7F-001122334455");
        let hex: String = bytes.iter().map(|byte| format!("{byte:02x}")).collect();
        assert_eq!(hex, expected);

        let with_thumbnail = files(vec![file(FILE)]);
        let ids: Vec<_> = with_thumbnail.attested_files().map(|(id, _)| id).collect();
        assert_eq!(ids, [FILE, THUMBNAIL]);
        assert!(!text("hi").attests_files());
    }
}
