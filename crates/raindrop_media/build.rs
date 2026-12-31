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
    volume.try_compile("raindrop_volume")?;

    if env::var("CARGO_CFG_TARGET_OS")? == "android" {
        webrtc_sys_build::configure_jni_symbols()?;
    }
    Ok(())
}
