//! What the main view is made of, how it ships, and what may be done to it.

use std::collections::{BTreeMap, HashSet};

use super::{Layout, Pane, VERSION};

pub mod panes {
    pub const SERVERS: &str = "servers";
    pub const CHANNELS: &str = "channels";
    /// The chat, or the call.
    pub const CONTENT: &str = "content";
    pub const MEMBERS: &str = "members";
}

/// The toolbars that hold buttons.
pub mod slots {
    pub const RAIL_FOOTER: &str = "rail.footer";
    pub const USER_PANEL: &str = "user.trailing";
    pub const TOP_BAR: &str = "topBar.trailing";
}

pub mod buttons {
    pub const ADD_SERVER: &str = "server.add";
    pub const SETTINGS: &str = "app.settings";
    pub const MUTE: &str = "voice.mute";
    pub const DEAFEN: &str = "voice.deafen";
    pub const CAMERA: &str = "voice.camera";
    pub const SCREEN_SHARE: &str = "voice.screen";
    pub const SPEAKERPHONE: &str = "voice.speakerphone";
    pub const SEARCH: &str = "messages.search";
    pub const PINS: &str = "messages.pins";
    pub const MEMBERS: &str = "members.toggle";
}

/// A button that a slot can hold.
#[derive(Clone, Copy, Debug)]
pub struct Button {
    pub id: &'static str,
    /// What the editor calls it.
    pub label: &'static str,
}

pub const BUTTONS: [Button; 10] = [
    button(buttons::ADD_SERVER, "Add a server"),
    button(buttons::SETTINGS, "User settings"),
    button(buttons::MUTE, "Mute"),
    button(buttons::DEAFEN, "Deafen"),
    button(buttons::CAMERA, "Camera"),
    button(buttons::SCREEN_SHARE, "Share screen"),
    button(buttons::SPEAKERPHONE, "Speaker"),
    button(buttons::SEARCH, "Search messages"),
    button(buttons::PINS, "Pinned messages"),
    button(buttons::MEMBERS, "Show members"),
];

const fn button(id: &'static str, label: &'static str) -> Button {
    Button { id, label }
}

/// The chat keeps at least this much before the member list goes behind its button.
pub const MIN_CONTENT_WIDTH: f64 = 440.0;
/// A window under this shows one pane at a time.
pub const NARROW: f64 = 680.0;

/// What a pane may do. The ones to reach servers, channels and messages with can be moved, but not hidden.
pub struct PaneRule {
    pub id: &'static str,
    /// What the editor calls it.
    pub label: &'static str,
    pub can_hide: bool,
    /// The toolbar that a button dropped anywhere on the pane goes to.
    pub slot: Option<&'static str>,
    pub width: Width,
}

#[derive(Clone, Copy)]
pub enum Width {
    Fixed(f64),
    /// What the others leave.
    Rest,
    Between {
        min: f64,
        usual: f64,
        max: f64,
    },
}

/// In the order they ship.
pub const PANES: [PaneRule; 4] = [
    PaneRule {
        id: panes::SERVERS,
        label: "Servers",
        can_hide: false,
        slot: Some(slots::RAIL_FOOTER),
        // The icons have one size.
        width: Width::Fixed(76.0),
    },
    PaneRule {
        id: panes::CHANNELS,
        label: "Channels",
        can_hide: false,
        slot: Some(slots::USER_PANEL),
        // Shows a name of 25 characters whole, on its row in the user panel.
        width: Width::Between {
            min: 220.0,
            usual: 300.0,
            max: 440.0,
        },
    },
    PaneRule {
        id: panes::CONTENT,
        label: "Chat",
        can_hide: false,
        slot: Some(slots::TOP_BAR),
        width: Width::Rest,
    },
    PaneRule {
        id: panes::MEMBERS,
        label: "Members",
        can_hide: true,
        slot: None,
        width: Width::Between {
            min: 180.0,
            usual: 240.0,
            max: 400.0,
        },
    },
];

/// The settings sit beside the person's name: they are this device's, while a server's own open from its name. The
/// speaker button is left out, since a fourth one there leaves no room for the name; on a phone it is in the call's bar.
const SLOTS: [(&str, &[&str]); 3] = [
    (slots::RAIL_FOOTER, &[buttons::ADD_SERVER]),
    (
        slots::USER_PANEL,
        &[buttons::MUTE, buttons::DEAFEN, buttons::CAMERA, buttons::SETTINGS],
    ),
    (slots::TOP_BAR, &[buttons::SEARCH, buttons::PINS, buttons::MEMBERS]),
];

pub fn pane_rule(id: &str) -> Option<&'static PaneRule> {
    PANES.iter().find(|rule| rule.id == id)
}

impl PaneRule {
    fn fit(&self, pane: Option<Pane>) -> Pane {
        let wanted = pane
            .as_ref()
            .and_then(|pane| pane.width)
            .filter(|width| width.is_finite());
        Pane {
            id: self.id.into(),
            width: match self.width {
                Width::Fixed(width) => Some(width),
                Width::Rest => None,
                Width::Between { min, usual, max } => Some(wanted.unwrap_or(usual).clamp(min, max)),
            },
            visible: !self.can_hide || pane.is_none_or(|pane| pane.visible),
        }
    }
}

pub(super) fn default_layout() -> Layout {
    let owned = |ids: &[&str]| ids.iter().map(|id| (*id).to_owned()).collect();
    Layout {
        version: VERSION,
        panes: PANES.iter().map(|rule| rule.fit(None)).collect(),
        slots: SLOTS
            .iter()
            .map(|(slot, ids)| ((*slot).to_owned(), owned(ids)))
            .collect(),
    }
}

impl Layout {
    /// The one place a layout is made valid, whether it was read, imported or edited:
    ///
    /// - a pane listed twice keeps its first place, and one that is missing comes back beside the neighbour it ships
    ///   with;
    /// - widths are held to the pane's range, and panes that may not be hidden are shown;
    /// - a missing slot gets its usual buttons, an emptied one stays empty, and none holds a button twice;
    /// - the way to the settings goes back to its usual slot when it is in none.
    pub(super) fn normalize(self) -> Self {
        let Self { panes, mut slots, .. } = self;
        let mut seen = HashSet::new();
        let mut fitted: Vec<Pane> = Vec::with_capacity(panes.len());
        for pane in panes {
            if seen.insert(pane.id.clone()) {
                fitted.push(match pane_rule(&pane.id) {
                    Some(rule) => rule.fit(Some(pane)),
                    None => pane,
                });
            }
        }
        let mut before = None;
        for rule in &PANES {
            if !seen.contains(rule.id) {
                let place = before.and_then(|before| fitted.iter().position(|pane| pane.id == before));
                fitted.insert(place.map_or(0, |place| place + 1), rule.fit(None));
            }
            before = Some(rule.id);
        }

        for ids in slots.values_mut() {
            let mut seen = HashSet::new();
            ids.retain(|id| seen.insert(id.clone()));
        }
        for (slot, ids) in usual_slots() {
            slots.entry(slot).or_insert(ids);
        }
        if !slots.values().flatten().any(|id| id == buttons::SETTINGS) {
            let slot = slots.entry(slots::USER_PANEL.to_owned()).or_default();
            slot.push(buttons::SETTINGS.to_owned());
        }
        Self {
            version: VERSION,
            panes: fitted,
            slots,
        }
    }
}

fn usual_slots() -> BTreeMap<String, Vec<String>> {
    default_layout().slots
}
