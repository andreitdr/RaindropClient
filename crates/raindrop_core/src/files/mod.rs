//! Files sent in messages: each encrypted under a key of its own that travels inside the message.

mod cache;
mod content;
mod policy;
mod preview;
#[cfg(test)]
mod tests;
mod transfers;

pub use cache::{FileCache, safe_name};
pub use content::{Content, Format};
pub use policy::{Policy, show_size};
pub(crate) use preview::on_white;
pub use preview::{PreviewKind, Still, Stills};
pub use transfers::{FileError, Files, OutgoingFile, Received};

/// What follows the last dot of a file's name, in lower case, or nothing when that could not be an extension. The
/// server is told this much of a file, and refuses anything else.
pub fn extension(name: &str) -> String {
    let base = name.rsplit(['/', '\\']).next().unwrap_or(name);
    let after_dot = base.rsplit_once('.').filter(|(before, _)| !before.is_empty());
    let extension = after_dot.map_or("", |(_, extension)| extension).to_ascii_lowercase();
    let is_one = (1..=16).contains(&extension.len())
        && extension
            .bytes()
            .all(|byte| byte.is_ascii_lowercase() || byte.is_ascii_digit());
    if is_one { extension } else { String::new() }
}

/// The kind of file that `name` says it is, for whoever receives it.
pub fn mime_type(name: &str) -> String {
    mime_guess::from_path(name).first_or_octet_stream().to_string()
}
