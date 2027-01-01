//! Which files a server takes. It decides; this only says so before anything is sent.

use raindrop_proto::v1::AttachmentPolicy;

use super::extension;

const FRAME: usize = 256 * 1024;

#[derive(Clone, Debug, PartialEq)]
pub struct Policy(AttachmentPolicy);

impl Policy {
    /// `None` when the server takes no files at all.
    pub fn new(policy: AttachmentPolicy) -> Option<Self> {
        policy.enabled.then_some(Self(policy))
    }

    /// Why the server would not take a file with this name and size, in words for the person.
    pub fn refusal(&self, name: &str, size: u64) -> Option<String> {
        let policy = &self.0;
        let extension = extension(name);
        if extension.is_empty() {
            if !policy.allow_files_without_extension {
                return Some("This server does not accept files without an extension.".into());
            }
        } else {
            let is_blocked = policy.blocked_extensions.contains(&extension);
            let allowed = policy.allowed_extensions.as_ref();
            if is_blocked || allowed.is_some_and(|allowed| !allowed.extensions.contains(&extension)) {
                return Some(format!(".{extension} files aren't allowed on this server."));
            }
        }
        let limit = policy.maximum_file_bytes_by_extension.get(&extension);
        let limit = u64::try_from(*limit.unwrap_or(&policy.maximum_file_bytes)).unwrap_or(0);
        (size > limit).then(|| {
            let of_these = match extension.as_str() {
                "" => String::new(),
                extension => format!(" for .{extension} files"),
            };
            format!(
                "{name} is larger than the {} this server accepts{of_these}.",
                show_size(limit)
            )
        })
    }

    /// How many files go in one message.
    pub fn most_files(&self) -> usize {
        usize::try_from(self.0.maximum_files_per_message).unwrap_or(0)
    }

    pub(super) fn takes_thumbnail(&self, size: usize) -> bool {
        i64::try_from(size).is_ok_and(|size| size <= self.0.maximum_thumbnail_bytes)
    }

    /// Whether the owner lets files like this be shown in the conversation.
    pub fn previews(&self, extension: &str) -> bool {
        self.0.preview_extensions.iter().any(|shown| shown == extension)
    }

    /// Whether an image of this size is fetched without being asked for.
    pub fn loads_by_itself(&self, size: u64) -> bool {
        i64::try_from(size).is_ok_and(|size| size <= self.0.preview_auto_load_maximum_bytes)
    }
}

/// How much of a file goes in one frame of an upload.
pub(super) fn frame_size(stated: i32) -> usize {
    usize::try_from(stated).ok().filter(|size| *size > 0).unwrap_or(FRAME)
}

/// A size in words, such as "1.5 MB".
pub fn show_size(bytes: u64) -> String {
    if bytes < 1024 {
        return format!("{bytes} B");
    }
    let mut value = bytes as f64 / 1024.0;
    let mut unit = "KB";
    for larger in ["MB", "GB", "TB"] {
        if value < 1024.0 {
            break;
        }
        (value, unit) = (value / 1024.0, larger);
    }
    let digits = usize::from(value < 10.0 && value.fract() != 0.0);
    format!("{value:.digits$} {unit}")
}

#[cfg(test)]
mod tests {
    use raindrop_proto::v1::ExtensionList;

    use super::*;

    fn policy(change: impl FnOnce(&mut AttachmentPolicy)) -> Policy {
        let mut policy = AttachmentPolicy {
            enabled: true,
            maximum_file_bytes: 1000,
            maximum_file_bytes_by_extension: [("mp4".to_owned(), 5_000)].into(),
            blocked_extensions: vec!["exe".into()],
            allow_files_without_extension: true,
            preview_extensions: vec!["png".into()],
            preview_auto_load_maximum_bytes: 100,
            ..Default::default()
        };
        change(&mut policy);
        Policy::new(policy).unwrap()
    }

    #[test]
    fn what_the_server_would_refuse_is_said_before_it_is_sent() {
        let usual = policy(|_| {});
        assert_eq!(usual.refusal("a.png", 1000), None);
        assert_eq!(usual.refusal("a.MP4", 5000), None);
        assert_eq!(usual.refusal("README", 10), None);
        assert_eq!(
            usual.refusal("a.EXE", 1).unwrap(),
            ".exe files aren't allowed on this server."
        );
        assert_eq!(
            usual.refusal("a.png", 1001).unwrap(),
            "a.png is larger than the 1000 B this server accepts for .png files."
        );
        assert_eq!(
            usual.refusal("README", 1001).unwrap(),
            "README is larger than the 1000 B this server accepts."
        );
        let strict = policy(|policy| {
            policy.allow_files_without_extension = false;
            policy.allowed_extensions = Some(ExtensionList {
                extensions: vec!["png".into()],
            });
        });
        assert_eq!(strict.refusal("a.png", 1), None);
        assert!(strict.refusal("a.mp4", 1).unwrap().starts_with(".mp4 files"));
        assert!(strict.refusal("README", 1).unwrap().contains("without an extension"));
        assert!(usual.previews("png") && !usual.previews("svg"));
        assert!(usual.loads_by_itself(100) && !usual.loads_by_itself(101));
        assert_eq!(Policy::new(AttachmentPolicy::default()), None);
    }

    #[test]
    fn sizes_are_short() {
        for (bytes, shown) in [
            (0, "0 B"),
            (1023, "1023 B"),
            (1024, "1 KB"),
            (1536, "1.5 KB"),
            (15 * 1024 + 512, "16 KB"),
            (25 * 1024 * 1024, "25 MB"),
            (3 << 40, "3 TB"),
        ] {
            assert_eq!(show_size(bytes), shown);
        }
    }
}
