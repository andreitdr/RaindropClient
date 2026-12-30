//! A server to try the apps with, empty at every start: `cargo run -p raindrop_testing --example serve`. It goes on
//! until this is ended, and settings are given as `name=value`.

use raindrop_testing::RaindropServer;

fn main() {
    let settings: Vec<_> = std::env::args().skip(1).collect();
    let settings: Vec<_> = settings.iter().filter_map(|setting| setting.split_once('=')).collect();
    let Some(server) = RaindropServer::start(&settings) else {
        return;
    };
    println!("{}", server.address());
    loop {
        std::thread::park();
    }
}
