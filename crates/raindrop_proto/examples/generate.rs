//! Regenerates `src/generated/` from RaindropProto, after any change there: `cargo run -p raindrop_proto --example
//! generate`. Nothing else has to be installed.

use std::{error::Error, fs, path::Path};

fn main() -> Result<(), Box<dyn Error>> {
    let here = Path::new(env!("CARGO_MANIFEST_DIR"));
    let protos = here.join("../../../RaindropProto");
    let mut files: Vec<_> = fs::read_dir(protos.join("raindrop/v1"))?
        .map(|entry| entry.map(|entry| entry.path()))
        .collect::<Result<_, _>>()?;
    files.retain(|path| path.extension().is_some_and(|extension| extension == "proto"));
    files.sort();
    let output = here.join("src/generated");
    fs::create_dir_all(&output)?;
    let descriptors = protox::compile(files, [protos])?;
    tonic_prost_build::configure()
        .build_server(true)
        .build_transport(false)
        .out_dir(output)
        .compile_fds(descriptors)?;
    Ok(())
}
