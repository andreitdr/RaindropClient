//! Windows: browsers are in the registry.

use std::path::PathBuf;

use windows::{
    Win32::{
        Foundation::{CloseHandle, HANDLE},
        System::Threading::{
            CREATE_NEW_PROCESS_GROUP, CreateProcessW, DeleteProcThreadAttributeList, EXTENDED_STARTUPINFO_PRESENT,
            InitializeProcThreadAttributeList, LPPROC_THREAD_ATTRIBUTE_LIST, OpenProcess,
            PROC_THREAD_ATTRIBUTE_PARENT_PROCESS, PROCESS_CREATE_PROCESS, PROCESS_INFORMATION, STARTUPINFOEXW,
            STARTUPINFOW, UpdateProcThreadAttribute,
        },
        UI::WindowsAndMessaging::{GetShellWindow, GetWindowThreadProcessId},
    },
    core::PWSTR,
};
use windows_registry::{CURRENT_USER, Key, LOCAL_MACHINE};

use crate::{Browser, engine_of};

const BROWSERS: &str = "SOFTWARE\\Clients\\StartMenuInternet";

/// Everything that is offered as a browser, the person's own first.
pub fn installed() -> Vec<Browser> {
    let mut browsers: Vec<Browser> = Vec::new();
    for root in [CURRENT_USER, LOCAL_MACHINE] {
        let Ok(all) = root.open(BROWSERS) else {
            continue;
        };
        for id in all.keys().into_iter().flatten() {
            if let Some(browser) = all.open(&id).ok().and_then(|key| read(&key, &id))
                && !browsers.iter().any(|other| other.path == browser.path)
            {
                browsers.push(browser);
            }
        }
    }
    browsers.sort_by(|a, b| a.name.cmp(&b.name));
    browsers
}

fn read(key: &Key, id: &str) -> Option<Browser> {
    let command = key.open("shell\\open\\command").ok()?.get_string("").ok()?;
    let command = command.trim();
    let program = match command.strip_prefix('"') {
        Some(quoted) => quoted.split('"').next()?,
        None => command,
    };
    let path = PathBuf::from(program);
    // One that was taken away may have left this behind.
    path.exists().then(|| Browser {
        name: key
            .get_string("")
            .ok()
            .filter(|name| !name.is_empty())
            .unwrap_or_else(|| id.to_owned()),
        engine: engine_of(&path),
        path,
        starts_with: vec![program.to_owned()],
    })
}

/// Starts it as the desktop would. Windows counts what a program started as a part of it, so what is heard in a browser
/// that this one had started would be left out of a shared screen as Raindrop's own.
pub fn start(program: &str, arguments: &[String], url: &str) -> Result<(), String> {
    let mut command = format!("\"{program}\"");
    for argument in arguments.iter().map(String::as_str).chain([url]) {
        // The address is this program's own, and has nothing in it that would have to be written otherwise.
        command += &format!(" \"{argument}\"");
    }
    let mut command: Vec<u16> = command.encode_utf16().chain([0]).collect();
    // SAFETY: everything that is pointed to is there until the end of this, and what is opened is closed.
    unsafe {
        let mut desktop = 0;
        GetWindowThreadProcessId(GetShellWindow(), Some(&raw mut desktop));
        let desktop = OpenProcess(PROCESS_CREATE_PROCESS, false, desktop).ok();
        let mut size = 0;
        let _ = InitializeProcThreadAttributeList(None, 1, None, &raw mut size);
        // As much as it asks for, where a pointer may begin.
        let mut room = vec![0usize; size.div_ceil(size_of::<usize>())];
        let attributes = LPPROC_THREAD_ATTRIBUTE_LIST(room.as_mut_ptr().cast());
        let has_attributes =
            desktop.is_some() && InitializeProcThreadAttributeList(Some(attributes), 1, None, &raw mut size).is_ok();
        if has_attributes && let Some(desktop) = &desktop {
            let set = UpdateProcThreadAttribute(
                attributes,
                0,
                PROC_THREAD_ATTRIBUTE_PARENT_PROCESS as usize,
                Some(std::ptr::from_ref(desktop).cast()),
                size_of::<HANDLE>(),
                None,
                None,
            );
            if let Err(error) = set {
                log::warn!("the browser counts as a part of this program: {error}");
            }
        }
        let startup = STARTUPINFOEXW {
            StartupInfo: STARTUPINFOW {
                cb: size_of::<STARTUPINFOEXW>() as u32,
                ..Default::default()
            },
            lpAttributeList: if has_attributes { attributes } else { Default::default() },
        };
        let mut started = PROCESS_INFORMATION::default();
        let created = CreateProcessW(
            None,
            Some(PWSTR(command.as_mut_ptr())),
            None,
            None,
            false,
            EXTENDED_STARTUPINFO_PRESENT | CREATE_NEW_PROCESS_GROUP,
            None,
            None,
            &raw const startup.StartupInfo,
            &raw mut started,
        );
        if has_attributes {
            DeleteProcThreadAttributeList(attributes);
        }
        if let Some(desktop) = desktop {
            let _ = CloseHandle(desktop);
        }
        created.map_err(|error| error.to_string())?;
        let _ = CloseHandle(started.hThread);
        let _ = CloseHandle(started.hProcess);
    }
    Ok(())
}
