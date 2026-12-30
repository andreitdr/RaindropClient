//! The layout of this install, the same for every server. A file of its own, `layout.json`, which the person may edit,
//! copy and share.

use std::{
    fs, io,
    path::{Path, PathBuf},
};

use tokio::sync::watch;

use super::Layout;
use crate::storage::write_whole;

pub struct Layouts {
    file: PathBuf,
    current: watch::Sender<Layout>,
}

impl Layouts {
    /// Without a file it is the usual layout. A file that is no layout is put aside as `layout.json.bad`, so that an
    /// edit gone wrong is not lost.
    pub fn open(folder: &Path) -> io::Result<Self> {
        let file = folder.join("layout.json");
        let saved = match fs::read(&file) {
            Ok(bytes) => match Layout::parse(&String::from_utf8_lossy(&bytes)) {
                Ok(layout) => layout,
                Err(error) => {
                    log::error!("layout: put aside, as it cannot be read: {:?}", error);
                    fs::rename(&file, file.with_extension("json.bad"))?;
                    Layout::default()
                }
            },
            Err(error) if error.kind() == io::ErrorKind::NotFound => Layout::default(),
            Err(error) => return Err(error),
        };
        Ok(Self {
            file,
            current: watch::Sender::new(saved),
        })
    }

    pub fn current(&self) -> Layout {
        self.current.borrow().clone()
    }

    pub fn watch(&self) -> watch::Receiver<Layout> {
        self.current.subscribe()
    }

    /// The usual layout is kept as no file at all, so that a later version's reaches this install.
    pub fn save(&self, layout: Layout) -> io::Result<()> {
        if layout == Layout::default() {
            match fs::remove_file(&self.file) {
                Err(error) if error.kind() != io::ErrorKind::NotFound => return Err(error),
                _ => {}
            }
        } else {
            write_whole(&self.file, layout.to_text().as_bytes())?;
        }
        self.current.send_if_modified(|current| {
            let changed = *current != layout;
            *current = layout;
            changed
        });
        Ok(())
    }
}
