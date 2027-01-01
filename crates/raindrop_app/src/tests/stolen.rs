//! A device that is lost or stolen, and the ways back in, as a person goes through them.

use super::*;

impl Device {
    /// Past the notices that come once there is a new identity, up to where nothing can be taken back.
    /// Returns the new words.
    async fn confirms_a_new_identity(&self) -> Vec<String> {
        let words = self.saves_words().await;
        self.turns_on_the_authenticator().await;
        self.sees("Save your backup codes").await;
        self.press("I saved them").await;
        self.sees("Every other device is signed out and has to be paired again")
            .await;
        self.press("Replace").await;
        words
    }

    /// Waits until the words can replace the identity. The session may be one that ends with the identity before it, and
    /// then another takes its place.
    async fn is_guarded(&self) {
        let guarded = async || {
            let open = self.app.open_servers().pop()?;
            let status = raindrop_proto::v1::GetRecoveryAuthorityStatusRequest {};
            let status = open.session.api.get_recovery_authority_status(status).await;
            status.ok()?.lookup_id
        };
        let waiting = async {
            while guarded().await.is_none() {
                pause().await;
            }
        };
        timeout(SOON, waiting).await.expect("the words open something");
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn a_stolen_device_is_shut_out_by_a_new_identity() {
    let Some(server) = RaindropServer::start(&[]) else {
        return;
    };
    let laptop = Device::new();
    let words = laptop.begins().await;
    laptop.joins(&server, "Home", "alice").await;
    laptop.is_guarded().await;
    let folder = tempfile::tempdir().unwrap();
    *laptop.machine.saves_to.lock() = Some(folder.path().to_owned());
    laptop.app.set_width(900.);
    laptop.app.clone().open_settings();
    laptop.press("Identity & devices").await;
    laptop.press("Replace my identity").await;
    laptop.write("Current recovery words", "zoo zoo").await;
    laptop.press("Continue").await;
    laptop.sees("Enter all 24 words.").await;
    let others = raindrop_crypto::recovery::RecoveryKey::generate().to_words();
    laptop.write("Current recovery words", &others).await;
    laptop.press("Continue").await;
    laptop.sees("None of your servers knows those words.").await;
    laptop.write("Current recovery words", &words.join(" ")).await;
    laptop.press("Continue").await;
    laptop.press("Save emergency kit").await;
    laptop
        .sees("Emergency kit saved. Print it, then delete the file.")
        .await;
    let kit = std::fs::read_dir(folder.path()).unwrap().next().unwrap().unwrap();
    assert!(std::fs::read(kit.path()).unwrap().starts_with(b"%PDF"));
    let new = laptop.confirms_a_new_identity().await;
    laptop.sees("Replaced. Your old identity is shut out.").await;
    laptop.press("Done").await;
    laptop.sees("Identity & devices").await;
    assert!(laptop.app.core().shared.replacing.current().is_none());

    // The device is stolen with no other left: the words alone do it again. The copy lists nothing else.
    let phone = Device::new();
    laptop.is_guarded().await;
    phone.press("Use my recovery words").await;
    phone.write_address(&server).await;
    phone.write("Recovery words", &new.join(" ")).await;
    let screen = phone.sees("A device of mine was stolen").await;
    screen.switch("stolen", true);
    phone.press("Recover").await;
    phone.sees("What the stolen device has already read stays on it.").await;
    // The authenticator is so new that whoever has the laptop may have set it up: no code is asked for.
    phone.press("Continue").await;
    phone.confirms_a_new_identity().await;
    phone.sees("Replaced. Your old identity is shut out.").await;
    phone.press("Done").await;
    phone.is_in("Home").await;
    laptop.closes("Identity & devices").await;
    laptop.sees("now belongs to a different identity").await;
}

#[tokio::test(flavor = "multi_thread")]
async fn a_lost_device_is_cut_off_in_two_steps() {
    let Some(server) = RaindropServer::start(&[]) else {
        return;
    };
    let laptop = Device::new();
    laptop.app.set_width(900.);
    laptop.begins().await;
    laptop.joins(&server, "Home", "alice").await;
    laptop.app.clone().open_settings();
    laptop.press("Identity & devices").await;
    let phone = Device::new();
    phone.press("I use Raindrop on another device").await;
    laptop.pairs(&phone, &server).await;
    phone.is_in("Home").await;
    phone.app.clone().open_settings();
    phone.press("Identity & devices").await;
    phone.press("Rename").await;
    phone.write("Name", "Phone").await;
    phone.press("Save").await;
    laptop.sees("Phone").await;

    laptop.press("I lost a device").await;
    laptop.sees("Which device did you lose?").await;
    laptop.press("Phone").await;
    laptop.sees("The lost device knows your current authenticator").await;
    laptop.sees("Signed out.").await;
    laptop.press("Later").await;
    laptop.sees("Your lost device can still add itself back.").await;
    phone.closes("Identity & devices").await;
    phone.closes("Settings").await;
    phone.sees("Set this device up again").await;

    laptop.press("Finish").await;
    laptop.turns_on_the_authenticator().await;
    laptop.press("I saved them").await;
    laptop.sees("Lost device cut off").await;
    laptop.press("Done").await;
    laptop
        .finds("nothing left to do", |page| {
            !said(page).iter().any(|said| said.contains("lost device can"))
        })
        .await;
    // It has no code, and so no way back.
    phone.press("Set this device up again").await;
    phone.sees("has an authenticator, and this device is new to it").await;
}

#[tokio::test(flavor = "multi_thread")]
async fn a_new_phone_gets_the_identity_from_the_persons_account() {
    let Some(server) = RaindropServer::start(&[]) else {
        return;
    };
    let new = |cloud| {
        let machine = Machine {
            is_phone: true,
            cloud,
            ..Machine::default()
        };
        machine.has_owner_check.store(true, Relaxed);
        Device::with(machine)
    };
    let phone = new(Arc::default());
    phone.begins().await;
    phone.sees("Also back up to iCloud Keychain?").await;
    phone.press("Cancel").await;
    phone.joins(&server, "Home", "alice").await;
    phone.app.clone().open_settings();
    phone.press("Identity & devices").await;
    let screen = phone.sees("Back up to iCloud Keychain").await;
    screen.switch("cloud backup", true);
    phone.press("Back up").await;
    let is_on = |page: &Page| {
        let mut rows = page.sections.iter().flat_map(|section| &section.rows);
        rows.any(|row| matches!(row, Row::Switch { id, on: true, .. } if id == "cloud backup"))
    };
    phone.finds("a backup", is_on).await;

    let other = new(phone.machine.cloud.clone());
    other
        .sees("Your Raindrop identity is backed up in iCloud Keychain.")
        .await;
    other.press("Restore from iCloud Keychain").await;
    other.is_in("Home").await;

    let screen = phone.sees("Back up to iCloud Keychain").await;
    screen.switch("cloud backup", false);
    phone.press("Delete").await;
    phone.finds("no backup", |page| !is_on(page)).await;
    assert!(phone.machine.cloud.lock().is_none());
}
