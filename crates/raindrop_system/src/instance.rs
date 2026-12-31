//! One Raindrop at a time, which matters on Windows: a second one would race the first over the same identity and the same
//! messages. Opening it again brings back the window of the one that runs, wherever that has gone.

#[cfg(not(windows))]
mod system {
    /// There is no other. Linux has desktops that start the app that is there again.
    pub struct OnlyOne;

    impl OnlyOne {
        pub fn claim() -> Option<Self> {
            Some(Self)
        }

        pub fn on_wake(&self, _: impl Fn() + Send + 'static) {}
    }
}

#[cfg(windows)]
mod system {
    use std::{
        thread,
        time::{Duration, Instant},
    };

    use windows::{
        Win32::{
            Foundation::{CloseHandle, ERROR_ALREADY_EXISTS, GetLastError, HANDLE, WAIT_OBJECT_0},
            System::Threading::{
                CreateEventW, CreateMutexW, EVENT_MODIFY_STATE, INFINITE, OpenEventW, SetEvent, WaitForSingleObject,
            },
            UI::WindowsAndMessaging::{ASFW_ANY, AllowSetForegroundWindow},
        },
        core::{PCWSTR, w},
    };

    /// Each person who is signed in to the computer has their own.
    const RUNS: PCWSTR = w!(r"Local\Raindrop.Client.SingleInstance");
    const WAKE: PCWSTR = w!(r"Local\Raindrop.Client.ShowWindow");

    /// How long the first may take from its start until it can be woken, or to end.
    const PATIENCE: Duration = Duration::from_secs(5);

    /// Held for as long as the program runs.
    pub struct OnlyOne {
        _runs: Handle,
        wake: Handle,
    }

    struct Handle(HANDLE);

    // SAFETY: a handle is a number that any thread may use.
    unsafe impl Send for Handle {}

    impl Drop for Handle {
        fn drop(&mut self) {
            // SAFETY: it is closed once, here.
            let _ = unsafe { CloseHandle(self.0) };
        }
    }

    impl OnlyOne {
        /// `None` when another runs, which shows its window now.
        pub fn claim() -> Option<Self> {
            let deadline = Instant::now() + PATIENCE;
            loop {
                // SAFETY: the names are constants, and what is returned is ours.
                let runs = unsafe { CreateMutexW(None, false, RUNS) };
                let is_taken = unsafe { GetLastError() } == ERROR_ALREADY_EXISTS;
                let runs = match runs {
                    Ok(runs) => Handle(runs),
                    // By somebody whose program this one may not touch.
                    Err(_) => return None,
                };
                if !is_taken {
                    // SAFETY: as above. Each time it is set wakes one wait.
                    let wake = unsafe { CreateEventW(None, false, false, WAKE) }.ok()?;
                    return Some(Self {
                        _runs: runs,
                        wake: Handle(wake),
                    });
                }
                drop(runs);
                // SAFETY: as above.
                if let Ok(wake) = unsafe { OpenEventW(EVENT_MODIFY_STATE, false, WAKE) } {
                    let wake = Handle(wake);
                    // SAFETY: the handle is open. This one was just started by the person, so that its right to come to
                    // the front is passed on.
                    unsafe {
                        let _ = AllowSetForegroundWindow(ASFW_ANY);
                        let _ = SetEvent(wake.0);
                    }
                    return None;
                }
                if Instant::now() > deadline {
                    return None;
                }
                thread::sleep(Duration::from_millis(50));
            }
        }

        /// Whenever the app is opened again.
        pub fn on_wake(&self, woken: impl Fn() + Send + 'static) {
            let wake = self.wake.0.0 as usize;
            thread::spawn(move || {
                let wake = HANDLE(wake as *mut _);
                // SAFETY: the handle is open for as long as the program runs.
                while unsafe { WaitForSingleObject(wake, INFINITE) } == WAIT_OBJECT_0 {
                    woken();
                }
            });
        }
    }
}

pub use system::OnlyOne;
