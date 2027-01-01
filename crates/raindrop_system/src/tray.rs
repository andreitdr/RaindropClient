//! Whether there is a tray to find a hidden app in.

/// Windows always has one. On Linux it is the desktop's choice, and GNOME has none by itself.
#[cfg(not(target_os = "linux"))]
pub fn has_tray() -> bool {
    true
}

#[cfg(target_os = "linux")]
pub fn has_tray() -> bool {
    /// GNOME's extension has the older name.
    const WATCHERS: [&str; 2] = ["org.kde.StatusNotifierWatcher", "org.freedesktop.StatusNotifierWatcher"];

    let Ok(bus) = zbus::blocking::Connection::session() else {
        return false;
    };
    WATCHERS.into_iter().any(|watcher| {
        let watched = zbus::blocking::Proxy::new(&bus, watcher, "/StatusNotifierWatcher", watcher);
        watched
            .and_then(|watched| watched.get_property("IsStatusNotifierHostRegistered"))
            .unwrap_or_default()
    })
}
