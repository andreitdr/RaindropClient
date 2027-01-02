//! Linux: programs say what they open in files of their own.

use std::{
    collections::HashSet,
    env, fs,
    path::{Path, PathBuf},
};

use crate::{Browser, engine_of};

const PAGES: &str = "x-scheme-handler/https";

/// Everything that says it opens web pages.
pub fn installed() -> Vec<Browser> {
    let home = env::var_os("HOME").map(PathBuf::from).unwrap_or_default();
    let own = env::var_os("XDG_DATA_HOME").map_or_else(|| home.join(".local/share"), PathBuf::from);
    let all = env::var("XDG_DATA_DIRS").unwrap_or_default();
    let all = if all.is_empty() {
        "/usr/local/share:/usr/share"
    } else {
        &all
    };
    let others = [
        home.join(".local/share/flatpak/exports/share"),
        "/var/lib/flatpak/exports/share".into(),
        "/var/lib/snapd/desktop".into(),
    ];
    let folders = [own].into_iter().chain(env::split_paths(all)).chain(others);
    let mut seen = HashSet::new();
    let mut browsers = Vec::new();
    for file in folders.flat_map(|folder| {
        fs::read_dir(folder.join("applications"))
            .into_iter()
            .flatten()
            .flatten()
    }) {
        // The first of a name counts, which is the person's own.
        if file.path().extension().is_none_or(|extension| extension != "desktop") || !seen.insert(file.file_name()) {
            continue;
        }
        let Ok(text) = fs::read_to_string(file.path()) else {
            continue;
        };
        if let Some((name, starts_with)) = read(&text) {
            let path = program(&starts_with);
            if !browsers.iter().any(|browser: &Browser| browser.path == path) {
                browsers.push(Browser {
                    engine: engine_of(&path),
                    name,
                    path,
                    starts_with,
                });
            }
        }
    }
    browsers.sort_by(|a, b| a.name.cmp(&b.name));
    browsers
}

/// The name and the command of a browser's file. `None` of anything else.
fn read(text: &str) -> Option<(String, Vec<String>)> {
    let lines = text.lines().skip_while(|line| line.trim() != "[Desktop Entry]").skip(1);
    let lines: Vec<_> = lines
        .take_while(|line| !line.starts_with('['))
        .filter_map(|line| line.split_once('='))
        .map(|(key, value)| (key.trim(), value.trim()))
        .collect();
    let value = |wanted: &str| lines.iter().find(|(key, _)| *key == wanted).map(|(_, value)| *value);
    let is_set = |key: &str| value(key) == Some("true");
    let is_browser = value("MimeType")?.split(';').any(|kind| kind == PAGES);
    if !is_browser || is_set("NoDisplay") || is_set("Hidden") {
        return None;
    }
    let command = words(value("Exec")?);
    (!command.is_empty()).then(|| (value("Name").unwrap_or_default().to_owned(), command))
}

/// The words of a command, without the places for what it opens.
fn words(command: &str) -> Vec<String> {
    let mut words = Vec::new();
    let (mut word, mut is_quoted, mut is_there) = (String::new(), false, false);
    let mut letters = command.chars();
    while let Some(letter) = letters.next() {
        match letter {
            '"' => (is_quoted, is_there) = (!is_quoted, true),
            '\\' if is_quoted => word.extend(letters.next()),
            ' ' | '\t' if !is_quoted => {
                if std::mem::take(&mut is_there) {
                    words.push(std::mem::take(&mut word));
                }
            }
            letter => {
                word.push(letter);
                is_there = true;
            }
        }
    }
    if is_there {
        words.push(word);
    }
    // `@@u %U @@` is how a file of Flatpak's has it.
    words.retain(|word| !(word.len() == 2 && word.starts_with('%')) && !word.starts_with("@@"));
    words
}

/// What runs in the end. In a Flatpak that is an id, as its files are where no other program looks.
fn program(command: &[String]) -> PathBuf {
    let first = Path::new(&command[0]);
    let is_flatpak = first.file_name().is_some_and(|name| name == "flatpak");
    if is_flatpak
        && let Some(id) = command[1..]
            .iter()
            .find(|word| !word.starts_with('-') && word.contains('.'))
    {
        return id.into();
    }
    let found = if first.is_absolute() {
        Some(first.to_owned())
    } else {
        let places = env::var_os("PATH").unwrap_or_default();
        env::split_paths(&places)
            .map(|place| place.join(first))
            .find(|file| file.exists())
    };
    let found = found.unwrap_or_else(|| first.to_owned());
    // A snap is started by one program for all of them.
    if found.starts_with("/snap/bin") {
        return found;
    }
    found.canonicalize().unwrap_or(found)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_file_says_whether_it_is_a_browsers() {
        let chrome = "[Desktop Entry]\nName=Google Chrome\nName[de]=Chrome\nExec=/usr/bin/google-chrome-stable %U\n\
                      MimeType=text/html;x-scheme-handler/https;\n\n[Desktop Action new]\nExec=other\n";
        let (name, command) = read(chrome).unwrap();
        assert_eq!(
            (name.as_str(), command),
            ("Google Chrome", vec!["/usr/bin/google-chrome-stable".to_owned()])
        );
        assert_eq!(read(&chrome.replace("https;", "mailto;")), None);
        assert_eq!(read(&chrome.replace("\n\n", "\nNoDisplay=true\n\n")), None);
        let packed = words("/usr/bin/flatpak run --branch=stable --file-forwarding com.brave.Browser @@u %U @@");
        assert_eq!(packed.len(), 5);
        assert_eq!(program(&packed), Path::new("com.brave.Browser"));
        assert_eq!(
            words(r#""/opt/a b/c" --new "x \"y\"" %u"#),
            ["/opt/a b/c", "--new", "x \"y\""]
        );
    }
}
