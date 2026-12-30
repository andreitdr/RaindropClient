//! Raindrop for Windows and Linux. What it shows and does is `raindrop_app`'s; this draws it.

// A program of its own on Windows, not one in a console.
#![cfg_attr(all(windows, not(debug_assertions)), windows_subsystem = "windows")]

mod convert;
mod miniature;
mod platform;
mod secrets;
mod shown;
#[cfg(test)]
mod walk;
mod window;

use std::sync::Arc;

slint::include_modules!();

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let window = window::Window::open(platform::host()?, Arc::new(platform::ThisSystem))?;
    window.run()?;
    Ok(())
}
