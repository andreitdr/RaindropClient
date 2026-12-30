//! Files on a real server.

use std::{
    fs,
    path::Path,
    sync::{Arc, Mutex},
};

use raindrop_crypto::attachment;
use raindrop_testing::RaindropServer;

use super::*;
use crate::testing::{Member, NoStills};

fn files(member: &Member, folder: &Path) -> Files {
    let (api, cache) = (member.session.api.clone(), FileCache::open(folder));
    Files::new(api, "server", cache, Arc::new(NoStills), true)
}

fn outgoing(folder: &Path, name: &str, bytes: &[u8]) -> OutgoingFile {
    let path = folder.join(name);
    fs::write(&path, bytes).unwrap();
    OutgoingFile {
        path,
        name: name.into(),
        size: bytes.len() as u64,
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn a_file_arrives_as_it_was_and_only_if_it_is_what_it_says() {
    let Some(server) = RaindropServer::start(&[]) else {
        return;
    };
    let ana = Member::join(&server, "ana").await;
    let channel = ana.make_channel("general", "text").await;
    let (mine, here, there) = (
        tempfile::tempdir().unwrap(),
        tempfile::tempdir().unwrap(),
        tempfile::tempdir().unwrap(),
    );
    let sending = files(&ana, here.path());
    assert!(sending.policy().await.unwrap().is_some());

    // More than one frame, and than one segment.
    let bytes: Vec<u8> = (0..700_000_u32).map(|i| (i % 251) as u8).collect();
    let told = Mutex::new(Vec::new());
    let progress = |done| told.lock().unwrap().push(done);
    let note = outgoing(mine.path(), "note.txt", &bytes);
    let sent = sending.send(&channel, &note, &progress).await.unwrap();
    let told = told.into_inner().unwrap();
    assert!(
        told.len() > 2 && told.is_sorted() && told.last() == Some(&1.0),
        "{told:?}"
    );
    assert_eq!(
        (sent.name.as_str(), sent.mime_type.as_str()),
        ("note.txt", "text/plain")
    );
    assert_eq!(fs::read_dir(here.path().join("sending")).unwrap().count(), 0);

    let image = image::DynamicImage::new_rgb8(900, 600);
    let picture = mine.path().join("picture.png");
    image.save(&picture).unwrap();
    let picture = outgoing(mine.path(), "picture.png", &fs::read(&picture).unwrap());
    let picture = sending.send(&channel, &picture, &|_| {}).await.unwrap();
    assert_eq!((picture.width, picture.height), (Some(900), Some(600)));

    // Somebody else gets what the message says about them: here, the same person on another device's folder.
    let receiving = files(&ana, there.path());
    let received = |file: &crate::messages::payload::FileDescriptor| Received {
        ciphertext_size: attachment::ciphertext_length(file.size),
        file: file.clone(),
        report: None,
    };
    // Half of it came before the network went.
    let half = receiving_half(there.path(), &sent.id);
    let opened = receiving.open(&received(&sent), false, &|_| {}).await;
    assert!(
        matches!(opened, Err(FileError::Crypto(_))),
        "what was there is not the file's"
    );
    assert!(!half.exists());
    let opened = receiving.open(&received(&sent), false, &|_| {}).await.unwrap();
    assert_eq!(fs::read(&opened).unwrap(), bytes);
    assert_eq!(opened.file_name().unwrap(), "note.txt");
    let whole = fs::read(&half).unwrap();
    fs::write(&half, &whole[..300_000]).unwrap();
    let again = files(&ana, there.path());
    assert!(!opened.exists(), "a new start leaves nothing readable");
    let opened = again.open(&received(&sent), false, &|_| {}).await.unwrap();
    assert_eq!(fs::read(&opened).unwrap(), bytes);

    let thumbnail = picture.thumbnail.clone().unwrap();
    let thumbnail = receiving.thumbnail(&thumbnail, None).await.unwrap();
    assert!(image::load_from_memory(&thumbnail).is_ok());

    let program = [&b"\x7fELF\x02\x01\x01"[..], &[0; 100]].concat();
    let disguised = outgoing(mine.path(), "holiday.mp4", &program);
    let refused = sending.send(&channel, &disguised, &|_| {}).await.unwrap_err();
    assert_eq!(
        refused.to_string(),
        "holiday.mp4: This .mp4 file is actually a Linux or Android program."
    );
    // One sent by an app that does not look.
    for (name, opens_if_asked) in [("holiday.mp4", false), ("holiday.png", true)] {
        let bytes: &[u8] = if opens_if_asked { b"just text" } else { &program };
        let honest = outgoing(mine.path(), "honest.txt", b"");
        fs::write(&honest.path, if opens_if_asked { bytes } else { b"placeholder" }).unwrap();
        let mut sent = send_unchecked(&sending, &channel, mine.path(), bytes).await;
        sent.name = name.into();
        let received = received(&sent);
        let refused = receiving.open(&received, false, &|_| {}).await.unwrap_err();
        assert!(matches!(refused, FileError::NotAsNamed(_)), "{refused}");
        assert_eq!(receiving.open(&received, true, &|_| {}).await.is_ok(), opens_if_asked);
    }
    sending.cancel([&sent, &picture]).await;
    let gone = files(&ana, tempfile::tempdir().unwrap().path());
    let gone = gone.open(&received(&sent), false, &|_| {}).await.unwrap_err();
    assert_eq!(gone.explain(), "This file is no longer on the server.");
}

fn receiving_half(folder: &Path, id: &str) -> std::path::PathBuf {
    let folder = folder.join("received").join("server");
    fs::create_dir_all(&folder).unwrap();
    let path = folder.join(id);
    fs::write(&path, [7; 1000]).unwrap();
    path
}

/// Sends a program or a text under a name that lets it pass, for the message to lie about afterwards.
async fn send_unchecked(
    files: &Files,
    channel: &str,
    folder: &Path,
    bytes: &[u8],
) -> crate::messages::payload::FileDescriptor {
    let name = if bytes.starts_with(b"\x7fELF") {
        "tool.elf"
    } else {
        "text.txt"
    };
    let file = outgoing(folder, name, bytes);
    files.send(channel, &file, &|_| {}).await.unwrap()
}
