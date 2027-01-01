//! The layout editor: the main view as it would be, with handles to move and resize its panes, and every button there is
//! to put into its toolbars. Nothing is kept until it is saved.
//!
//! What is dragged goes by a text that a UI only carries, and says what it was dropped on.

use std::{fs, sync::Arc};

use raindrop_core::layout::{self, Layout, PaneRule, Place, Width, buttons, pane_rule, panes};
use zeroize::Zeroizing;

use crate::{
    app::App,
    home::PaneKind,
    kit,
    page::{Button, Icon, Look, Page, Row, Section},
    platform::System,
    screen::{Act, Ui},
};

const PANE: &str = "pane ";
const BUTTON: &str = "button ";
const WIDTH: &str = "width ";
const HIDE: &str = "hide ";
const SHOW: &str = "show ";

/// The main view as it would be.
#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct LayoutDraft {
    /// Those that are shown, from left to right.
    pub panes: Vec<DraftPane>,
    /// They bring back what is hidden.
    pub hidden: Vec<Button>,
    /// Every button there is, for any toolbar.
    pub buttons: Vec<DraftButton>,
}

#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct DraftPane {
    pub kind: PaneKind,
    pub label: String,
    /// `None` for the one that takes what the others leave.
    pub width: Option<f32>,
    /// Says what is dragged when its handle is.
    pub drag: String,
    /// For [`LayoutDrop`].
    pub id: String,
    pub hide: Option<Button>,
    /// The edge that it is resized at, which is the one towards the conversation. Its slider is `resize`.
    pub grip: Option<LayoutGrip>,
    pub resize: String,
    pub slot: Option<DraftSlot>,
    /// Why this cannot be saved: the pane is too narrow for its buttons. Said beside them, until it is widened.
    pub crowded: Option<String>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum LayoutGrip {
    Left,
    Right,
}

/// The width that each button below the person's name takes where there is room, which is what [`DraftPane::crowded`] goes
/// by.
#[uniffi::export]
pub fn button_room() -> f32 {
    layout::BUTTON_ROOM as f32
}

/// A toolbar.
#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct DraftSlot {
    pub id: String,
    pub buttons: Vec<DraftButton>,
}

#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct DraftButton {
    /// Says what is dragged when this is.
    pub drag: String,
    pub icon: Icon,
    pub label: String,
}

/// Where something was dropped.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum LayoutDrop {
    /// On the left half of a pane.
    Before { pane: String },
    /// On its right half.
    After { pane: String },
    /// Before the button at this place in a toolbar, or at its end.
    At { slot: String, index: u32 },
    /// Among all the buttons, which takes it away.
    Tray,
}

/// Knows what may go where.
#[derive(Debug, PartialEq, uniffi::Object)]
pub struct LayoutRules(Layout);

#[uniffi::export]
impl LayoutRules {
    /// Whether what is dragged may be dropped there.
    pub fn takes(&self, drag: &str, onto: &LayoutDrop) -> bool {
        Drag::parse(drag).is_some_and(|drag| self.drop(&drag, onto).is_some())
    }

    /// What the tray says while this is dragged over it, or while nothing is.
    pub fn hint(&self, drag: Option<String>) -> LayoutHint {
        let drag = drag.as_deref().and_then(Drag::parse);
        let why = match drag {
            None => self.0.crowded().map(|crowded| {
                format!(
                    "{} is too narrow for its {} buttons. Drag its edge until this goes away, or remove a button. It \
                     cannot be saved before.",
                    label_of_pane(crowded.pane),
                    crowded.buttons
                )
            }),
            Some(Drag::Pane(id)) => pane_rule(id).map(|rule| format!("{} can be moved but not hidden.", rule.label)),
            _ => None,
        };
        let takes = drag.is_some_and(|drag| self.drop(&drag, &LayoutDrop::Tray).is_some());
        let refusal = why.filter(|_| !takes);
        LayoutHint {
            is_refusal: refusal.is_some(),
            text: refusal.unwrap_or_else(|| {
                if takes {
                    "Drop here to hide it.".into()
                } else {
                    "Drag panes by their handle and buttons by their chip. Drop a button anywhere on a pane to add it to \
                     that pane's toolbar, or onto a chip to place it exactly. Drop one here to remove it."
                        .into()
                }
            }),
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct LayoutHint {
    pub text: String,
    pub is_refusal: bool,
}

#[derive(Clone, Copy)]
enum Drag<'a> {
    Pane(&'a str),
    Button {
        id: &'a str,
        /// `None` for one from the tray.
        from: Option<Place<'a>>,
    },
}

impl<'a> Drag<'a> {
    fn parse(drag: &'a str) -> Option<Self> {
        if let Some(pane) = drag.strip_prefix(PANE) {
            return Some(Self::Pane(pane));
        }
        let mut words = drag.strip_prefix(BUTTON)?.split(' ');
        let id = words.next()?;
        let from = match (words.next(), words.next()) {
            (Some(slot), Some(index)) => Some(Place {
                slot,
                index: index.parse().ok()?,
            }),
            _ => None,
        };
        Some(Self::Button { id, from })
    }
}

impl LayoutRules {
    /// The layout as it is then. `None` when it may not go there.
    fn drop(&self, drag: &Drag<'_>, onto: &LayoutDrop) -> Option<Layout> {
        let layout = &self.0;
        let place_of = |pane: &str| layout.panes().iter().position(|other| other.id == pane);
        match (*drag, onto) {
            (Drag::Pane(pane), LayoutDrop::Before { pane: other } | LayoutDrop::After { pane: other }) => {
                let is_after = matches!(onto, LayoutDrop::After { .. });
                let to = place_of(other)? + usize::from(is_after);
                (pane != other).then(|| layout.move_pane(pane, to))
            }
            (Drag::Pane(pane), LayoutDrop::Tray) => {
                let can_hide = pane_rule(pane).is_some_and(|rule| rule.can_hide);
                can_hide.then(|| layout.show_pane(pane, false))
            }
            (Drag::Pane(_), LayoutDrop::At { .. }) => None,
            // Anywhere on a pane is the end of its toolbar.
            (Drag::Button { id, from }, LayoutDrop::Before { pane } | LayoutDrop::After { pane }) => {
                let slot = pane_rule(pane)?.slot?;
                let index = layout.slot(slot).len();
                Some(layout.place_button(id, Place { slot, index }, from))
            }
            (Drag::Button { id, from }, LayoutDrop::At { slot, index }) => {
                let index = *index as usize;
                Some(layout.place_button(id, Place { slot, index }, from))
            }
            (Drag::Button { from, .. }, LayoutDrop::Tray) => {
                let from = from.filter(|from| from.index < layout.slot(from.slot).len())?;
                Some(layout.remove_button(from))
            }
        }
    }
}

pub fn section(app: &App) -> Section {
    let is_own = app.layout() != Layout::default();
    let has_room = app.has_room_for_panes();
    let detail = if !has_room {
        "Widen the window to edit the layout."
    } else if is_own {
        "Using your own layout on every server."
    } else {
        "Move, resize and hide panes and buttons in the main view."
    };
    let mut link = crate::page::Link::to(EDIT, Icon::Layout, "Customize layout").detail(detail);
    link.enabled = has_room;
    Section::of([link.into()])
}

/// The id of the link that opens it.
pub const EDIT: &str = "edit layout";

pub async fn edit(app: &Arc<App>) {
    app.page(run).await;
}

async fn run(mut ui: Ui) {
    let app = ui.app();
    let mut draft = app.layout();
    let mut room = app.room_for_panes();
    loop {
        let saved = app.layout();
        room.borrow_and_update();
        ui.show(page(&app, &draft, &saved));
        let act = tokio::select! {
            act = ui.act() => act,
            _ = room.changed() => continue,
        };
        match act {
            Act::Pressed(id) => match id.as_str() {
                // Dropped or narrowed just before the button knew.
                "save" if draft.crowded().is_some() => {}
                "save" => {
                    let layout = draft.clone();
                    let kept = app.blocking(move |app| app.core().shared.layouts.save(layout)).await;
                    match kept {
                        Ok(()) => return,
                        Err(error) => app.say(format!("Could not save the layout: {error}")),
                    }
                }
                "reset" => draft = Layout::default(),
                "import" => {
                    if let Some(imported) = import(&app).await {
                        draft = imported;
                    }
                }
                "export" => export(&app, &draft).await,
                "cancel" if draft == saved => return,
                "cancel" => {
                    let text = "The layout stays as it was before you opened the editor.";
                    let yes = Button::danger("discard", "Discard");
                    if app.confirm("Discard your changes?", text, yes).await {
                        return;
                    }
                }
                id => {
                    if let Some(pane) = id.strip_prefix(HIDE) {
                        draft = draft.show_pane(pane, false);
                    } else if let Some(pane) = id.strip_prefix(SHOW) {
                        draft = draft.show_pane(pane, true);
                    }
                }
            },
            Act::Slid(id, width) => {
                if let Some(pane) = id.strip_prefix(WIDTH) {
                    draft = draft.resize_pane(pane, width);
                }
            }
            Act::Dropped(drag, onto) => {
                let dropped = Drag::parse(&drag).and_then(|drag| LayoutRules(draft.clone()).drop(&drag, &onto));
                draft = dropped.unwrap_or(draft);
            }
            Act::Wrote(_) | Act::Switched(..) | Act::Chose(..) => {}
        }
    }
}

async fn import(app: &Arc<App>) -> Option<Layout> {
    let folder = app
        .blocking(|app| {
            let place = app.core().shared.files.new_opened("layout")?;
            fs::create_dir_all(&place).map(|()| place)
        })
        .await;
    let folder = app.report(folder)?;
    let picked = app.platform().pick_files(folder.to_string_lossy().into_owned()).await;
    let file = picked.into_iter().next()?;
    let read = app.blocking(move |_| fs::read(file.path)).await;
    let bytes = match read {
        Ok(bytes) => bytes,
        Err(error) => {
            app.say(format!("Could not read that file: {error}"));
            return None;
        }
    };
    match Layout::parse(&String::from_utf8_lossy(&bytes)) {
        Ok(layout) => {
            app.say("Layout imported. Save to keep it.");
            Some(layout)
        }
        Err(error) => {
            app.say(error.to_string());
            None
        }
    }
}

async fn export(app: &Arc<App>, draft: &Layout) {
    let text = Zeroizing::new(draft.to_text().into_bytes());
    match kit::keep(app, "raindrop-layout.json".into(), "application/json", text).await {
        Ok(true) => app.say("Layout exported."),
        Ok(false) => {}
        Err(why) => app.say(format!("Could not write that file: {why}")),
    }
}

fn page(app: &App, draft: &Layout, saved: &Layout) -> Page {
    let is_changed = draft != saved;
    let page = Page {
        // Going back asks first, once there is something to lose.
        stays: is_changed,
        back: is_changed.then(|| "cancel".into()),
        ..Page::card("Customize layout")
    };
    if !app.has_room_for_panes() {
        return page.muted(
            "Widen the window to edit the layout. It arranges the wide view; narrow windows and phones keep their own.",
        );
    }
    if app.core().shared.list.all().is_empty() {
        return page.muted("Connect to a server first: the layout is edited on a preview of the main view.");
    }
    let is_computer = matches!(app.host().system, System::Macos | System::Windows | System::Linux);
    let page = Page {
        look: Look::Layout,
        ..page
    };
    let page = page
        .row(Row::Layout {
            draft: described(draft),
            rules: Arc::new(LayoutRules(draft.clone())),
        })
        .action(Button::main("save", "Save").enabled(is_changed && draft.crowded().is_none()))
        .action(Button::quiet("reset", "Reset to default").enabled(*draft != Layout::default()));
    // A phone has no place for such a file, and the layout only arranges a wide window anyway.
    page.when(is_computer, |page| {
        page.action(Button::quiet("import", "Import…").icon(Icon::File))
            .action(Button::quiet("export", "Export…").icon(Icon::Save))
    })
}

fn described(draft: &Layout) -> LayoutDraft {
    let known = || {
        draft
            .panes()
            .iter()
            .filter_map(|pane| Some((pane, pane_rule(&pane.id)?)))
    };
    let crowded = draft.crowded();
    let middle = draft.panes().iter().position(|pane| pane.id == panes::CONTENT);
    let pane = |(at, pane): (usize, &layout::Pane), rule: &PaneRule| {
        let grip = matches!(rule.width, Width::Between { .. }).then_some(if Some(at) < middle {
            LayoutGrip::Right
        } else {
            LayoutGrip::Left
        });
        let hide = Button::quiet(&format!("{HIDE}{}", pane.id), format!("Hide {}", rule.label)).icon(Icon::Hidden);
        Some(DraftPane {
            kind: PaneKind::of(&pane.id)?,
            label: rule.label.into(),
            width: pane.width.map(|width| width as f32),
            drag: format!("{PANE}{}", pane.id),
            id: pane.id.clone(),
            hide: rule.can_hide.then_some(hide),
            grip,
            resize: format!("{WIDTH}{}", pane.id),
            slot: rule.slot.map(|slot| DraftSlot {
                id: slot.into(),
                buttons: (draft.slot(slot).iter().enumerate())
                    .map(|(at, id)| chip(id, format!("{BUTTON}{id} {slot} {at}")))
                    .collect(),
            }),
            crowded: crowded.filter(|crowded| crowded.pane == pane.id).map(|crowded| {
                format!(
                    "Too narrow for {} buttons. Drag the edge to make room.",
                    crowded.buttons
                )
            }),
        })
    };
    let shown = draft.panes().iter().enumerate().filter(|(_, pane)| pane.visible);
    LayoutDraft {
        panes: shown
            .filter_map(|(at, it)| pane((at, it), pane_rule(&it.id)?))
            .collect(),
        hidden: known()
            .filter(|(pane, _)| !pane.visible)
            .map(|(pane, rule)| {
                Button::outlined(&format!("{SHOW}{}", pane.id), format!("Show {}", rule.label)).icon(Icon::Shown)
            })
            .collect(),
        buttons: layout::BUTTONS
            .iter()
            .map(|button| chip(button.id, format!("{BUTTON}{}", button.id)))
            .collect(),
    }
}

/// One that this version does not know can still be moved or taken away.
fn chip(id: &str, drag: String) -> DraftButton {
    let icon = match id {
        buttons::ADD_SERVER => Icon::Add,
        buttons::MUTE => Icon::Voice,
        buttons::DEAFEN => Icon::Headset,
        buttons::CAMERA => Icon::Video,
        buttons::SCREEN_SHARE => Icon::ShareScreen,
        buttons::SPEAKERPHONE => Icon::Speaker,
        buttons::SEARCH => Icon::Search,
        buttons::PINS => Icon::Pin,
        buttons::MEMBERS => Icon::Members,
        _ => Icon::Unknown,
    };
    DraftButton {
        drag,
        icon,
        label: label_of(id).into(),
    }
}

fn label_of_pane(id: &str) -> &str {
    pane_rule(id).map_or(id, |rule| rule.label)
}

fn label_of(id: &str) -> &str {
    let known = layout::BUTTONS.iter().find(|button| button.id == id);
    known.map_or(id, |button| button.label)
}

#[cfg(test)]
mod tests {
    use raindrop_core::layout::slots;

    use super::*;

    fn before(pane: &str) -> LayoutDrop {
        LayoutDrop::Before { pane: pane.into() }
    }

    fn drop(layout: &Layout, drag: &str, onto: &LayoutDrop) -> Option<Layout> {
        LayoutRules(layout.clone()).drop(&Drag::parse(drag)?, onto)
    }

    #[test]
    fn what_is_dropped_goes_where_the_rules_allow() {
        let usual = Layout::default();
        let rules = LayoutRules(usual.clone());
        // Panes among each other, and only the member list may go.
        let moved = drop(&usual, "pane members", &before("servers")).unwrap();
        assert_eq!(moved.panes()[0].id, "members");
        assert!(!rules.takes("pane members", &before("members")));
        assert!(!rules.takes("pane servers", &LayoutDrop::Tray));
        let hidden = drop(&usual, "pane members", &LayoutDrop::Tray).unwrap();
        assert!(
            described(&hidden)
                .panes
                .iter()
                .all(|pane| pane.kind != PaneKind::Members)
        );
        assert_eq!(described(&hidden).hidden[0].label, "Show Members");

        // A button anywhere on a pane joins its toolbar. The member list has none.
        let added = drop(&usual, "button voice.screen", &before("content")).unwrap();
        assert_eq!(added.slot(slots::TOP_BAR).last().unwrap(), "voice.screen");
        assert!(!rules.takes("button voice.screen", &before("members")));
        // Or exactly where it is dropped.
        let at = LayoutDrop::At {
            slot: slots::USER_PANEL.into(),
            index: 0,
        };
        let swapped = drop(&usual, "button voice.deafen user.trailing 1", &at).unwrap();
        assert_eq!(swapped.slot(slots::USER_PANEL)[..2], ["voice.deafen", "voice.mute"]);
        // Away, unless it comes from there.
        assert!(rules.takes("button voice.mute user.trailing 0", &LayoutDrop::Tray));
        assert!(!rules.takes("button voice.mute", &LayoutDrop::Tray));
        assert!(!rules.takes("button voice.mute user.trailing 9", &LayoutDrop::Tray));
        assert!(!rules.takes("something else", &LayoutDrop::Tray));
    }

    #[test]
    fn the_tray_says_why_something_stays() {
        let rules = LayoutRules(Layout::default());
        let hint = |drag: &str| rules.hint(Some(drag.into()));
        assert!(!rules.hint(None).is_refusal && rules.hint(None).text.starts_with("Drag panes"));
        assert_eq!(hint("pane members").text, "Drop here to hide it.");
        assert_eq!(hint("pane content").text, "Chat can be moved but not hidden.");
        assert!(!hint("button voice.mute").is_refusal);
    }

    #[test]
    fn too_many_buttons_are_said_until_there_is_room_for_them() {
        let usual = Layout::default();
        assert!(
            described(&usual)
                .buttons
                .iter()
                .all(|button| button.label != "User settings")
        );
        let full = layout::BUTTONS.iter().fold(usual, |layout, button| {
            drop(&layout, &format!("button {}", button.id), &before("channels")).unwrap()
        });
        let said = |layout: &Layout| {
            let panes = described(layout).panes;
            let hint = LayoutRules(layout.clone()).hint(None);
            let said: Vec<_> = panes.into_iter().filter_map(|pane| pane.crowded).collect();
            assert_eq!(hint.is_refusal, !said.is_empty());
            said
        };
        assert_eq!(said(&full), ["Too narrow for 9 buttons. Drag the edge to make room."]);
        // What the tray says to a drag comes before it.
        let drag = Some("button voice.mute user.trailing 0".into());
        assert!(!LayoutRules(full.clone()).hint(drag).is_refusal);
        let wide = full.resize_pane("channels", 400.);
        assert!(said(&wide).is_empty());
        assert_eq!(said(&wide.resize_pane("channels", 300.)).len(), 1);
    }

    #[test]
    fn a_pane_is_resized_at_the_edge_towards_the_conversation() {
        let draft = described(&Layout::default());
        let grips: Vec<_> = draft.panes.iter().map(|pane| pane.grip).collect();
        assert_eq!(grips, [None, Some(LayoutGrip::Right), None, Some(LayoutGrip::Left)]);
        let drags: Vec<_> = draft.panes[1]
            .slot
            .as_ref()
            .unwrap()
            .buttons
            .iter()
            .map(|button| button.drag.as_str())
            .collect();
        assert_eq!(drags[2], "button voice.camera user.trailing 2");
    }
}
