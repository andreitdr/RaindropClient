//! Which browsers there are, and what each is made from. A browser plays all of its tabs as one program, so its windows
//! cannot be shared with their sound as others can. Those made from Chromium hand out a single tab instead.
//!
//! What counts as a browser is what the system opens web pages with. What it is made from is told from the files that it
//! brings along, as there are more browsers than anybody can list.

use std::{
    fs::{self, File},
    io::{Read, Seek, SeekFrom},
    path::{Path, PathBuf},
};

#[cfg(target_os = "linux")]
mod linux;
#[cfg(windows)]
mod windows;

#[cfg(target_os = "linux")]
pub use linux::installed;
#[cfg(windows)]
pub use windows::installed;

/// What a browser is made from.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum Engine {
    Chromium,
    /// Firefox's.
    Gecko,
    /// Safari's.
    WebKit,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Browser {
    pub name: String,
    /// The program, or the app on a Mac.
    pub path: PathBuf,
    /// `None` of one that nothing is known of.
    pub engine: Option<Engine>,
    /// What starts it, before the address. Empty on a Mac, where the system does.
    pub starts_with: Vec<String>,
}

/// On a Mac the app asks the system, and a phone's has no windows.
#[cfg(not(any(windows, target_os = "linux")))]
pub fn installed() -> Vec<Browser> {
    Vec::new()
}

impl Browser {
    pub fn new(name: String, path: PathBuf) -> Self {
        Self {
            engine: engine_of(&path),
            name,
            path,
            starts_with: Vec::new(),
        }
    }

    /// Whether `program` is this one: itself, or what it has beside it, as some are started by a script.
    pub fn is(&self, program: &Path) -> bool {
        self.path == program || !is_shared(program) && self.path.parent() == program.parent()
    }

    /// Opens a page in it. It goes on by itself, whatever becomes of this program.
    pub fn open(&self, url: &str) -> Result<(), String> {
        let (program, arguments) = self.starts_with.split_first().ok_or("nothing starts it")?;
        #[cfg(windows)]
        return windows::start(program, arguments, url);
        #[cfg(not(windows))]
        {
            use std::process::{Command, Stdio};
            let mut browser = Command::new(program);
            let quiet = browser.args(arguments).arg(url).stdin(Stdio::null());
            let started = quiet.stdout(Stdio::null()).stderr(Stdio::null()).spawn();
            let mut started = started.map_err(|error| error.to_string())?;
            // Whoever starts one has to hear its end.
            std::thread::spawn(move || started.wait());
            Ok(())
        }
    }
}

/// Whether many programs are in this one's folder that have nothing to do with each other.
fn is_shared(program: &Path) -> bool {
    let folder = program.parent().map(|folder| folder.to_string_lossy().to_lowercase());
    folder.is_none_or(|folder| {
        ["/bin", "/sbin", "/applications", "/utilities", "\\windowsapps"]
            .iter()
            .any(|end| folder.ends_with(end))
    })
}

/// The one of them that a window's program is, if it is a browser.
pub fn which<'a>(browsers: &'a [Browser], program: &Path) -> Option<&'a Browser> {
    browsers.iter().find(|browser| browser.is(program))
}

/// What a program is made from, if that is one of the three.
pub fn engine_of(program: &Path) -> Option<Engine> {
    if program.extension().is_some_and(|extension| extension == "app") {
        return engine_of_app(program);
    }
    let real = program.canonicalize().unwrap_or_else(|_| program.to_owned());
    let folder = real.parent().filter(|_| !is_shared(&real));
    folder.and_then(engine_in).or_else(|| known(program))
}

/// From what is in the folder of a program, or right below it: Chromium's are in one with the version's name on Windows.
fn engine_in(folder: &Path) -> Option<Engine> {
    let has = |folder: &Path, files: &[&str]| files.iter().any(|file| folder.join(file).exists());
    if has(folder, &["libxul.so", "xul.dll"]) {
        return Some(Engine::Gecko);
    }
    let chromium = ["chrome_100_percent.pak"];
    let below = fs::read_dir(folder).into_iter().flatten().flatten();
    let is_chromium = has(folder, &chromium) || below.map(|entry| entry.path()).any(|below| has(&below, &chromium));
    is_chromium.then_some(Engine::Chromium)
}

fn engine_of_app(app: &Path) -> Option<Engine> {
    let contents = app.join("Contents");
    if contents.join("MacOS/XUL").exists() {
        return Some(Engine::Gecko);
    }
    let frameworks = fs::read_dir(contents.join("Frameworks"))
        .into_iter()
        .flatten()
        .flatten();
    let mut resources = frameworks.map(|framework| framework.path().join("Resources/chrome_100_percent.pak"));
    if resources.any(|file| file.exists()) {
        return Some(Engine::Chromium);
    }
    let programs = fs::read_dir(contents.join("MacOS")).into_iter().flatten().flatten();
    let is_webkit = programs.map(|program| program.path()).any(|program| {
        let uses = uses(&program).unwrap_or_default();
        ["/WebKit.framework/", "/Safari.framework/"]
            .iter()
            .any(|framework| uses.contains(framework))
    });
    is_webkit.then_some(Engine::WebKit)
}

/// The libraries that a Mac's program names, among what else is at the beginning of each of its parts.
fn uses(program: &Path) -> std::io::Result<String> {
    const HEAD: u64 = 64 * 1024;
    let mut file = File::open(program)?;
    let mut read = |from: u64| -> std::io::Result<Vec<u8>> {
        let mut head = Vec::new();
        file.seek(SeekFrom::Start(from))?;
        file.by_ref().take(HEAD).read_to_end(&mut head)?;
        Ok(head)
    };
    let mut all = read(0)?;
    // One for several processors begins with where the program for each is.
    if all.starts_with(&[0xca, 0xfe, 0xba, 0xbe]) {
        let number = |at: usize| -> u64 {
            let bytes = all.get(at..at + 4).and_then(|bytes| bytes.try_into().ok());
            bytes.map_or(0, u32::from_be_bytes).into()
        };
        let parts: Vec<_> = (0..number(4).min(8) as usize)
            .map(|part| number(8 + part * 20 + 8))
            .collect();
        for part in parts {
            all.extend(read(part)?);
        }
    }
    Ok(String::from_utf8_lossy(&all).into_owned())
}

/// By the name alone, for those that are packed away where nobody sees their files.
fn known(program: &Path) -> Option<Engine> {
    let name = program.file_name()?.to_string_lossy().to_lowercase();
    let is_one_of = |names: &[&str]| names.iter().any(|known| name.contains(known));
    if is_one_of(&["chrom", "brave", "edge", "opera", "vivaldi", "thorium"]) {
        Some(Engine::Chromium)
    } else if is_one_of(&[
        "firefox",
        "librewolf",
        "waterfox",
        "floorp",
        "zen_browser",
        "torbrowser",
    ]) {
        Some(Engine::Gecko)
    } else if is_one_of(&["epiphany"]) {
        Some(Engine::WebKit)
    } else {
        None
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn file(path: PathBuf, bytes: &[u8]) -> PathBuf {
        fs::create_dir_all(path.parent().unwrap()).unwrap();
        fs::write(&path, bytes).unwrap();
        path
    }

    #[test]
    fn what_a_browser_is_made_from_shows_in_its_files() {
        let folder = tempfile::tempdir().unwrap();
        let at = |path: &str| folder.path().join(path);
        // Chrome on Windows, one on Linux, and Firefox on both.
        let chrome = file(at("Chrome/Application/chrome.exe"), b"");
        file(at("Chrome/Application/140.0.1.2/chrome_100_percent.pak"), b"");
        assert_eq!(engine_of(&chrome), Some(Engine::Chromium));
        let some = file(at("opt/some/browser"), b"");
        assert_eq!(engine_of(&some), None);
        file(at("opt/some/chrome_100_percent.pak"), b"");
        assert_eq!(engine_of(&some), Some(Engine::Chromium));
        let fox = file(at("lib/renamed/fox"), b"");
        file(at("lib/renamed/libxul.so"), b"");
        assert_eq!(engine_of(&fox), Some(Engine::Gecko));
        // What is in a folder with everything else says nothing.
        file(at("usr/bin/chrome_100_percent.pak"), b"");
        assert_eq!(engine_of(&file(at("usr/bin/ladybird"), b"")), None);
        assert_eq!(engine_of(Path::new("/snap/bin/firefox")), Some(Engine::Gecko));
        assert_eq!(engine_of(Path::new("com.google.Chrome")), Some(Engine::Chromium));
        assert_eq!(engine_of(Path::new("org.gnome.Epiphany")), Some(Engine::WebKit));

        // Macs' apps, one of them for two processors.
        file(
            at("A.app/Contents/Frameworks/A Framework.framework/Resources/chrome_100_percent.pak"),
            b"",
        );
        assert_eq!(engine_of(&at("A.app")), Some(Engine::Chromium));
        file(at("B.app/Contents/MacOS/XUL"), b"");
        assert_eq!(engine_of(&at("B.app")), Some(Engine::Gecko));
        let mut two = vec![0xca, 0xfe, 0xba, 0xbe, 0, 0, 0, 2];
        for offset in [70_000u32, 140_000] {
            two.extend([[0; 4], [0; 4], offset.to_be_bytes(), [0; 4], [0; 4]].concat());
        }
        two.resize(140_000, 0);
        two.extend(b"/System/Library/Frameworks/WebKit.framework/Versions/A/WebKit");
        file(at("C.app/Contents/MacOS/C"), &two);
        assert_eq!(engine_of(&at("C.app")), Some(Engine::WebKit));
        file(at("D.app/Contents/MacOS/D"), b"its own");
        assert_eq!(engine_of(&at("D.app")), None);
    }

    #[test]
    fn a_window_belongs_to_a_browser_or_to_none() {
        let browser = |path: &str| Browser::new(path.into(), path.into());
        let all = [
            browser("/opt/google/chrome/google-chrome"),
            browser("/usr/bin/epiphany"),
            browser("/Applications/Safari.app"),
        ];
        let name = |program: &str| which(&all, Path::new(program)).map(|browser| browser.name.as_str());
        assert_eq!(
            name("/opt/google/chrome/chrome"),
            Some("/opt/google/chrome/google-chrome")
        );
        assert_eq!(name("/usr/bin/epiphany"), Some("/usr/bin/epiphany"));
        assert_eq!(name("/usr/bin/vlc"), None);
        assert_eq!(name("/Applications/Safari.app"), Some("/Applications/Safari.app"));
        assert_eq!(name("/Applications/Music.app"), None);
    }

    #[cfg(target_os = "macos")]
    #[test]
    fn safari_is_known() {
        assert_eq!(engine_of(Path::new("/Applications/Safari.app")), Some(Engine::WebKit));
    }
}
