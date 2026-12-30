//! On Android, WebRTC's Java half calls functions this library has to export.

fn main() {
    println!("cargo:rerun-if-changed=build.rs");
    if std::env::var("CARGO_CFG_TARGET_OS").is_ok_and(|os| os == "android") {
        webrtc_sys_build::configure_jni_symbols().expect("WebRTC's Java functions");
    }
}
