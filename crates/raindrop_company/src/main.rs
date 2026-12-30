//! A server to try the apps with, empty at every start, where Bob is: `cargo run -p raindrop_company`. It goes on until
//! this is ended, and settings are given as `name=value`.

use raindrop_company::Company;

#[tokio::main]
async fn main() {
    let settings: Vec<_> = std::env::args().skip(1).collect();
    let settings: Vec<_> = settings.iter().filter_map(|setting| setting.split_once('=')).collect();
    if let Some(company) = Company::start(&settings).await {
        println!("{}", company.address());
        std::future::pending().await
    }
}
