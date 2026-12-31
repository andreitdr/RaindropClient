//! The bit of WebRTC that LiveKit's Rust interface leaves out, and on Android what its Java half calls.

use std::{env, error::Error};

fn main() -> Result<(), Box<dyn Error>> {
    println!("cargo:rerun-if-changed=build.rs");
    println!("cargo:rerun-if-changed=src/volume.cc");

    // Whoever comes first gets it, for LiveKit's own build too.
    webrtc_sys_build::download_webrtc()?;
    let include = webrtc_sys_build::webrtc_dir().join("include");
    let mut volume = cc::Build::new();
    volume
        .cpp(true)
        .std("c++20")
        .file("src/volume.cc")
        .include(&include)
        .include(include.join("third_party/abseil-cpp"))
        // Those are not ours to put right.
        .warnings(false);
    for (name, value) in webrtc_sys_build::webrtc_defines() {
        volume.define(&name, value.as_deref());
    }
    let system = env::var("CARGO_CFG_TARGET_OS")?;
    // Elsewhere the app has its own.
    if matches!(system.as_str(), "windows" | "linux") {
        println!("cargo:rerun-if-changed=src/capture/camera.cc");
        volume.file("src/capture/camera.cc");
    }
    volume.try_compile("raindrop_webrtc")?;

    if system == "android" {
        webrtc_sys_build::configure_jni_symbols()?;
    }
    Ok(())
}
