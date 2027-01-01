//! The layout editor: what is dragged over it goes to the core, which knows what may go where.

use std::sync::Arc;

use raindrop_app::{App, DraftButton, DraftPane, LayoutDraft, LayoutDrop, LayoutGrip, LayoutRules, Row, Screen};
use slint::{ComponentHandle, DataTransfer, Model, SharedString};

use crate::{
    ButtonData, DraftButtonData, DraftPaneData, DraftRowData, LayoutData, Layouts, MainWindow, PaneData,
    convert::{list, pane_kind},
};

/// How a drag from here is told from any other.
const DRAGGED: &str = "raindrop-layout:";

/// How many buttons are beside each other in the tray.
const IN_A_ROW: usize = 5;

/// The conversation is never narrower than this in the preview.
const LEAST: f32 = 240.;

fn dragged(data: &DataTransfer) -> Option<String> {
    Some(data.plain_text().ok()?.strip_prefix(DRAGGED)?.to_owned())
}

fn drop_of(onto: &str, id: &SharedString, index: i32) -> LayoutDrop {
    match onto {
        "before" => LayoutDrop::Before { pane: id.into() },
        "after" => LayoutDrop::After { pane: id.into() },
        "at" => LayoutDrop::At {
            slot: id.into(),
            index: index.try_into().unwrap_or_default(),
        },
        _ => LayoutDrop::Tray,
    }
}

fn rules(screen: &Screen) -> Option<Arc<LayoutRules>> {
    let rows = screen.page().sections.into_iter().flat_map(|section| section.rows);
    rows.into_iter().find_map(|row| match row {
        Row::Layout { rules, .. } => Some(rules),
        _ => None,
    })
}

/// `find` finds the page that is open by its id.
pub fn listen(ui: &MainWindow, app: &Arc<App>, find: fn(&App, &str) -> Option<Arc<Screen>>) {
    let layouts = ui.global::<Layouts<'_>>();
    layouts.set_button_room(raindrop_app::button_room());
    layouts.on_payload(|drag| SharedString::from(format!("{DRAGGED}{drag}")).into());
    let (it, window) = (app.clone(), ui.as_weak());
    layouts.on_takes(move |page, data, onto, id, index| {
        let Some(((drag, ui), rules)) = dragged(&data)
            .zip(window.upgrade())
            .zip(find(&it, &page).and_then(|screen| rules(&screen)))
        else {
            return false;
        };
        let layouts = ui.global::<Layouts<'_>>();
        layouts.set_drags_pane(drag.starts_with("pane "));
        let onto = drop_of(&onto, &id, index);
        let takes = rules.takes(&drag, &onto);
        let is_tray = onto == LayoutDrop::Tray;
        let hint = rules.hint(is_tray.then_some(drag));
        layouts.set_hint(hint.text.into());
        layouts.set_is_refused(hint.is_refusal);
        takes
    });
    let window = ui.as_weak();
    layouts.on_finished(move || {
        if let Some(ui) = window.upgrade() {
            ui.global::<Layouts<'_>>().set_is_refused(false);
        }
    });
    let it = app.clone();
    layouts.on_drop(move |page, data, onto, id, index| {
        if let Some((drag, screen)) = dragged(&data).zip(find(&it, &page)) {
            screen.drop_onto(drag, drop_of(&onto, &id, index));
        }
    });
    layouts.on_scale(|panes, width| {
        let others: f32 = panes.iter().map(|pane| pane.width).sum();
        ((width - LEAST) / others.max(1.)).min(1.)
    });
    layouts.on_panes(|panes, scale| {
        list(panes.iter().map(|pane| PaneData {
            kind: pane.kind,
            width: pane.width * scale,
        }))
    });
}

impl From<DraftButton> for DraftButtonData {
    fn from(button: DraftButton) -> Self {
        Self {
            drag: button.drag.into(),
            symbol: button.icon.into(),
            label: button.label.into(),
        }
    }
}

impl From<DraftPane> for DraftPaneData {
    fn from(pane: DraftPane) -> Self {
        let (slot, buttons) = pane.slot.map(|slot| (slot.id, slot.buttons)).unwrap_or_default();
        Self {
            kind: pane_kind(pane.kind),
            id: pane.id.into(),
            label: pane.label.into(),
            width: pane.width.unwrap_or_default(),
            drag: pane.drag.into(),
            hide: pane.hide.map(ButtonData::from).unwrap_or_default(),
            grip: match pane.grip {
                Some(LayoutGrip::Left) => -1,
                Some(LayoutGrip::Right) => 1,
                None => 0,
            },
            resize: pane.resize.into(),
            slot: slot.into(),
            buttons: list(buttons.into_iter().map(DraftButtonData::from)),
            crowded: pane.crowded.unwrap_or_default().into(),
        }
    }
}

pub fn draft(draft: LayoutDraft, rules: &LayoutRules) -> LayoutData {
    let hint = rules.hint(None);
    LayoutData {
        panes: list(draft.panes.into_iter().map(DraftPaneData::from)),
        hidden: list(draft.hidden.into_iter().map(ButtonData::from)),
        rows: list(draft.buttons.chunks(IN_A_ROW).map(|row| DraftRowData {
            buttons: list(row.iter().cloned().map(DraftButtonData::from)),
        })),
        hint: hint.text.into(),
        is_refused: hint.is_refusal,
    }
}
