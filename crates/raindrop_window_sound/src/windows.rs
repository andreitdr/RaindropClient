use std::{
    collections::{HashMap, VecDeque},
    sync::{
        Arc,
        atomic::{AtomicBool, Ordering::Relaxed},
        mpsc,
    },
    thread::{self, JoinHandle},
};

use raindrop_media_api::{NoSound, Program, SOUND_RATE, ShareSound};
use wasapi::{AudioClient, DeviceEnumerator, Direction, Role, SampleType, StreamMode, WasapiError, WaveFormat};
use windows::{
    Win32::{
        Foundation::{CloseHandle, HWND, LPARAM},
        System::{
            Diagnostics::ToolHelp::{
                CreateToolhelp32Snapshot, PROCESSENTRY32W, Process32FirstW, Process32NextW, TH32CS_SNAPPROCESS,
            },
            Threading::{
                GetCurrentProcessId, OpenProcess, PROCESS_NAME_WIN32, PROCESS_QUERY_LIMITED_INFORMATION,
                QueryFullProcessImageNameW,
            },
        },
        UI::WindowsAndMessaging::{EnumChildWindows, GetWindowThreadProcessId},
    },
    core::{BOOL, PWSTR},
};

use crate::family;

/// The first Windows that takes one program's sound apart: 10, of May 2020. Microsoft promises it only from 20348 on, but
/// it is there, and other programs rely on it. Where it is not after all, it does not start, and the person is told.
const FIRST_BUILD: u32 = 19_041;

/// The program that all windows of apps from the Store belong to, whoever fills them.
const FRAMES: &str = "applicationframehost.exe";

/// Two channels of 16 bits.
const BYTES_AT_ONCE: usize = 4;

/// How much sound is handed on at a time: 10 ms.
const PIECE: usize = SOUND_RATE as usize / 100 * BYTES_AT_ONCE;

/// How long is waited for more before it is asked whether to go on, in milliseconds. A program that is silent plays
/// nothing at all.
const PATIENCE: u32 = 200;

/// Why the sound of a window, which is known by its handle, cannot be shared. It is asked again just before it is, as
/// Windows would take everything but this app's sound for a window that has closed.
pub fn refusal(window: u64) -> Option<NoSound> {
    if let Some(why) = screen_refusal() {
        return Some(why);
    }
    let Some(owner) = owner(window) else {
        return Some(NoSound::WindowClosed);
    };
    // SAFETY: it asks for nothing.
    let own = unsafe { GetCurrentProcessId() };
    family::refusal(owner, own, &parents())
}

/// Why what the whole device plays cannot be shared.
pub fn screen_refusal() -> Option<NoSound> {
    (windows_version::OsVersion::current().build < FIRST_BUILD).then_some(NoSound::NeedsNewerSystem)
}

/// Where the program is that a window belongs to.
pub fn program(window: u64) -> Option<String> {
    path(owner(window)?)
}

/// A window says whose it is, so nobody has to be asked.
pub fn playing() -> Vec<Program> {
    Vec::new()
}

/// The program that a window shows. Those from the Store are drawn into the frame of another, and `None` of one that is
/// put away, as it is out of its frame then.
fn owner(window: u64) -> Option<u32> {
    let window = HWND(window as *mut _);
    let owner = maker(window)?;
    let is_frame = path(owner).is_some_and(|path| path.to_lowercase().ends_with(FRAMES));
    if !is_frame {
        return Some(owner);
    }
    let mut looking = Inside {
        frame: owner,
        found: None,
    };
    // SAFETY: `looking` is there until it returns, and nothing else touches it meanwhile.
    unsafe {
        let _ = EnumChildWindows(Some(window), Some(look), LPARAM(&raw mut looking as isize));
    }
    looking.found
}

struct Inside {
    frame: u32,
    found: Option<u32>,
}

unsafe extern "system" fn look(window: HWND, looking: LPARAM) -> BOOL {
    // SAFETY: what `owner` hands over, for as long as this is called.
    let looking = unsafe { &mut *(looking.0 as *mut Inside) };
    looking.found = maker(window).filter(|maker| *maker != looking.frame);
    looking.found.is_none().into()
}

fn maker(window: HWND) -> Option<u32> {
    let mut owner = 0;
    // SAFETY: a number that is no window's is refused, and the answer has a place to go.
    let thread = unsafe { GetWindowThreadProcessId(window, Some(&raw mut owner)) };
    (thread != 0 && owner != 0).then_some(owner)
}

fn path(process: u32) -> Option<String> {
    let mut path = [0; 1024];
    let mut length = path.len() as u32;
    // SAFETY: the name has as much room as is said, and the process is let go of again.
    let named = unsafe {
        let process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, false, process).ok()?;
        let name = PWSTR(path.as_mut_ptr());
        let named = QueryFullProcessImageNameW(process, PROCESS_NAME_WIN32, name, &raw mut length);
        let _ = CloseHandle(process);
        named
    };
    named.ok()?;
    Some(String::from_utf16_lossy(&path[..length as usize]))
}

/// Which program each was started by.
fn parents() -> HashMap<u32, u32> {
    let mut parents = HashMap::new();
    // SAFETY: the list is closed below, and the entry says how large it is, as the functions want it.
    unsafe {
        let Ok(list) = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0) else {
            return parents;
        };
        let mut entry = PROCESSENTRY32W {
            dwSize: size_of::<PROCESSENTRY32W>() as u32,
            ..Default::default()
        };
        let mut more = Process32FirstW(list, &raw mut entry);
        while more.is_ok() {
            parents.insert(entry.th32ProcessID, entry.th32ParentProcessID);
            more = Process32NextW(list, &raw mut entry);
        }
        let _ = CloseHandle(list);
    }
    parents
}

/// The id of the microphone that Windows uses for calls, as WebRTC lists it.
pub fn usual_microphone() -> Option<String> {
    usual(Direction::Capture)
}

/// The same of the speaker.
pub fn usual_speaker() -> Option<String> {
    usual(Direction::Render)
}

/// On a thread of its own, as the one that asks may have been set up for something else.
fn usual(direction: Direction) -> Option<String> {
    let asking = thread::spawn(move || {
        let _ = windows_core::init_mta();
        DeviceEnumerator::new()?
            .get_default_device_for_role(direction, Role::Communications)?
            .get_id()
    });
    match asking.join().ok()? {
        Ok(id) => Some(id),
        Err(error) => {
            log::warn!("Windows names no default device: {error}");
            None
        }
    }
}

/// Whose sound it is.
#[derive(Clone, Copy)]
enum Whose {
    /// This program's, and that of all it started.
    Only(u32),
    /// Everybody else's.
    AllBut(u32),
}

/// Heard until it is dropped.
pub struct Listening {
    is_over: Arc<AtomicBool>,
    thread: Option<JoinHandle<()>>,
}

impl Listening {
    /// `take` gets pieces of 10 ms, as [`SOUND_RATE`] says.
    pub fn start(
        sound: &ShareSound,
        window: Option<u64>,
        take: impl Fn(&[u8]) + Send + 'static,
    ) -> Result<Self, String> {
        let whose = match sound {
            ShareSound::Everything => {
                // SAFETY: it asks for nothing.
                Whose::AllBut(unsafe { GetCurrentProcessId() })
            }
            ShareSound::Window => {
                let window = window.ok_or("it is no window")?;
                if let Some(why) = refusal(window) {
                    return Err(format!("{why:?}"));
                }
                Whose::Only(owner(window).ok_or("the window has closed")?)
            }
            ShareSound::Program { .. } => return Err("a window says whose it is here".into()),
        };
        let is_over = Arc::<AtomicBool>::default();
        let (tell, told) = mpsc::channel();
        let ending = is_over.clone();
        let thread = thread::Builder::new()
            .name("raindrop-share-sound".into())
            .spawn(move || {
                let started = Stream::start(whose);
                let _ = tell.send(started.as_ref().map(drop).map_err(ToString::to_string));
                if let Ok(stream) = started
                    && let Err(error) = stream.go_on(&ending, take)
                {
                    log::warn!("the sound of a share stopped: {error}");
                }
            })
            .map_err(|error| error.to_string())?;
        // Dropped if it did not start, which waits for the thread.
        let sound = Self {
            is_over,
            thread: Some(thread),
        };
        told.recv().map_err(|error| error.to_string())??;
        Ok(sound)
    }
}

impl Drop for Listening {
    fn drop(&mut self) {
        self.is_over.store(true, Relaxed);
        if let Some(thread) = self.thread.take() {
            let _ = thread.join();
        }
    }
}

struct Stream {
    client: AudioClient,
    capture: wasapi::AudioCaptureClient,
    event: wasapi::Handle,
}

impl Stream {
    /// On the thread that goes on listening.
    fn start(whose: Whose) -> Result<Self, WasapiError> {
        // It is no error if this thread has it already.
        let _ = windows_core::init_mta();
        let bits = 16;
        let format = WaveFormat::new(bits, bits, SampleType::Int, SOUND_RATE as usize, 2, None);
        let (process, is_only) = match whose {
            Whose::Only(process) => (process, true),
            Whose::AllBut(process) => (process, false),
        };
        let mut client = AudioClient::new_application_loopback_client(process, is_only).join()?;
        let mode = StreamMode::EventsShared {
            autoconvert: true,
            buffer_duration_hns: 0,
        };
        client.initialize_client(&format, Direction::Capture, mode, None)?;
        let event = client.set_get_eventhandle()?;
        let capture = client.get_audiocaptureclient()?;
        client.start_stream()?;
        Ok(Self { client, capture, event })
    }

    fn go_on(self, is_over: &AtomicBool, take: impl Fn(&[u8])) -> Result<(), WasapiError> {
        let mut heard = VecDeque::new();
        while !is_over.load(Relaxed) {
            while self.capture.get_next_packet_size()?.is_some_and(|frames| frames > 0) {
                self.capture.read_from_device_to_deque(&mut heard)?;
            }
            while heard.len() >= PIECE {
                let piece: Vec<u8> = heard.drain(..PIECE).collect();
                take(&piece);
            }
            // Running out of time means silence.
            let _ = self.event.wait_for_event(PATIENCE);
        }
        self.client.stop_stream()
    }
}
