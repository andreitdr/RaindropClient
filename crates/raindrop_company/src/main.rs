//! A server to try the apps with, empty at every start, where Bob is: `cargo run -p raindrop_company`. It goes on until
//! this is ended, and settings are given as `name=value`. With `call` instead of those, Bob and somebody else sit in a
//! call, which needs `livekit-server`; for an Android emulator `RAINDROP_MEDIA_ADDRESS` has to be 10.0.2.2.
//!
//! With `story` there is Dora too, for what is seldom seen. In #general "Tell me a story." gets 240 lines out of her,
//! "Show me another key." has her replace her identity, and after "Good night." the server is gone.
//!
//! `cargo run -p raindrop_company phone 127.0.0.1:5001` is another device for whoever tries an app on that server. It
//! prints the code to pair it with, and says what it hears of the others over the network. A line with `yes` has it let
//! in whoever shows it a number, `search` looks for devices until the next `search`, and `again` has it start over. With
//! `walk` instead of `phone` it does so by itself, a few seconds after it was paired, and lets in whoever it finds then.
//!
//! `cargo run -p raindrop_company desk 127.0.0.1:5001` is the other way round: somebody who is on that server already,
//! and pairs a device once its code is given as a line.

use std::{collections::BTreeMap, net::SocketAddr, sync::Arc, time::Duration};

use parking_lot::Mutex;
use raindrop_company::{Company, OtherDevice, Teller};
use raindrop_core::{
    app::Raindrop,
    device_sync::{
        SyncStatus,
        finding::{self, Announcement, SERVICE},
        session::Stage,
    },
};
use raindrop_discovery::{Discovery, Heard, Service};
use tokio::{
    io::{AsyncBufReadExt, BufReader},
    time::sleep,
};

/// The network this computer is on.
#[derive(Default)]
struct Network(Mutex<Option<Discovery>>);

#[async_trait::async_trait]
impl finding::Discovery for Network {
    async fn start(&self, own: Announcement, heard: finding::Heard) -> Result<(), String> {
        let own = Service {
            name: own.name,
            records: [("v".to_owned(), "1".to_owned()), ("t".to_owned(), own.tag)].into(),
            addresses: Vec::new(),
            port: own.port,
        };
        let started = Discovery::start(SERVICE, own, move |event| match event {
            Heard::Found(found) => {
                println!("found {} at {:?}", found.name, found.addresses);
                heard.found(finding::Service {
                    tag: found.records.get("t").cloned().unwrap_or_default(),
                    name: found.name,
                    addresses: found.addresses,
                    port: found.port,
                });
            }
            Heard::Lost(name) => {
                println!("lost {name}");
                heard.lost(&name);
            }
        });
        *self.0.lock() = Some(started?);
        Ok(())
    }

    async fn stop(&self) {
        *self.0.lock() = None;
    }
}

async fn be_a_phone(server: SocketAddr, by_itself: bool) {
    let phone = OtherDevice::ask(server, Some(Arc::new(Network::default()))).await;
    println!("{}", phone.code());
    phone.is_paired().await;
    println!("paired");
    if by_itself {
        let sync = &phone.app.shared.sync;
        let is_level = |now: &SyncStatus| now.connected.values().any(|device| device.stage == Stage::UpToDate);
        sync.status().wait_for(is_level).await.expect("it goes on");
        sync.stop_watching();
        sleep(Duration::from_secs(8)).await;
        sync.start_over().await.expect("a new key");
        let _searching = sync.search();
        let mut status = sync.status();
        loop {
            let waiting = status.borrow_and_update().connected.values().next().cloned();
            if let Some(device) = waiting.filter(|device| device.check_number.is_some())
                && !status.borrow().approved.contains_key(&device.install_id)
            {
                println!("let in: {:?}", sync.approve(&device).await.ok());
            }
            status.changed().await.expect("it goes on");
        }
    }
    go_on(&phone.app).await;
}

async fn be_a_desk(server: SocketAddr) {
    // Another each time, as the server goes on.
    let name = format!("dora{}", std::process::id());
    let (desk, _folder) = raindrop_company::settle(server, &name, Arc::new(Network::default())).await;
    println!("ready");
    go_on(&desk).await;
}

async fn go_on(app: &Raindrop) {
    let sync = app.shared.sync.clone();
    let (mut status, mut lines) = (sync.status(), BufReader::new(tokio::io::stdin()).lines());
    let (mut said, mut searching) = (BTreeMap::new(), None);
    loop {
        let now = status.borrow_and_update().clone();
        let says = now.connected.values().map(|device| {
            let number = device.check_number.clone().unwrap_or_default();
            let line = format!(
                "{}: {:?}, {} messages, {number}",
                device.device_name, device.stage, device.messages
            );
            (device.key, line)
        });
        let says: BTreeMap<_, _> = says.collect();
        if says != said {
            println!("{:#?}", says.values());
            said = says;
        }
        tokio::select! {
            Ok(()) = status.changed() => {}
            Ok(Some(line)) = lines.next_line() => match line.trim() {
                "yes" => for device in now.connected.values().filter(|device| device.check_number.is_some()) {
                    println!("let in: {:?}", sync.approve(device).await.ok());
                },
                "search" => searching = searching.is_none().then(|| sync.search()),
                "again" => sync.start_over().await.expect("a new key"),
                code if code.starts_with("RDP2-") => println!("{:?}", OtherDevice::pair(app, code).await),
                _ => println!("yes, search, again or a pairing code"),
            }
        }
    }
}

#[tokio::main]
async fn main() {
    let given: Vec<_> = std::env::args().skip(1).collect();
    if let [what, server] = given.as_slice()
        && let Ok(server) = server.parse()
    {
        return match what.as_str() {
            "phone" | "walk" => be_a_phone(server, what == "walk").await,
            _ => be_a_desk(server).await,
        };
    }
    let settings: Vec<_> = given.iter().filter_map(|setting| setting.split_once('=')).collect();
    let company = if given == ["call"] {
        Company::in_a_call().await
    } else {
        Company::start(&settings).await
    };
    if let Some(company) = company {
        let teller = match given.as_slice() {
            [what] if what == "story" => Some(Teller::come(company.address()).await),
            _ => None,
        };
        println!("{}", company.address());
        if let Some(teller) = teller {
            return teller.listen().await;
        }
        // The server ends with this, but not if this is killed.
        #[cfg(unix)]
        {
            use tokio::signal::unix::{SignalKind, signal};
            signal(SignalKind::terminate()).expect("to be told").recv().await;
        }
        #[cfg(not(unix))]
        std::future::pending().await
    }
}
