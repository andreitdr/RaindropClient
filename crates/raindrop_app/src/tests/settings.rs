//! Settings, wherever they are.

use super::*;
use crate::page::Nav;

fn nav(page: &Page) -> &Nav {
    page.nav.as_ref().expect("the list beside it")
}

#[tokio::test(flavor = "multi_thread")]
async fn this_devices_settings_are_beside_their_list_where_there_is_room() {
    let device = Device::new();
    device.begins().await;
    device.sees("Add a server").await;
    let light = device.app.window().paint;
    device.app.clone().open_settings();
    let page = device.sees("Servers on this device").await.page();
    assert_eq!(page.nav, None);
    device.sees("No servers connected yet.").await;
    device.press("Dark").await;
    device.finds("dark", |_| device.app.window().paint.dark).await;

    device.app.set_width(900.);
    let screen = device.finds("a list", |page| page.nav.is_some()).await;
    let page = screen.page();
    assert_eq!(nav(&page).heading, "Appearance");
    assert_eq!(
        nav(&page).groups[2].nothing.as_deref(),
        Some("No servers connected yet.")
    );
    device.press("Match system").await;
    device.finds("light", |_| device.app.window().paint == light).await;

    device.press("Chat").await;
    let screen = device.sees("Keep messages").await;
    assert_eq!(nav(&screen.page()).heading, "Chat");
    let settings = &device.app.core().shared.settings;
    screen.switch("typing", false);
    let is_off = |page: &Page| {
        let mut rows = page.sections.iter().flat_map(|section| &section.rows);
        rows.any(|row| matches!(row, Row::Switch { on: false, .. }))
    };
    device.finds("off", is_off).await;
    assert!(!settings.sends_typing());

    // Fewer days ask first, and more do not.
    screen.choose("keep", "90");
    device.press("Cancel").await;
    device.sees("Keep messages").await;
    assert_eq!(settings.keep_days(), None);
    screen.choose("keep", "90");
    device.sees("Every message older than 90 days is erased now").await;
    device.press("Erase older messages").await;
    let keeps = |label: &'static str| {
        move |page: &Page| {
            let mut rows = page.sections.iter().flat_map(|section| &section.rows);
            rows.any(|row| matches!(row, Row::Choice { chosen, .. } if chosen == label))
        }
    };
    device.finds("90 days", keeps("90")).await;
    screen.choose("keep", "365");
    device.finds("a year", keeps("365")).await;

    device.app.set_width(500.);
    device.finds("no list", |page| page.nav.is_none()).await;
    device.closes("Servers on this device").await;
}

#[tokio::test(flavor = "multi_thread")]
async fn a_paired_device_is_removed_and_set_up_again() {
    let Some(server) = RaindropServer::start(&[]) else {
        return;
    };
    let laptop = Device::new();
    laptop.app.set_width(900.);
    laptop.begins().await;
    laptop.joins(&server, "Home", "alice").await;
    laptop.app.clone().open_settings();
    laptop.press("Identity & devices").await;
    laptop.sees("This is your only device.").await;
    let phone = Device::new();
    phone.press("I use Raindrop on another device").await;
    laptop.pairs(&phone, &server).await;
    phone.is_in("Home").await;
    let is_known = |page: &Page| !said(page).iter().any(|said| said.contains("only device"));
    laptop.finds("two devices", is_known).await;

    phone.app.clone().open_settings();
    phone.press("Identity & devices").await;
    phone.press("Rename").await;
    phone.write("Name", "Phone").await;
    phone.press("Save").await;
    phone.sees("Phone").await;
    laptop.sees("Phone").await;

    laptop.press("Home").await;
    laptop.sees("End-to-end encrypted on Home").await;
    laptop.press("Username").await;
    laptop.write("Username", "a").await;
    laptop.press("Save").await;
    laptop.sees("between 3 and 32 characters").await;
    laptop.write("Username", "ada").await;
    laptop.press("Save").await;
    laptop.sees("ada").await;

    phone.closes("Identity & devices").await;
    phone.closes("Settings").await;
    laptop.press("Remove").await;
    laptop.sees("It will be signed out").await;
    laptop.press("Remove").await;
    let is_alone = |page: &Page| !pressable(page).iter().any(|(_, label)| label == "Remove");
    laptop.finds("one device", is_alone).await;
    phone.press("Set this device up again").await;
    phone.is_in("Home").await;
}

#[tokio::test(flavor = "multi_thread")]
async fn old_words_and_codes_stop_working() {
    let Some(server) = RaindropServer::start(&[]) else {
        return;
    };
    let laptop = Device::new();
    let old = laptop.begins().await;
    laptop.joins(&server, "Home", "alice").await;
    laptop.app.clone().open_settings();
    laptop.press("Identity & devices").await;

    laptop
        .sees("Off. Anyone who learns your recovery words could add a device.")
        .await;
    laptop.press("Authenticator").await;
    laptop.press("Copy key").await;
    laptop.write("Code", "12345").await;
    laptop.press("Turn on").await;
    let screen = laptop.sees("That code does not match.").await;
    let secret = secret_of(&laptop.machine.copied.lock().clone().unwrap());
    let code = authenticator::code(&secret, std::time::SystemTime::now());
    screen.write("code", format!(" {} {}", &code[..3], &code[3..]));
    laptop.press("Turn on").await;
    laptop.sees("Save your backup codes").await;
    laptop.press("Copy").await;
    laptop.press("I saved them").await;
    laptop
        .sees("On. A device added with your recovery words needs a code.")
        .await;
    let codes = laptop.machine.copied.lock().clone().unwrap();
    assert_eq!(codes.lines().count(), 10);
    laptop.press("New backup codes").await;
    laptop.press("Continue").await;
    laptop.press("Copy").await;
    laptop.press("I saved them").await;
    assert_ne!(laptop.machine.copied.lock().clone().unwrap(), codes);

    laptop.press("New recovery words").await;
    laptop.press("Continue").await;
    laptop.write("Recovery words", "zoo").await;
    laptop.press("Continue").await;
    laptop.sees("Those are not 24 valid recovery words.").await;
    laptop.write("Recovery words", &old.join(" ")).await;
    laptop.press("Continue").await;
    let new = laptop.saves_words().await;
    let notice = "Your older recovery words no longer work anywhere.";
    laptop.finds(notice, |_| laptop.is_told(notice)).await;

    laptop.press("Check my recovery words").await;
    laptop.write("Recovery words", &old.join(" ")).await;
    laptop.press("Check").await;
    laptop.sees("These are not your current recovery words.").await;
    laptop.write("Recovery words", &new.join(" ")).await;
    laptop.press("Check").await;
    let notice = "Those are your current recovery words.";
    laptop.finds(notice, |_| laptop.is_told(notice)).await;

    let tablet = Device::new();
    tablet.press("Use my recovery words").await;
    tablet.write_address(&server).await;
    tablet.write("Recovery words", &old.join(" ")).await;
    tablet.press("Recover").await;
    tablet.finds("an error", |page| page.error.is_some()).await;
}

fn secret_of(base32: &str) -> Vec<u8> {
    let letters = base32.chars().filter(|letter| !letter.is_whitespace());
    let values = letters.map(|letter| match letter {
        'A'..='Z' => letter as u32 - 'A' as u32,
        _ => letter as u32 - '2' as u32 + 26,
    });
    let bits: Vec<_> = values
        .flat_map(|value| (0..5).rev().map(move |bit| value >> bit & 1))
        .collect();
    let (bytes, _) = bits.as_chunks::<8>();
    let whole = |bits: &[u32; 8]| bits.iter().fold(0, |byte, bit| byte << 1 | *bit as u8);
    bytes.iter().map(whole).collect()
}
