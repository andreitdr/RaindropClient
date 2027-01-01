//! The person's own devices, each with the whole app, keeping each other the same.

use super::*;

/// The number on a page.
fn number(page: &Page) -> Option<String> {
    let mut rows = page.sections.iter().flat_map(|section| &section.rows);
    rows.find_map(|row| match row {
        Row::Number { digits, .. } => Some(digits.clone()),
        _ => None,
    })
}

impl Device {
    async fn opens_identity(&self) {
        self.app.set_width(900.);
        self.app.clone().open_settings();
        self.press("Identity & devices").await;
    }

    async fn renames(&self, name: &str) {
        self.press("Rename").await;
        self.write("Name", name).await;
        self.press("Save").await;
        self.sees(name).await;
    }

    /// The other may have heard of this one by its first name already, and a new one is read with its next look at the
    /// vault.
    async fn is_now(&self, name: &str, other: &Self) {
        self.renames(name).await;
        for device in [self, other] {
            assert!(device.app.core().sync_all().await.is_empty());
        }
        other.sees(name).await;
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn a_paired_device_gets_the_history_and_stays_in_step() {
    let Some(server) = RaindropServer::start(&[]) else {
        return;
    };
    let laptop = Device::new();
    laptop.begins().await;
    laptop.joins(&server, "Home", "alice").await;
    laptop.view().press("text".into());
    laptop.write("Channel name", "general").await;
    laptop.press("Create").await;
    let chat = laptop.chat("general").await;
    laptop.is_ready(&chat).await;
    for text in ["one", "two"] {
        laptop.sends(&chat, text).await;
    }
    laptop.opens_identity().await;
    let phone = Device::new();
    phone.press("I use Raindrop on another device").await;
    laptop.asks_to_pair(&phone, &server).await;
    laptop.press("Pair").await;
    laptop.sees("Copying your messages").await;
    phone.sees("Copying your messages").await;
    phone.hears_of(&laptop).await;
    laptop.sees("\"Laptop\" now has everything this device has.").await;
    laptop.press("Done").await;
    phone.sees("2 messages came over from \"Laptop\".").await;
    phone.press("Done").await;
    phone.is_in("Home").await;
    phone.chat("general").await;
    for text in ["one", "two"] {
        phone.reads(text).await;
    }

    laptop.sees("Connected. Both hold the same").await;
    // The other does not hear it from anybody but the vault.
    phone.opens_identity().await;
    phone.is_now("Phone", &laptop).await;
    laptop.app.core().shared.sync.set_in_front(false);
    laptop.sees("Last the same as this device just now").await;
}

#[tokio::test(flavor = "multi_thread")]
async fn a_device_with_the_words_is_let_in_by_the_number_on_both() {
    let Some(server) = RaindropServer::start(&[]) else {
        return;
    };
    let laptop = Device::new();
    let words = laptop.begins().await;
    laptop.joins(&server, "Home", "alice").await;
    laptop.opens_identity().await;
    laptop.renames("Laptop A").await;
    laptop.is_kept_for_the_words().await;
    let phone = Device::new();
    phone.press("Use my recovery words").await;
    phone.write_address(&server).await;
    phone.write("Recovery words", &words.join(" ")).await;
    phone.press("Recover").await;
    phone.is_in("Home").await;
    phone.opens_identity().await;
    phone.is_now("Phone", &laptop).await;
    phone.sees("Laptop A").await;
    for device in [&laptop, &phone] {
        device
            .sees("Paired. Does not share its messages with this device")
            .await;
        device.press("Sync…").await;
        device.sees("Looking for it…").await;
    }
    phone.hears_of(&laptop).await;
    let shown = [
        number(&laptop.sees("Does \"Phone\" show this number as well?").await.page()),
        number(&phone.sees("Does \"Laptop A\" show this number as well?").await.page()),
    ];
    assert_eq!(shown[0].as_ref().map(String::len), Some(20));
    assert_eq!(shown[0], shown[1]);

    laptop.press("It shows the same").await;
    laptop.sees("Connected. Choose Sync on that device too").await;
    laptop.press("Sync…").await;
    let waiting = laptop.sees("This device lets \"Phone\" in already").await;
    assert_eq!(number(&waiting.page()), shown[0]);
    phone.press("It shows the same").await;
    laptop.sees("keep each other the same now.").await;
    laptop.press("Close").await;
    for device in [&laptop, &phone] {
        device.sees("Connected. Both hold the same").await;
    }

    // Taken off by the laptop, the phone has to start again.
    let sync = &laptop.app.core().shared.sync;
    let id = sync.status().borrow().approved.keys().next().unwrap().clone();
    sync.forget(Some(&id)).await.unwrap();
    laptop.sees("Removed before. Choose Sync… to add it again.").await;
    laptop.press("Sync…").await;
    laptop.sees("You removed \"Phone\" before").await;
    for _ in 0..3 {
        phone
            .finds("the end", |_| {
                phone.app.core().shared.sync.status().borrow().connected.is_empty()
            })
            .await;
        phone.hears_of(&laptop).await;
        tokio::time::sleep(Duration::from_millis(300)).await;
    }
    phone
        .sees("Does not let this device in. Choose Sync… to be added again.")
        .await;
    phone.press("Sync…").await;
    phone.press("Start again on this device").await;
    phone
        .sees("It stops syncing with \"Laptop A\" until they approve it again.")
        .await;
    phone.press("Start again").await;
    phone.sees("Looking for it…").await;
    phone.hears_of(&laptop).await;
    let (laptops, phones) = (
        laptop.sees("Does \"Phone\" show this number as well?").await,
        phone.sees("show this number as well?").await,
    );
    assert_eq!(number(&laptops.page()), number(&phones.page()));
    phone.press("It shows the same").await;
    laptop.press("It shows the same").await;
    for device in [&laptop, &phone] {
        device.sees("Connected. Both hold the same").await;
    }
}
