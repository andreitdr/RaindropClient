//! Files on this device: received ones as they came, encrypted, and for as long as the app runs those that were opened.

use std::{
    fs, io,
    path::{Path, PathBuf},
    time::SystemTime,
};

use crate::random;

/// What the encrypted files of all servers may take together. The oldest go first.
const BUDGET: u64 = 512 * 1024 * 1024;

/// In a folder that the system may empty. Everything here waits for the disk.
#[derive(Clone, Debug)]
pub struct FileCache {
    received: PathBuf,
    opened: PathBuf,
    sending: PathBuf,
}

impl FileCache {
    /// Erases what an app that was not closed properly left readable.
    pub fn open(folder: &Path) -> Self {
        let cache = Self {
            received: folder.join("received"),
            opened: folder.join("opened"),
            sending: folder.join("sending"),
        };
        cache.forget_opened();
        cache
    }

    /// Erases every file that can be read without its key, as the app starts and before it goes.
    pub fn forget_opened(&self) {
        for folder in [&self.opened, &self.sending] {
            if let Err(error) = fs::remove_dir_all(folder)
                && error.kind() != io::ErrorKind::NotFound
            {
                log::warn!("files: {} was not erased: {error}", folder.display());
            }
        }
    }

    /// Where the encrypted file with this id is, or goes.
    pub(super) fn received(&self, server: &str, id: &str) -> io::Result<PathBuf> {
        let folder = self.received.join(safe_id(server));
        make_private(&folder)?;
        Ok(folder.join(safe_id(id)))
    }

    /// A new place for a readable copy that keeps its `name`.
    pub fn new_opened(&self, name: &str) -> io::Result<PathBuf> {
        let folder = self.opened.join(random_name());
        make_private(&folder)?;
        Ok(folder.join(safe_name(name)))
    }

    pub(super) fn new_sending(&self) -> io::Result<PathBuf> {
        make_private(&self.sending)?;
        Ok(self.sending.join(random_name()))
    }

    /// Counts `used` as the newest, and erases the oldest when all of them take too much.
    pub(super) fn touch_and_trim(&self, used: &Path) {
        self.trim_to(used, BUDGET);
    }

    fn trim_to(&self, used: &Path, budget: u64) {
        let touched = fs::File::options()
            .append(true)
            .open(used)
            .and_then(|file| file.set_modified(SystemTime::now()));
        if touched.is_err() {
            return;
        }
        let entries = |folder: &Path| fs::read_dir(folder).into_iter().flatten().flatten();
        let mut files: Vec<_> = entries(&self.received)
            .flat_map(|server| entries(&server.path()))
            .filter_map(|file| {
                let about = file.metadata().ok()?;
                Some((about.modified().ok()?, about.len(), file.path()))
            })
            .collect();
        files.sort();
        let mut total: u64 = files.iter().map(|(_, size, _)| size).sum();
        for (_, size, path) in files {
            if total <= budget {
                return;
            }
            if path != used && fs::remove_file(&path).is_ok() {
                total -= size;
            }
        }
    }
}

/// Only the person may look into it: some systems have one such folder for everybody.
fn make_private(folder: &Path) -> io::Result<()> {
    let mut builder = fs::DirBuilder::new();
    builder.recursive(true);
    #[cfg(unix)]
    std::os::unix::fs::DirBuilderExt::mode(&mut builder, 0o700);
    builder.create(folder)
}

fn random_name() -> String {
    random::bytes::<16>().iter().map(|byte| format!("{byte:02x}")).collect()
}

fn safe_id(id: &str) -> String {
    let is_safe = |character: char| character.is_ascii_alphanumeric() || "_-".contains(character);
    id.chars()
        .map(|character| if is_safe(character) { character } else { '_' })
        .collect()
}

const LONGEST_NAME: usize = 120;

/// A name that every system can store a file under, from one that somebody else gave it.
pub fn safe_name(name: &str) -> String {
    let base = name.rsplit(['/', '\\']).next().unwrap_or(name);
    let is_unsafe = |character: char| character.is_control() || "<>:\"|?*".contains(character);
    let base: String = base
        .chars()
        .map(|character| if is_unsafe(character) { '_' } else { character })
        .collect();
    let base = base.trim();
    if base.is_empty() || base == "." || base == ".." {
        return "file".into();
    }
    if base.chars().count() <= LONGEST_NAME {
        return base.to_owned();
    }
    let dot = base
        .rfind('.')
        .filter(|dot| *dot > 0 && base[*dot..].chars().count() <= 17);
    let extension = dot.map_or("", |dot| &base[dot..]);
    let kept = LONGEST_NAME - extension.chars().count();
    base.chars().take(kept).chain(extension.chars()).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_name_cannot_lead_anywhere_else() {
        for (name, safe) in [
            ("photo.jpg", "photo.jpg"),
            ("../../etc/passwd", "passwd"),
            ("C:\\Windows\\a.exe", "a.exe"),
            ("a:b?.txt", "a_b_.txt"),
            ("..", "file"),
            ("  ", "file"),
            ("folder/", "file"),
            ("a\nb", "a_b"),
        ] {
            assert_eq!(safe_name(name), safe);
        }
        let long = format!("{}.jpeg", "ț".repeat(300));
        let safe = safe_name(&long);
        assert_eq!(safe.chars().count(), 120);
        assert!(safe.ends_with("ț.jpeg"));
    }

    #[test]
    fn the_oldest_files_go_when_there_are_too_many_and_opened_ones_with_the_app() {
        let folder = tempfile::tempdir().unwrap();
        let cache = FileCache::open(folder.path());
        let mut paths = Vec::new();
        for i in 0..4 {
            let path = cache.received("ser/ver", &format!("{i}")).unwrap();
            fs::write(&path, [0; 100]).unwrap();
            let at = SystemTime::UNIX_EPOCH + std::time::Duration::from_secs(1000 + i);
            fs::File::options()
                .append(true)
                .open(&path)
                .unwrap()
                .set_modified(at)
                .unwrap();
            paths.push(path);
        }
        cache.trim_to(&paths[0], 250);
        let left: Vec<_> = paths.iter().map(|path| path.exists()).collect();
        assert_eq!(left, [true, false, false, true], "the one in use is the newest");

        let opened = cache.new_opened("a.txt").unwrap();
        fs::write(&opened, "secret").unwrap();
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            let mode = fs::metadata(opened.parent().unwrap()).unwrap().permissions().mode();
            assert_eq!(mode & 0o777, 0o700);
        }
        FileCache::open(folder.path());
        assert!(!opened.exists() && paths[0].exists());
    }
}
