use tokio::{net::TcpStream, sync::mpsc};
use tokio_tungstenite::{
    client_async,
    tungstenite::{client::IntoClientRequest, http::HeaderValue},
};

use super::*;
use crate::voice::capture::NoCapture;

const BROWSER: &str = "/Applications/Some Browser.app";

/// A browser whose pages the test opens itself.
struct Told(mpsc::UnboundedSender<String>);

impl Browsers for Told {
    fn open(&self, browser: &str, url: &str) -> Result<(), String> {
        assert_eq!(browser, BROWSER);
        self.0.send(url.into()).map_err(|error| error.to_string())
    }
}

fn host(url: &str) -> &str {
    url.strip_prefix("http://").unwrap().split('/').next().unwrap()
}

async fn get(url: &str, as_host: &str) -> String {
    let mut stream = TcpStream::connect(host(url)).await.unwrap();
    let path = url.split_once(host(url)).unwrap().1;
    // In two halves, as it may come.
    let request = format!("GET {path} HTTP/1.1\r\nHost: {as_host}\r\n\r\n");
    let (first, second) = request.split_at(9);
    stream.write_all(first.as_bytes()).await.unwrap();
    sleep(Duration::from_millis(20)).await;
    stream.write_all(second.as_bytes()).await.unwrap();
    // Not until it ends, as a browser's debugger leaves it open.
    let mut answer = Vec::new();
    let is_whole = |answer: &[u8]| {
        let text = String::from_utf8_lossy(answer).to_lowercase();
        let Some((head, _)) = text.split_once("\r\n\r\n") else {
            return false;
        };
        let length = head
            .split("content-length:")
            .nth(1)
            .and_then(|rest| rest.lines().next());
        let length: usize = length.map_or(0, |length| length.trim().parse().unwrap());
        answer.len() >= head.len() + 4 + length
    };
    while !is_whole(&answer) {
        assert!(stream.read_buf(&mut answer).await.unwrap() > 0, "it ended early");
    }
    String::from_utf8(answer).unwrap()
}

async fn socket(url: &str, name: &str, origin: &str) -> Option<WebSocketStream<TcpStream>> {
    let mut request = format!("{}/{name}", url.replace("http:", "ws:"))
        .into_client_request()
        .unwrap();
    request
        .headers_mut()
        .insert("Origin", HeaderValue::from_str(origin).unwrap());
    let stream = TcpStream::connect(host(url)).await.unwrap();
    client_async(request, stream).await.ok().map(|(socket, _)| socket)
}

async fn asked(pictures: &mut WebSocketStream<TcpStream>) -> serde_json::Value {
    loop {
        if let Message::Text(asked) = pictures.next().await.unwrap().unwrap() {
            return serde_json::from_str(&asked).unwrap();
        }
    }
}

fn wanted(sound: Option<ShareSound>) -> ScreenWanted {
    ScreenWanted {
        id: Some(format!("{TAB}{BROWSER}")),
        size: Size {
            width: 1280,
            height: 720,
        },
        frame_rate: 24,
        sound,
    }
}

enum Filmed {
    Picture(Size, Pixels, Vec<u8>),
    Sound(usize),
    Ended,
}

fn film() -> (Film, mpsc::UnboundedReceiver<Filmed>) {
    let (tell, filmed) = mpsc::unbounded_channel();
    let (hear, end) = (tell.clone(), tell.clone());
    let film = Film::new(
        move |size, pixels, bytes| drop(tell.send(Filmed::Picture(size, pixels, bytes.to_vec()))),
        move || drop(end.send(Filmed::Ended)),
    );
    (
        film.hearing(move |piece| drop(hear.send(Filmed::Sound(piece.len())))),
        filmed,
    )
}

#[tokio::test]
async fn a_tab_is_chosen_on_a_page_that_only_this_computer_reaches() {
    let (tell, mut opened) = mpsc::unbounded_channel();
    let capture = Arc::new(WithTabs::new(Arc::new(NoCapture), Arc::new(Told(tell))));
    let id = format!("{TAB}{BROWSER}");
    let preparing = tokio::spawn({
        let (capture, id) = (capture.clone(), id.clone());
        async move { capture.prepare_screen(Some(&id), true).await }
    });
    let url = opened.recv().await.unwrap();
    let origin = format!("http://{}", host(&url));

    let page = get(&url, host(&url)).await;
    assert!(page.starts_with("HTTP/1.1 200 OK") && page.contains("Choose a tab"));
    assert!(page.contains("default-src 'none'") && !page.contains("{nonce}"));
    // By somebody else's name for this computer, with a secret that is made up, or from a page of theirs.
    assert!(get(&url, "evil.example").await.starts_with("HTTP/1.1 404"));
    let other = format!("{origin}/{}", "0".repeat(32));
    assert!(get(&other, host(&url)).await.starts_with("HTTP/1.1 404"));
    assert!(socket(&url, "pictures", "https://evil.example").await.is_none());

    let mut pictures = socket(&url, "pictures", &origin).await.unwrap();
    let mut sound = socket(&url, "sound", &origin).await.unwrap();
    assert!(socket(&url, "pictures", &origin).await.is_none(), "only once");
    assert_eq!(asked(&mut pictures).await["sound"], false);
    assert!(!preparing.is_finished(), "nothing was chosen yet");
    pictures.send(Message::text(r#"{"sound":true}"#)).await.unwrap();
    assert_eq!(preparing.await.unwrap(), Ok(true));

    let (film, mut filmed) = film();
    let started = capture.start_screen(wanted(Some(ShareSound::Window)), film).await;
    assert_eq!(
        started,
        Ok(ScreenStarted {
            has_sound: true,
            no_sound: None
        })
    );
    assert_eq!(
        asked(&mut pictures).await,
        serde_json::json!({ "sound": true, "width": 1280, "height": 720, "rate": 24 })
    );
    let picture = |width: u32, height: u32, way: u32, length: usize| {
        let head = [width, height, way, 0].into_iter().flat_map(u32::to_le_bytes);
        Message::binary(head.chain(vec![7; length]).collect::<Vec<_>>())
    };
    // The first is not as long as it says.
    for picture in [picture(4, 2, 0, 11), picture(4, 2, 0, 12), picture(2, 2, 3, 16)] {
        pictures.send(picture).await.unwrap();
    }
    for (width, pixels, length) in [(4, Pixels::Nv12, 12), (2, Pixels::Bgra, 16)] {
        let Some(Filmed::Picture(size, way, bytes)) = filmed.recv().await else {
            panic!("not a picture");
        };
        assert_eq!((size.width, way, bytes.len()), (width, pixels, length));
    }
    for _ in 0..3 {
        sound.send(Message::binary(vec![0; 1280])).await.unwrap();
    }
    for _ in 0..2 {
        assert!(matches!(filmed.recv().await, Some(Filmed::Sound(1920))));
    }

    assert!(!capture.set_screen_sound(None).await);
    assert_eq!(asked(&mut pictures).await["sound"], false);
    sound.send(Message::binary(vec![0; 1920])).await.unwrap();
    assert!(capture.set_screen_sound(Some(ShareSound::Window)).await);
    assert_eq!(asked(&mut pictures).await["sound"], true);

    // The person closes the page.
    drop(pictures);
    loop {
        if let Filmed::Ended = filmed.recv().await.unwrap() {
            break;
        }
    }
    let (film, _) = self::film();
    assert!(capture.start_screen(wanted(None), film).await.is_err());
    capture.stop_screen().await;
    sleep(Duration::from_millis(20)).await;
    assert!(
        TcpStream::connect(host(&url)).await.is_err(),
        "nobody is there any more"
    );
}

#[tokio::test]
async fn whoever_closes_the_page_shares_nothing_and_a_silent_tab_says_so() {
    let (tell, mut opened) = mpsc::unbounded_channel();
    let capture = Arc::new(WithTabs::new(Arc::new(NoCapture), Arc::new(Told(tell))));
    let id = format!("{TAB}{BROWSER}");
    for chooses in [false, true] {
        let preparing = tokio::spawn({
            let (capture, id) = (capture.clone(), id.clone());
            async move { capture.prepare_screen(Some(&id), true).await }
        });
        let url = opened.recv().await.unwrap();
        let origin = format!("http://{}", host(&url));
        let mut pictures = socket(&url, "pictures", &origin).await.unwrap();
        if chooses {
            pictures.send(Message::text(r#"{"sound":false}"#)).await.unwrap();
            assert_eq!(preparing.await.unwrap(), Ok(true));
            let (film, _) = film();
            let started = capture
                .start_screen(wanted(Some(ShareSound::Window)), film)
                .await
                .unwrap();
            assert_eq!(
                (started.has_sound, started.no_sound),
                (false, Some(NoSound::TabIsSilent))
            );
        } else {
            drop(pictures);
            assert_eq!(preparing.await.unwrap(), Ok(false));
        }
    }
    let none = WithTabs::new(Arc::new(NoCapture), Arc::new(NoBrowsers));
    assert!(none.prepare_screen(Some(&id), false).await.is_err());
    assert_eq!(none.prepare_screen(Some("screen 1"), false).await, Ok(true));
}

/// Chrome itself, with two tabs that each play a note.
struct Chrome {
    program: String,
    folder: tempfile::TempDir,
    process: Mutex<Option<std::process::Child>>,
}

impl Browsers for Arc<Chrome> {
    fn open(&self, _: &str, url: &str) -> Result<(), String> {
        // Hands the address on to the one that runs, and ends.
        self.run(&[url]).map(drop)
    }
}

impl Chrome {
    fn run(&self, more: &[&str]) -> Result<std::process::Child, String> {
        let started = std::process::Command::new(&self.program)
            .arg(format!("--user-data-dir={}", self.folder.path().display()))
            .args([
                "--no-first-run",
                "--no-default-browser-check",
                "--no-sandbox",
                "--remote-debugging-port=0",
                "--autoplay-policy=no-user-gesture-required",
                "--auto-select-tab-capture-source-by-title=Film",
            ])
            .args(more)
            .spawn();
        started.map_err(|error| error.to_string())
    }

    fn port(&self) -> Option<u16> {
        let said = std::fs::read_to_string(self.folder.path().join("DevToolsActivePort")).ok()?;
        said.lines().next()?.parse().ok()
    }

    /// Every tab, as its debugger lists them.
    async fn tabs(&self) -> Vec<serde_json::Value> {
        let Some(port) = self.port() else {
            return Vec::new();
        };
        let answer = get(
            &format!("http://127.0.0.1:{port}/json/list"),
            &format!("127.0.0.1:{port}"),
        )
        .await;
        let body = answer.split_once("\r\n\r\n").map_or("", |(_, body)| body);
        serde_json::from_str(body).unwrap_or_default()
    }

    async fn tab(&self, title: &str) -> serde_json::Value {
        for _ in 0..150 {
            let tabs = self.tabs().await;
            if let Some(tab) = tabs.into_iter().find(|tab| tab["title"] == title) {
                return tab;
            }
            sleep(Duration::from_millis(200)).await;
        }
        panic!("there is no tab called {title}");
    }

    /// Does something in a tab, as the person's own hand would.
    async fn does(&self, title: &str, method: &str, parameters: serde_json::Value) {
        let tab = self.tab(title).await;
        let url = tab["webSocketDebuggerUrl"].as_str().unwrap();
        let (mut socket, _) = tokio_tungstenite::connect_async(url).await.unwrap();
        let command = serde_json::json!({ "id": 1, "method": method, "params": parameters });
        socket.send(Message::text(command.to_string())).await.unwrap();
        let answer = timeout(Duration::from_secs(10), socket.next()).await;
        let answer = answer.expect("the browser answers").unwrap().unwrap();
        assert!(!answer.to_string().contains("exceptionDetails"), "{answer}");
    }
}

impl Drop for Chrome {
    fn drop(&mut self) {
        if let Some(mut process) = self.process.lock().take() {
            let _ = process.kill();
            let _ = process.wait();
        }
    }
}

/// How much of a frequency is in two channels of sound.
fn strength(sound: &[u8], frequency: f64) -> f64 {
    let samples: Vec<_> = sound
        .as_chunks::<4>()
        .0
        .iter()
        .map(|both| f64::from(i16::from_le_bytes([both[0], both[1]])))
        .collect();
    let turn = frequency * std::f64::consts::TAU / f64::from(raindrop_media_api::SOUND_RATE);
    let parts = samples.iter().enumerate();
    let (real, imaginary) = parts.fold((0., 0.), |(real, imaginary), (at, sample)| {
        let angle = at as f64 * turn;
        (real + sample * angle.cos(), imaginary + sample * angle.sin())
    });
    2. * f64::hypot(real, imaginary) / samples.len() as f64
}

/// Only where `RAINDROP_CHROME` says which, as it opens windows and plays something.
#[tokio::test(flavor = "multi_thread")]
async fn chrome_shares_one_tab_and_not_the_sound_of_another() {
    let Ok(program) = std::env::var("RAINDROP_CHROME") else {
        eprintln!("skipped: no browser to do it with");
        return;
    };
    let chrome = Arc::new(Chrome {
        program,
        folder: tempfile::tempdir().unwrap(),
        process: Mutex::default(),
    });
    let page = |title: &str, colour: &str, frequency: u32| {
        format!(
            "data:text/html,<title>{title}</title><body style='background:{colour}'><p id=p></p><script>\
             const c=new AudioContext(),o=c.createOscillator(),g=c.createGain();g.gain.value=.3;o.frequency.value={frequency};\
             o.connect(g).connect(c.destination);o.start();let n=0;setInterval(()=>p.textContent=n++,50)</script>"
        )
    };
    let (film_page, music_page) = (page("Film", "red", 1_000), page("Music", "blue", 2_000));
    *chrome.process.lock() = Some(chrome.run(&[&film_page, &music_page]).unwrap());
    chrome.tab("Film").await;
    chrome.tab("Music").await;

    let capture = Arc::new(WithTabs::new(Arc::new(NoCapture), Arc::new(chrome.clone())));
    let id = format!("{TAB}chrome");
    let preparing = tokio::spawn({
        let (capture, id) = (capture.clone(), id.clone());
        async move { capture.prepare_screen(Some(&id), true).await }
    });
    let click = serde_json::json!({
        "expression": "document.getElementById('choose').click()", "userGesture": true, "awaitPromise": true,
    });
    chrome.does("Raindrop: share a tab", "Runtime.evaluate", click).await;
    let prepared = timeout(Duration::from_secs(20), preparing).await;
    assert_eq!(prepared.expect("the tab is chosen").unwrap(), Ok(true));

    let sound = Arc::new(Mutex::new(Vec::new()));
    let pictures = Arc::new(Mutex::new(Vec::new()));
    let (hearing, seeing) = (sound.clone(), pictures.clone());
    let film = Film::new(
        move |size, pixels, bytes| {
            // Red is dark, and far from the middle in one of the colours.
            seeing
                .lock()
                .push((size, pixels, bytes[bytes.len() / 2..][..4].to_vec()));
        },
        || {},
    );
    let film = film.hearing(move |piece| hearing.lock().extend_from_slice(piece));
    let started = capture.start_screen(wanted(Some(ShareSound::Window)), film).await;
    assert_eq!(started.map(|started| started.has_sound), Ok(true));

    // It stays the tab that was chosen, when another is in front of it and of Raindrop's page.
    for in_front in ["Film", "Music"] {
        chrome.does(in_front, "Page.bringToFront", serde_json::json!({})).await;
        sleep(Duration::from_secs(1)).await;
        sound.lock().clear();
        pictures.lock().clear();
        sleep(Duration::from_secs(3)).await;
        let (sound, pictures) = (
            std::mem::take(&mut *sound.lock()),
            std::mem::take(&mut *pictures.lock()),
        );
        let (film, music) = (strength(&sound, 1_000.), strength(&sound, 2_000.));
        let seconds = sound.len() as f64 / 4. / f64::from(raindrop_media_api::SOUND_RATE);
        println!(
            "{in_front}: {seconds:.2} s, {film:.0} and {music:.0}, {} pictures of {:?}",
            pictures.len(),
            pictures.first()
        );
        assert!(seconds > 2.7, "only {seconds} seconds came");
        assert!(film > 2_000. && music < film / 50., "{film} {music}");
        assert!(pictures.len() > 15, "only {} pictures", pictures.len());
    }
    capture.stop_screen().await;
}
