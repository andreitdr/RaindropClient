//! Writes the Swift and Kotlin that call this crate. The builds of both apps run it.

fn main() {
    uniffi::uniffi_bindgen_main();
}
