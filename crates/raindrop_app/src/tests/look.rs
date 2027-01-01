//! What the person makes of the app: themes of their own, the layout, and what goes on without the window.

use super::*;
use crate::{LayoutDraft, LayoutDrop, Paint, PaneKind};

impl Device {
    fn paint(&self) -> Paint {
        self.app.window().paint
    }

    async fn is_painted(&self, what: &str, is_so: impl Fn(&Paint) -> bool) {
        let search = async {
            while !is_so(&self.paint()) {
                pause().await;
            }
        };
        assert!(timeout(SOON, search).await.is_ok(), "never {what}: {:#?}", self.paint());
    }

    async fn draft(&self, what: &str, is_so: impl Fn(&LayoutDraft) -> bool) -> LayoutDraft {
        let shown = |page: &Page| {
            let mut rows = page.sections.iter().flat_map(|section| &section.rows);
            rows.find_map(|row| match row {
                Row::Layout { draft, .. } => Some(draft.clone()),
                _ => None,
            })
        };
        let screen = self
            .finds(what, |page| shown(page).is_some_and(|draft| is_so(&draft)))
            .await;
        shown(&screen.page()).unwrap()
    }
}

fn kinds(draft: &LayoutDraft) -> Vec<PaneKind> {
    draft.panes.iter().map(|pane| pane.kind).collect()
}

#[tokio::test(flavor = "multi_thread")]
async fn a_theme_is_made_changed_and_deleted() {
    let device = Device::new();
    device.begins().await;
    device.sees("Add a server").await;
    device.app.clone().open_settings();
    device.press("Dark").await;
    device.is_painted("dark", |paint| paint.dark).await;
    device.press("New theme").await;
    let page = device.sees("Unread and mentions").await.page();
    let name = fields(&page).next().unwrap();
    assert_eq!(name.value, "Dark copy", "it begins as the one that is chosen");
    device.write("Name", " ").await;
    device.press("Save").await;
    device.sees("Required").await;
    device.write("Name", "Night").await;

    // Seen while it is typed, once it is a colour.
    let sample = |page: &Page| {
        let mut rows = page.sections.iter().flat_map(|section| &section.rows);
        rows.find_map(|row| match row {
            Row::Theme { paint } => Some(paint.chat),
            _ => None,
        })
    };
    for typed in ["#10", "#102030"] {
        device.write("Chat background", typed).await;
    }
    device
        .finds("the colour", |page| sample(page) == Some(0xff_10_20_30))
        .await;
    device.write("Chat background", "10203").await;
    device.press("Save").await;
    device.is_painted("night", |paint| paint.chat == 0xff_10_20_30).await;

    device.press("Edit").await;
    device.sees("Edit theme").await.choose("brightness", "light");
    device.press("Save").await;
    device
        .is_painted("bright", |paint| !paint.dark && paint.chat == 0xff_10_20_30)
        .await;
    let themes = &device.app.core().shared.themes;
    assert_eq!(themes.custom().len(), 1, "it is the same one");
    device.press("Delete").await;
    device.sees("Delete \"Night\"?").await;
    device.press("Delete").await;
    device
        .is_painted("as the system", |paint| paint.chat != 0xff_10_20_30)
        .await;
    assert!(themes.custom().is_empty());
}

#[tokio::test(flavor = "multi_thread")]
async fn the_layout_is_the_persons_own() {
    let Some(server) = RaindropServer::start(&[]) else {
        return;
    };
    let device = Device::new();
    device.app.set_width(1300.);
    device.begins().await;
    device.joins(&server, "Home", "ana").await;
    let usual = device.app.home().layout.panes;
    assert_eq!(usual.len(), 4);
    let ids = |tools: Vec<crate::Tool>| tools.into_iter().map(|tool| tool.id).collect::<Vec<_>>();
    assert_eq!(ids(device.app.bars().rail), ["server.add"]);

    device.app.clone().open_settings();
    device.press("Layout").await;
    device.press("Customize layout").await;
    let draft = device.draft("the editor", |_| true).await;
    let page = device.screen().unwrap().page();
    assert!(!page.stays, "there is nothing to lose yet");
    let member_list = draft.panes.last().unwrap();
    let screen = device.screen().unwrap();
    let before = LayoutDrop::Before { pane: "servers".into() };
    screen.drop_onto(member_list.drag.clone(), before.clone());
    let moved = device.draft("the members first", |draft| kinds(draft)[0] == PaneKind::Members);
    assert_eq!(kinds(&moved.await).len(), 4);
    screen.slide("width channels", 5000.);
    device
        .draft("wide channels", |draft| draft.panes[2].width == Some(440.))
        .await;
    screen.drop_onto("button voice.screen".into(), before);
    device
        .draft("the button", |draft| {
            draft.panes[1].slot.as_ref().unwrap().buttons.len() == 2
        })
        .await;

    // More buttons than there is room for cannot be saved, until the pane is widened.
    let can_save = || screen.page().actions.iter().any(|it| it.id == "save" && it.enabled);
    let is_crowded = |draft: &LayoutDraft| draft.panes.iter().any(|pane| pane.crowded.is_some());
    for button in ["voice.screen", "voice.speakerphone", "messages.search", "messages.pins"] {
        let onto = LayoutDrop::After {
            pane: "channels".into(),
        };
        screen.drop_onto(format!("button {button}"), onto);
    }
    device
        .draft("seven buttons", |draft| {
            draft.panes[2].slot.as_ref().unwrap().buttons.len() == 7 && !is_crowded(draft)
        })
        .await;
    assert!(can_save());
    screen.slide("width channels", 240.);
    device.draft("no room for them", is_crowded).await;
    assert!(!can_save());
    screen.press("save");
    screen.slide("width channels", 440.);
    device.draft("room for them", |draft| !is_crowded(draft)).await;
    assert!(can_save(), "and the press before did nothing");

    // Going back asks first.
    screen.put_away();
    device.sees("Discard your changes?").await;
    device.press("Cancel").await;
    device.press("Export…").await;
    let folder = tempfile::tempdir().unwrap();
    device.press("Export…").await;
    *device.machine.saves_to.lock() = Some(folder.path().to_owned());
    device.press("Export…").await;
    device
        .finds("that it is written", |_| device.is_told("Layout exported."))
        .await;
    device.press("Save").await;
    device.sees("Using your own layout on every server.").await;
    let rail = async {
        while device.app.home().layout.panes[0].kind != PaneKind::Members
            || ids(device.app.bars().rail) != ["server.add", "voice.screen"]
        {
            pause().await;
        }
    };
    timeout(SOON, rail).await.unwrap();

    // Back to how it ships, and then what was written before.
    device.press("Customize layout").await;
    device.press("Reset to default").await;
    device
        .draft("the usual", |draft| kinds(draft)[0] == PaneKind::Servers)
        .await;
    let file = |name: &str| PickedFile {
        name: name.into(),
        path: folder.path().join(name).to_str().unwrap().into(),
    };
    std::fs::write(folder.path().join("notes.txt"), "[1, 2]").unwrap();
    *device.machine.picks.lock() = vec![file("notes.txt")];
    device.press("Import…").await;
    device
        .finds("what is wrong", |_| {
            device.is_told("That file is not a Raindrop layout.")
        })
        .await;
    *device.machine.picks.lock() = vec![file("raindrop-layout.json")];
    device.press("Import…").await;
    device
        .draft("the one from the file", |draft| kinds(draft)[0] == PaneKind::Members)
        .await;
    device.press("Reset to default").await;
    device
        .draft("the usual", |draft| kinds(draft)[0] == PaneKind::Servers)
        .await;
    device.press("Hide Members").await;
    device.press("Show Members").await;
    device.press("Save").await;
    device
        .sees("Move, resize and hide panes and buttons in the main view.")
        .await;
    device
        .finds("the usual panes", |_| device.app.home().layout.panes == usual)
        .await;

    // A window that is too narrow is not arranged by it.
    device.press("Customize layout").await;
    device.draft("the editor", |_| true).await;
    device.app.set_width(500.);
    device.sees("Widen the window to edit the layout.").await;
}

#[tokio::test(flavor = "multi_thread")]
async fn the_app_goes_on_without_its_window_unless_the_person_minds() {
    let device = Device::new();
    let outside = async |what: &str, is_so: fn(&crate::Outside) -> bool| {
        let search = async {
            while !is_so(&device.app.outside()) {
                pause().await;
            }
        };
        assert!(timeout(SOON, search).await.is_ok(), "never {what}");
    };
    device.begins().await;
    device.sees("Add a server").await;
    device.app.clone().open_settings();
    let screen = device.sees("Keep running in the menu bar").await;
    device.sees("Show calls as a Live Activity").await;
    outside("on", |outside| {
        outside.keeps_running && outside.is_unlocked && outside.call.is_none()
    })
    .await;
    screen.switch("keep running", false);
    device
        .sees("Closing the window quits Raindrop, and leaves any call you are in.")
        .await;
    outside("off", |outside| !outside.keeps_running).await;
}
