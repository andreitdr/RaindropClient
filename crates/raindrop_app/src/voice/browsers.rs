//! The person's browsers, for sharing one of their tabs.

use std::{path::Path, sync::Arc};

use raindrop_browsers::{Browser, Engine, installed, which};
use raindrop_core::voice::{Browsers, capture::NoSound};

use super::CallSystem;

/// `None` where the crate asks the system by itself: on Windows and Linux.
pub(crate) struct SystemBrowsers(pub Option<Arc<dyn CallSystem>>);

impl SystemBrowsers {
    /// Looks at their files, so it may take a moment.
    pub fn all(&self) -> Vec<Browser> {
        let Some(system) = &self.0 else {
            return installed();
        };
        let browsers = system.browsers().into_iter();
        browsers
            .map(|browser| Browser::new(browser.name, browser.path.into()))
            .collect()
    }
}

impl Browsers for SystemBrowsers {
    fn open(&self, browser: &str, url: &str) -> Result<(), String> {
        if let Some(system) = &self.0 {
            return system
                .open_page(browser.into(), url.into())
                .map_err(|error| error.to_string());
        }
        let browsers = self.all();
        let browser = browsers.iter().find(|known| known.path == Path::new(browser));
        browser.ok_or("it is not there any more")?.open(url)
    }
}

/// Why a program's sound is not shared as that of a window, if it is a browser's: all of its tabs would be in it.
pub(super) fn refusal(browsers: &[Browser], program: Option<&str>) -> Option<(NoSound, String)> {
    let browser = which(browsers, Path::new(program?))?;
    let why = match browser.engine {
        Some(Engine::Chromium) => NoSound::SharesTabs,
        Some(Engine::Gecko | Engine::WebKit) => NoSound::MixesTabs,
        None => NoSound::UnknownBrowser,
    };
    Some((why, browser.name.clone()))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_browsers_window_never_has_sound_whatever_it_is_made_from() {
        let browser = |path: &str, engine| Browser {
            name: "One".into(),
            path: path.into(),
            engine,
            starts_with: Vec::new(),
        };
        let all = [
            browser("/a/chrome/run", Some(Engine::Chromium)),
            browser("/a/fox/run", Some(Engine::Gecko)),
            browser("/a/kit/run", Some(Engine::WebKit)),
            browser("/a/other/run", None),
        ];
        let why = |program| refusal(&all, Some(program)).map(|(why, _)| why);
        assert_eq!(why("/a/chrome/run"), Some(NoSound::SharesTabs));
        assert_eq!(why("/a/fox/run"), Some(NoSound::MixesTabs));
        assert_eq!(why("/a/kit/run"), Some(NoSound::MixesTabs));
        assert_eq!(why("/a/other/run"), Some(NoSound::UnknownBrowser));
        assert_eq!(why("/a/film/run"), None);
        assert_eq!(refusal(&all, None), None);
    }
}
