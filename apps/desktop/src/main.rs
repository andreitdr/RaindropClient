//! Raindrop for Windows and Linux. What it shows and does is `raindrop_app`'s; this draws it.

// A program of its own on Windows, not one in a console.
#![cfg_attr(all(windows, not(debug_assertions)), windows_subsystem = "windows")]

mod chat;
mod convert;
mod feeds;
mod layout;
mod miniature;
mod pictures;
mod platform;
mod playback;
mod secrets;
mod server;
mod shown;
mod tray;
mod voice;
#[cfg(test)]
mod walk;
mod window;

use std::sync::Arc;

slint::include_modules!();

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let Some(only_one) = raindrop_system::OnlyOne::claim() else {
        return Ok(());
    };
    let window = window::Window::open(platform::host()?, Arc::new(platform::ThisSystem), None)?;
    slint::set_xdg_app_id(raindrop_system::DESKTOP_FILE)?;
    let _tray = window.stay(&only_one)?;
    window.run()?;
    Ok(())
}
