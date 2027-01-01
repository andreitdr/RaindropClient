#!/bin/sh
# Writes the Rust for RaindropProto, from ../RaindropProto into crates/raindrop_proto/src/generated. That is committed, so
# run this after a change there and commit what it changed. Nothing else has to be installed.
set -eu
cd "$(dirname "$0")/.."
cargo run --quiet -p raindrop_proto --example generate
git status --short crates/raindrop_proto
