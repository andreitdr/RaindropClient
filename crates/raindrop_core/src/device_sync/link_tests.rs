use tokio::io::{DuplexStream, duplex};

use super::*;

const SOON: Duration = Duration::from_secs(10);

fn root() -> RootSecret {
    RootSecret::from_bytes(&[7; 32]).unwrap()
}

fn key() -> SyncKey {
    SyncKey::generate().unwrap()
}

/// The devices with these keys linked, the second of which dialled the first.
pub async fn joined(laptop: &SyncKey, phone: &SyncKey) -> (Link, Link) {
    join(laptop, phone, MOST_QUEUED).await
}

/// The first holds at most `most_queued` bytes of frames not taken.
async fn join(laptop: &SyncKey, phone: &SyncKey, most_queued: usize) -> (Link, Link) {
    let (mine, theirs) = duplex(1 << 20);
    let accepting = Channel::listen(&root(), laptop.secret.as_slice()).map(|channel| (channel, None));
    let dialling = Channel::dial(&root(), phone.secret.as_slice()).map(|(channel, first)| (channel, Some(first)));
    let (mine, theirs) = tokio::join!(
        Link::open::<DuplexStream>(mine, accepting, most_queued),
        Link::open::<DuplexStream>(theirs, dialling, MOST_QUEUED),
    );
    (mine.unwrap(), theirs.unwrap())
}

async fn pair(most_queued: usize) -> (Link, Link) {
    let (laptop, phone) = (key(), key());
    let (mine, theirs) = join(&laptop, &phone, most_queued).await;
    assert_eq!((mine.peer_key, theirs.peer_key), (phone.public, laptop.public));
    assert!(!mine.is_dialled && theirs.is_dialled);
    (mine, theirs)
}

async fn sends(link: &Link, frames: usize, size: usize) -> Result<(), Closed> {
    for _ in 0..frames {
        link.sender.send(&vec![0; size]).await?;
    }
    Ok(())
}

async fn takes(link: &mut Link, bytes: usize) {
    let taking = async {
        let mut taken = 0;
        while taken < bytes {
            taken += link.frames.next().await.expect("it goes on").len();
        }
        assert_eq!(taken, bytes);
    };
    timeout(SOON, taking).await.expect("all of it soon");
}

#[tokio::test]
async fn it_goes_both_ways_and_ends_on_both_sides() {
    let (mut mine, mut theirs) = pair(MOST_QUEUED).await;
    mine.sender.send(b"one").await.unwrap();
    mine.sender.send(b"").await.unwrap();
    theirs.sender.send(b"two").await.unwrap();
    assert_eq!(theirs.frames.next().await.unwrap(), b"one");
    assert_eq!(theirs.frames.next().await.unwrap(), b"");
    assert_eq!(mine.frames.next().await.unwrap(), b"two");
    drop(mine);
    assert!(theirs.frames.next().await.is_none());
    assert_eq!(theirs.sender.send(b"three").await, Err(Closed));
}

#[tokio::test]
async fn it_is_closed_when_too_much_is_not_taken() {
    let (mine, mut theirs) = pair(10_000).await;
    timeout(SOON, async { while sends(&theirs, 1, 1000).await.is_ok() {} })
        .await
        .unwrap();
    assert!(theirs.frames.next().await.is_none());
    assert_eq!(mine.sender.send(b"x").await, Err(Closed));
}

#[tokio::test]
async fn it_is_not_closed_when_the_frames_are_taken() {
    let (mut mine, theirs) = pair(10_000).await;
    let (sent, ()) = tokio::join!(sends(&theirs, 100, 1000), takes(&mut mine, 100_000));
    sent.unwrap();
    mine.sender.send(b"x").await.unwrap();
}

#[tokio::test]
async fn two_that_send_each_other_much_do_not_wait_for_one_another() {
    let (mut mine, mut theirs) = pair(MOST_QUEUED).await;
    let (sent, sent_back) = timeout(SOON, async {
        tokio::join!(sends(&mine, 20, 1_000_000), sends(&theirs, 20, 1_000_000))
    })
    .await
    .expect("neither waits");
    sent.and(sent_back).unwrap();
    tokio::join!(takes(&mut mine, 20_000_000), takes(&mut theirs, 20_000_000));
}

#[tokio::test]
async fn a_send_that_is_given_up_half_way_ends_it() {
    let (mine, _theirs) = pair(MOST_QUEUED).await;
    // More than fits on the way, and the other side is not given a turn to read.
    let much = vec![0; 8 << 20];
    assert!(futures_util::poll!(Box::pin(mine.sender.send(&much))).is_pending());
    assert_eq!(mine.sender.send(b"x").await, Err(Closed));
}

async fn dials(port: u16, key: &SyncKey) -> Result<Link, LinkError> {
    Link::dial((Ipv4Addr::LOCALHOST, port).into(), &root(), key).await
}

/// Whether the other end has closed it, within a moment.
async fn is_cut_off(socket: &mut TcpStream, within: Duration) -> bool {
    timeout(within, socket.read(&mut [0; 16])).await.is_ok()
}

#[tokio::test]
async fn a_listener_lets_in_who_holds_the_root_over_either_protocol() {
    let (held, laptop, phone) = (root(), key(), key());
    let mut listener = Listener::start(root(), laptop.clone()).unwrap();
    for ip in [IpAddr::from(Ipv4Addr::LOCALHOST), Ipv6Addr::LOCALHOST.into()] {
        let dialling = Link::dial((ip, listener.port).into(), &held, &phone);
        let (dialled, accepted) = tokio::join!(dialling, listener.next());
        assert_eq!(dialled.unwrap().peer_key, laptop.public);
        assert_eq!(accepted.unwrap().peer_key, phone.public);
    }

    let stranger = RootSecret::from_bytes(&[8; 32]).unwrap();
    let refused = Link::dial((Ipv4Addr::LOCALHOST, listener.port).into(), &stranger, &phone).await;
    assert!(matches!(refused, Err(LinkError::Stranger)));

    let port = listener.port;
    drop(listener);
    // Its tasks end when they are next looked at, and until then the system still answers for them.
    let is_gone = async {
        while !matches!(dials(port, &phone).await, Err(LinkError::Unreachable(_))) {
            tokio::task::yield_now().await;
        }
    };
    timeout(SOON, is_gone).await.unwrap();
}

#[tokio::test]
async fn a_listener_turns_away_who_is_not_on_the_local_network() {
    let mut listener = Listener::start_for(root(), key(), |_| false).unwrap();
    assert!(dials(listener.port, &key()).await.is_err());
    assert!(timeout(Duration::from_millis(50), listener.next()).await.is_err());
}

#[tokio::test]
async fn silent_connections_do_not_keep_a_real_device_out() {
    let mut listener = Listener::start(root(), key()).unwrap();
    let mut silent = Vec::new();
    for _ in 0..MOST_PENDING {
        silent.push(TcpStream::connect((Ipv4Addr::LOCALHOST, listener.port)).await.unwrap());
    }
    // One address holds only so many places, and the oldest goes.
    let last = silent.len() - 1;
    assert!(is_cut_off(&mut silent[0], SOON).await);
    assert!(!is_cut_off(&mut silent[last], Duration::from_millis(200)).await);
    let phone = key();
    let (dialled, accepted) = tokio::join!(dials(listener.port, &phone), listener.next());
    assert!(dialled.is_ok());
    assert_eq!(accepted.unwrap().peer_key, phone.public);
}

#[tokio::test]
async fn a_listener_does_not_share_its_port_with_another_program() {
    let mut addresses = vec![
        IpAddr::from(Ipv4Addr::UNSPECIFIED),
        Ipv4Addr::LOCALHOST.into(),
        Ipv6Addr::LOCALHOST.into(),
    ];
    addresses.extend(address::own());
    for ip in addresses {
        // Tokio shares its ports, as others do.
        let mut others = Vec::new();
        for _ in 0..20 {
            others.push(TcpListener::bind((ip, 0)).await.unwrap());
        }
        for other in &others {
            let held = other.local_addr().unwrap().port();
            for unspecified in [IpAddr::from(Ipv4Addr::UNSPECIFIED), Ipv6Addr::UNSPECIFIED.into()] {
                let is_taken = unspecified.is_ipv4() == ip.is_ipv4();
                assert!(!is_taken || listen_on(unspecified, held).is_err(), "{held} at {ip}");
            }
        }
        for _ in 0..20 {
            let listener = Listener::start(root(), key()).unwrap();
            let is_held = others
                .iter()
                .any(|other| other.local_addr().unwrap().port() == listener.port);
            assert!(!is_held, "{} at {ip}", listener.port);
        }
    }
}
