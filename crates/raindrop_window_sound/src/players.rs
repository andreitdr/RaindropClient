//! Who plays something on Linux, which of them are heard, and how they sound together. Apart from the sound server, so that
//! every system can test it.

use std::{
    collections::{HashMap, HashSet, VecDeque},
    fs,
};

use raindrop_media_api::{Program, SOUND_RATE};

/// How much is handed on at a time: 10 ms of two channels.
const FRAMES: usize = SOUND_RATE as usize / 100;
pub const PIECE: usize = FRAMES * 2;

/// What a stream has to have before it is heard, as it does not come as evenly as it is taken: 60 ms. Each time that was
/// too little it doubles, so that it is heard without a break however large the pieces are in which a server gives it.
const TO_BEGIN: usize = PIECE * 6;
const MOST_TO_BEGIN: usize = PIECE * 48;

/// What may wait beyond that. Anything more would be later and later, so the oldest is left out.
const TO_SPARE: usize = PIECE * 24;

/// Whose sound it is.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Whose {
    Everybody,
    /// This process's, and those of all that it started.
    Family(u32),
    /// As [`playing`] names it.
    Program(String),
}

/// Somebody who plays something.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Player {
    /// The stream's number.
    pub input: u32,
    pub process: Option<u32>,
    pub binary: String,
    pub name: String,
    /// It hands on what others play, so that would be heard twice, and the call with it.
    pub is_filter: bool,
}

impl Player {
    fn id(&self) -> String {
        self.process
            .map_or_else(|| self.name.clone(), |process| process.to_string())
    }

    fn label(&self) -> String {
        let name = if self.name.is_empty() { &self.binary } else { &self.name };
        name.clone()
    }
}

/// This program, as it must not be heard: a call would hear itself.
pub struct Own {
    process: u32,
    binary: String,
}

impl Own {
    pub fn find() -> Self {
        let program = std::env::current_exe().unwrap_or_default();
        Self {
            process: std::process::id(),
            binary: program.file_name().unwrap_or_default().to_string_lossy().into_owned(),
        }
    }

    fn is(&self, player: &Player) -> bool {
        player.process == Some(self.process) || !self.binary.is_empty() && player.binary == self.binary
    }
}

/// Which streams are heard. `parent` says who started a process.
pub fn wanted(whose: &Whose, own: &Own, players: &[Player], parent: impl Fn(u32) -> Option<u32>) -> HashSet<u32> {
    let belongs_to = |process: u32, root: u32| {
        let ancestors = std::iter::successors(Some(process), |process| parent(*process));
        // The numbers are used again, so a family may seem to go in circles.
        ancestors.take(64).any(|ancestor| ancestor == root)
    };
    let is_wanted = |player: &&Player| {
        !player.is_filter
            && !own.is(player)
            && match whose {
                // Somebody who does not say who they are might be anybody, this program too.
                Whose::Everybody => player.process.is_some() || !player.binary.is_empty() || !player.name.is_empty(),
                Whose::Family(root) => player.process.is_some_and(|process| belongs_to(process, *root)),
                Whose::Program(id) => player.id() == *id,
            }
    };
    players.iter().filter(is_wanted).map(|player| player.input).collect()
}

pub fn programs(players: &[Player], own: &Own) -> Vec<Program> {
    let mut programs: Vec<Program> = Vec::new();
    for player in players.iter().filter(|player| !player.is_filter && !own.is(player)) {
        let id = player.id();
        if !id.is_empty() && !programs.iter().any(|program| program.id == id) {
            let path = player
                .process
                .and_then(|process| fs::read_link(format!("/proc/{process}/exe")).ok());
            programs.push(Program {
                id,
                name: player.label(),
                path: path.map(|path| path.to_string_lossy().into_owned()),
            });
        }
    }
    programs.sort_by_key(|program| program.name.to_lowercase());
    programs
}

/// What each stream has given, and is not heard yet.
#[derive(Default)]
pub struct Mixer(HashMap<u32, Waiting>);

struct Waiting {
    samples: VecDeque<i16>,
    to_begin: usize,
    /// It has had enough once, and not run out since.
    is_heard: bool,
}

impl Mixer {
    pub fn give(&mut self, stream: u32, bytes: &[u8]) {
        let waiting = self.0.entry(stream).or_insert_with(|| Waiting {
            samples: VecDeque::new(),
            to_begin: TO_BEGIN,
            is_heard: false,
        });
        waiting
            .samples
            .extend(bytes.as_chunks().0.iter().copied().map(i16::from_le_bytes));
        let most = waiting.to_begin + TO_SPARE;
        if waiting.samples.len() > most {
            // Both channels of it.
            let late = (waiting.samples.len() - waiting.to_begin) & !1;
            waiting.samples.drain(..late);
        }
    }

    /// It has ended, and what is left of it is of no use.
    pub fn forget(&mut self, stream: u32) {
        self.0.remove(&stream);
    }

    /// The next 10 ms of all of them together. `None` while nobody plays.
    pub fn take(&mut self) -> Option<Vec<i16>> {
        let mut all = vec![0i32; PIECE];
        let mut is_any = false;
        for waiting in self.0.values_mut() {
            waiting.is_heard |= waiting.samples.len() >= waiting.to_begin;
            if !waiting.is_heard {
                continue;
            }
            is_any = true;
            let there = waiting.samples.len().min(PIECE);
            for (sum, sample) in all.iter_mut().zip(waiting.samples.drain(..there)) {
                *sum += i32::from(sample);
            }
            if there < PIECE {
                waiting.is_heard = false;
                waiting.to_begin = (waiting.to_begin * 2).min(MOST_TO_BEGIN);
            }
        }
        let limited = |sample: i32| sample.clamp(i16::MIN.into(), i16::MAX.into()) as i16;
        is_any.then(|| all.into_iter().map(limited).collect())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn player(input: u32, process: u32, binary: &str) -> Player {
        Player {
            input,
            process: Some(process),
            binary: binary.into(),
            name: binary.to_uppercase(),
            is_filter: false,
        }
    }

    fn own() -> Own {
        Own {
            process: 30,
            binary: "raindrop".into(),
        }
    }

    #[test]
    fn the_call_is_never_heard_whoever_is_wanted() {
        // A terminal (20) has started this (30), another one (31) and a player (40). A browser (50) plays from a part (51).
        let parent = |process| match process {
            20 => Some(1),
            30 | 31 | 40 => Some(20),
            50 => Some(1),
            51 => Some(50),
            _ => None,
        };
        let filter = Player {
            is_filter: true,
            ..player(6, 60, "easyeffects")
        };
        let nobody = Player {
            input: 7,
            ..Player::default()
        };
        let players = [
            player(1, 30, "raindrop"),
            player(2, 31, "raindrop"),
            player(3, 40, "mpv"),
            player(4, 51, "chrome"),
            filter,
            nobody,
        ];
        let heard = |whose: Whose| {
            let mut heard: Vec<_> = wanted(&whose, &own(), &players, parent).into_iter().collect();
            heard.sort_unstable();
            heard
        };
        assert_eq!(heard(Whose::Everybody), [3, 4]);
        let this = Own::find();
        assert!(this.is(&player(1, std::process::id(), "renamed")) && this.is(&player(1, 1, &this.binary)));
        assert_eq!(heard(Whose::Family(50)), [4]);
        assert_eq!(heard(Whose::Family(20)), [3], "the terminal's window, without the call");
        assert_eq!(heard(Whose::Family(30)), []);
        assert_eq!(heard(Whose::Program("40".into())), [3]);
        assert_eq!(heard(Whose::Program("30".into())), []);
        // Numbers that are used again.
        assert!(wanted(&Whose::Family(9), &own(), &players, |process| Some(process ^ 1)).is_empty());
    }

    #[test]
    fn a_program_that_plays_twice_is_listed_once_and_this_one_never() {
        let players = [
            player(1, 30, "raindrop"),
            player(2, 40, "mpv"),
            player(3, 40, "mpv"),
            player(4, 51, "chrome"),
        ];
        let names: Vec<_> = programs(&players, &own())
            .into_iter()
            .map(|program| (program.id, program.name))
            .collect();
        assert_eq!(names, [("51".into(), "CHROME".into()), ("40".into(), "MPV".to_owned())]);
    }

    fn give(mixer: &mut Mixer, stream: u32, sample: i16, pieces: usize) {
        mixer.give(stream, &sample.to_le_bytes().repeat(PIECE * pieces));
    }

    #[test]
    fn what_plays_at_once_is_added_up() {
        let mut mixer = Mixer::default();
        give(&mut mixer, 1, 100, 5);
        assert_eq!(mixer.take(), None, "it waits for a little more");
        give(&mut mixer, 1, 100, 20);
        give(&mut mixer, 2, 20, 6);
        assert_eq!(mixer.take(), Some(vec![120; PIECE]));
        // One begins later, and is too loud with the others.
        give(&mut mixer, 3, i16::MAX, 6);
        assert_eq!(mixer.take(), Some(vec![i16::MAX; PIECE]));
        mixer.forget(3);
        for _ in 0..4 {
            assert_eq!(mixer.take(), Some(vec![120; PIECE]));
        }
        assert_eq!(mixer.take(), Some(vec![100; PIECE]), "the second has run out");
    }

    #[test]
    fn it_is_heard_without_a_break_however_large_the_pieces_are() {
        for every in [1, 7, 20, 40] {
            let mut mixer = Mixer::default();
            let mut breaks = Vec::new();
            for at in 0..1_000 {
                if at % every == 0 {
                    give(&mut mixer, 1, 100, every);
                }
                if mixer.take() != Some(vec![100; PIECE]) {
                    breaks.push(at);
                }
            }
            assert!(breaks.iter().all(|at| *at < 250), "{every}: {breaks:?}");
        }
    }

    #[test]
    fn nothing_gets_later_and_later() {
        let mut mixer = Mixer::default();
        for _ in 0..100 {
            give(&mut mixer, 1, 5, 2);
            mixer.take();
        }
        assert!(mixer.0[&1].samples.len() <= TO_BEGIN + TO_SPARE);
    }
}
