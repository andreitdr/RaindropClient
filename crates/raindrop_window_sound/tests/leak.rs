//! Whether the call is ever in what is shared, against a real sound server whose speakers are none. This program plays a
//! note as a call would, and others play theirs beside it.
//!
//! It runs where `RAINDROP_SOUND_SERVER` is set, as it must not play anything on a person's own. CI has PulseAudio for it
//! once, and PipeWire once.
#![cfg(target_os = "linux")]

use std::{
    io::Write,
    process::{Child, Command, Stdio},
    sync::{Arc, Mutex},
    thread,
    time::{Duration, Instant},
};

use raindrop_media_api::{SOUND_RATE, ShareSound};
use raindrop_window_sound::{Listening, playing, screen_refusal};

const CALL: f32 = 440.;
const FILM: f32 = 1_000.;
const MUSIC: f32 = 2_000.;

fn note(frequency: f32, seconds: u32) -> Vec<u8> {
    let sample = |at: u32| {
        let turn = (f64::from(at) * f64::from(frequency) / f64::from(SOUND_RATE)).fract();
        ((turn * std::f64::consts::TAU).sin() * 8_000.) as i16
    };
    (0..SOUND_RATE * seconds)
        .flat_map(|at| [sample(at); 2])
        .flat_map(i16::to_le_bytes)
        .collect()
}

/// A program of its own that plays a note, until it is dropped.
struct Player(Child);

impl Player {
    fn start(name: &str, frequency: f32) -> Self {
        let mut player = Command::new("pacat")
            .args([
                "--playback",
                "--raw",
                "--format=s16le",
                "--channels=2",
                "--latency-msec=50",
            ])
            .arg(format!("--rate={SOUND_RATE}"))
            .arg(format!("--client-name={name}"))
            .stdin(Stdio::piped())
            .spawn()
            .expect("pacat plays");
        let mut into = player.stdin.take().unwrap();
        thread::spawn(move || into.write_all(&note(frequency, 60)));
        Self(player)
    }
}

impl Drop for Player {
    fn drop(&mut self) {
        let _ = self.0.kill();
        let _ = self.0.wait();
    }
}

/// This program's own, from a stream as WebRTC would open one.
fn plays_as_a_call() {
    use pulseaudio::{AsPlaybackSource, Client, protocol};
    let client = Client::from_env(c"Raindrop").expect("a client");
    let about = protocol::PlaybackStreamParams {
        sample_spec: protocol::SampleSpec {
            format: protocol::SampleFormat::S16Le,
            channels: 2,
            sample_rate: SOUND_RATE,
        },
        channel_map: protocol::ChannelMap::stereo(),
        props: {
            // As every program's that uses the sound server's own library.
            let mut props = protocol::Props::new();
            let process = std::ffi::CString::new(std::process::id().to_string()).unwrap();
            props.set(protocol::Prop::ApplicationProcessId, process);
            props
        },
        cvolume: Some(protocol::ChannelVolume::norm(2)),
        ..Default::default()
    };
    thread::spawn(move || {
        let mut note = std::io::Cursor::new(note(CALL, 60));
        let source = move |into: &mut [u8]| std::io::Read::read(&mut note, into).unwrap();
        let playing = client.create_playback_stream(about, source.as_playback_source());
        let _stream = futures::executor::block_on(playing).expect("it plays");
        thread::sleep(Duration::from_secs(60));
    });
}

/// How much of a frequency is in it: about 8000 where it is played.
fn strength(samples: &[i16], frequency: f32) -> f64 {
    let (mut real, mut imaginary) = (0., 0.);
    for (at, sample) in samples.iter().enumerate() {
        let angle = at as f64 * f64::from(frequency) * std::f64::consts::TAU / f64::from(SOUND_RATE);
        real += f64::from(*sample) * angle.cos();
        imaginary += f64::from(*sample) * angle.sin();
    }
    2. * real.hypot(imaginary) / samples.len() as f64
}

/// The left side of a second of it, after it has settled, and without a break.
fn heard(sound: &ShareSound) -> Vec<i16> {
    let taken = Arc::new(Mutex::new(Vec::new()));
    let taking = taken.clone();
    let came = Arc::new(Mutex::new(Vec::new()));
    let (coming, start) = (came.clone(), Instant::now());
    let listening = Listening::start(sound, None, move |piece| {
        assert_eq!(piece.len(), SOUND_RATE as usize / 100 * 4);
        let (samples, _) = piece.as_chunks::<4>();
        let left = samples.iter().map(|both| i16::from_ne_bytes([both[0], both[1]]));
        taking.lock().unwrap().extend(left);
        coming.lock().unwrap().push(start.elapsed().as_millis());
    });
    let listening = listening.expect("it listens");
    thread::sleep(Duration::from_millis(4_000));
    drop(listening);
    let came = came.lock().unwrap();
    let breaks: Vec<_> = came.windows(2).filter(|pair| pair[1] - pair[0] > 30).collect();
    println!(
        "{sound:?}: {} pieces from {:?} ms on, with breaks at {breaks:?}",
        came.len(),
        came.first()
    );
    let last = came.last().copied().unwrap_or_default();
    assert!(
        breaks.iter().all(|pair| pair[1] + 1_200 < last),
        "it is broken up after it has settled"
    );
    let taken = taken.lock().unwrap();
    assert!(taken.len() > SOUND_RATE as usize, "only {} came", taken.len());
    taken[taken.len() - SOUND_RATE as usize..].to_vec()
}

#[test]
fn a_share_has_what_is_wanted_and_never_the_call() {
    if std::env::var_os("RAINDROP_SOUND_SERVER").is_none() {
        eprintln!("skipped: no sound server to play on");
        return;
    }
    assert_eq!(screen_refusal(), None);
    plays_as_a_call();
    let _film = Player::start("Film", FILM);
    let _music = Player::start("Music", MUSIC);
    thread::sleep(Duration::from_secs(1));

    let programs = playing();
    let names: Vec<_> = programs.iter().map(|program| program.name.as_str()).collect();
    assert_eq!(names, ["Film", "Music"], "the call's own is not offered");

    let expect = |sound: &ShareSound, wanted: &[f32]| {
        let samples = heard(sound);
        for frequency in [CALL, FILM, MUSIC] {
            let strength = strength(&samples, frequency);
            let is_there = wanted.contains(&frequency);
            assert!(
                if is_there { strength > 5_000. } else { strength < 80. },
                "{sound:?}: {strength} of {frequency} Hz, which is {}wanted",
                if is_there { "" } else { "not " }
            );
        }
    };
    expect(&ShareSound::Everything, &[FILM, MUSIC]);
    let film = ShareSound::Program {
        id: programs[0].id.clone(),
    };
    expect(&film, &[FILM]);

    // Whoever begins later is heard too, and whoever ends is gone.
    drop(_music);
    thread::sleep(Duration::from_millis(300));
    expect(&ShareSound::Everything, &[FILM]);
}
