//! How the main view is arranged: its panes from left to right, and the buttons in each pane's toolbar.
//!
//! Ids are open strings. One that this version does not know is kept and drawn as nothing, so that what a newer
//! version wrote survives being saved by this one.

mod rules;
mod store;
#[cfg(test)]
mod tests;

use std::collections::BTreeMap;

use serde::{Deserialize, Deserializer, Serialize};
use serde_json::Value;

pub use rules::{
    BUTTON_ROOM, BUTTONS, Button, MIN_CONTENT_WIDTH, NARROW, PANES, PaneRule, Width, buttons, pane_rule, panes, slots,
};
pub use store::Layouts;

/// Written into every layout. One with another number is still read.
const VERSION: i64 = 1;

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Pane {
    pub id: String,
    /// `None` for the pane that takes what the others leave.
    #[serde(default, deserialize_with = "lenient", skip_serializing_if = "Option::is_none")]
    pub width: Option<f64>,
    #[serde(default = "shown", deserialize_with = "shown_unless_false")]
    pub visible: bool,
}

/// Always as [`normalize`](Self::normalize) leaves it: every way to make one ends there.
#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct Layout {
    version: i64,
    panes: Vec<Pane>,
    slots: BTreeMap<String, Vec<String>>,
}

/// Where a button is, or is to go: a slot, and the place in it.
#[derive(Clone, Copy, Debug)]
pub struct Place<'a> {
    pub slot: &'a str,
    pub index: usize,
}

#[derive(Debug, thiserror::Error)]
#[error("That file is not a Raindrop layout.")]
pub struct NotALayout(#[source] serde_json::Error);

/// A pane that the person can widen, and has to before its buttons fit beside each other.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Crowded {
    pub pane: &'static str,
    pub buttons: usize,
    /// The least width that has room for them.
    pub needs: f64,
}

/// The main view's panes that fit in a window.
#[derive(Clone, Debug, PartialEq)]
pub struct Arrangement {
    /// One pane at a time, with the servers and channels behind a drawer: the layout does not apply.
    pub narrow: bool,
    /// Those this version can draw.
    pub panes: Vec<Pane>,
    /// Whether the member list is behind its button for want of room.
    pub members_folded: bool,
}

impl Default for Layout {
    fn default() -> Self {
        rules::default_layout()
    }
}

impl Layout {
    pub fn panes(&self) -> &[Pane] {
        &self.panes
    }

    pub fn pane(&self, id: &str) -> Option<&Pane> {
        self.panes.iter().find(|pane| pane.id == id)
    }

    pub fn slot(&self, id: &str) -> &[String] {
        self.slots.get(id).map_or(&[], Vec::as_slice)
    }

    /// What `text` describes, made valid. Fails when it is something else altogether.
    pub fn parse(text: &str) -> Result<Self, NotALayout> {
        serde_json::from_str(text)
            .and_then(|value: Value| Self::from_value(&value))
            .map_err(NotALayout)
    }

    pub fn from_value(value: &Value) -> serde_json::Result<Self> {
        #[derive(Deserialize)]
        struct Written {
            #[serde(default)]
            panes: Option<Vec<Pane>>,
            #[serde(default)]
            slots: Option<BTreeMap<String, Vec<Value>>>,
        }
        // A list would be read as the fields in their order.
        if !value.is_object() {
            return Err(serde::de::Error::custom("a layout is an object"));
        }
        let written = Written::deserialize(value)?;
        let texts = |ids: Vec<Value>| ids.iter().filter_map(|id| id.as_str().map(str::to_owned)).collect();
        let slots = written.slots.unwrap_or_default();
        Ok(Self {
            version: VERSION,
            panes: written.panes.unwrap_or_default(),
            slots: slots.into_iter().map(|(slot, ids)| (slot, texts(ids))).collect(),
        }
        .normalize())
    }

    pub fn to_value(&self) -> Value {
        serde_json::to_value(self).expect("a layout is plain JSON")
    }

    /// For a file the person keeps.
    pub fn to_text(&self) -> String {
        serde_json::to_string_pretty(self).expect("a layout is plain JSON")
    }

    // Edits. Each returns the layout as it would then be, and the editor saves the last one.

    /// Moves a pane before the one now at `to`, or to the end.
    #[must_use]
    pub fn move_pane(&self, id: &str, to: usize) -> Self {
        let mut next = self.clone();
        if let Some(from) = next.panes.iter().position(|pane| pane.id == id) {
            let pane = next.panes.remove(from);
            let to = if from < to { to - 1 } else { to };
            next.panes.insert(to.min(next.panes.len()), pane);
        }
        next.normalize()
    }

    #[must_use]
    pub fn resize_pane(&self, id: &str, width: f64) -> Self {
        self.with_pane(id, |pane| pane.width = Some(width))
    }

    #[must_use]
    pub fn show_pane(&self, id: &str, visible: bool) -> Self {
        self.with_pane(id, |pane| pane.visible = visible)
    }

    fn with_pane(&self, id: &str, change: impl FnOnce(&mut Pane)) -> Self {
        let mut next = self.clone();
        if let Some(pane) = next.panes.iter_mut().find(|pane| pane.id == id) {
            change(pane);
        }
        next.normalize()
    }

    /// Puts a button at a place: taken from where it was, or a copy from the tray. No slot holds the same button twice,
    /// so dropping one where it already is only moves it.
    #[must_use]
    pub fn place_button(&self, button: &str, to: Place<'_>, from: Option<Place<'_>>) -> Self {
        let mut next = self.clone();
        let mut index = to.index;
        let mut take = |slots: &mut BTreeMap<String, Vec<String>>, place: Place<'_>| {
            if let Some(slot) = slots.get_mut(place.slot)
                && slot.get(place.index).is_some_and(|id| id == button)
            {
                slot.remove(place.index);
                if place.slot == to.slot && place.index < index {
                    index -= 1;
                }
            }
        };
        if let Some(from) = from {
            take(&mut next.slots, from);
        }
        if let Some(index) = next.slot(to.slot).iter().position(|id| id == button) {
            take(&mut next.slots, Place { index, ..to });
        }
        let slot = next.slots.entry(to.slot.to_owned()).or_default();
        slot.insert(index.min(slot.len()), button.to_owned());
        next.normalize()
    }

    #[must_use]
    pub fn remove_button(&self, from: Place<'_>) -> Self {
        let mut next = self.clone();
        if let Some(slot) = next.slots.get_mut(from.slot)
            && from.index < slot.len()
        {
            slot.remove(from.index);
        }
        next.normalize()
    }

    /// The pane that has more buttons than it has room for. The others cannot be widened by themselves, so nothing is said
    /// of them. Those that this version does not know are drawn as nothing, and take no room.
    pub fn crowded(&self) -> Option<Crowded> {
        rules::crowded(self)
    }

    /// What is shown in a window this wide. `members_wanted` is whether the person asked to see the member list even
    /// where there is no room for it.
    pub fn arrange(&self, width: f64, members_wanted: bool) -> Arrangement {
        let is_known = |pane: &&Pane| pane.visible && pane_rule(&pane.id).is_some();
        let visible = || self.panes.iter().filter(is_known);
        let narrow = width < NARROW;
        let others: f64 = visible()
            .filter(|pane| pane.id != panes::MEMBERS)
            .filter_map(|pane| pane.width)
            .sum();
        let members = visible().find(|pane| pane.id == panes::MEMBERS);
        let members_folded = members
            .is_some_and(|members| narrow || width - others - members.width.unwrap_or_default() < MIN_CONTENT_WIDTH);
        let is_shown = |pane: &&Pane| pane.id != panes::MEMBERS || !members_folded || members_wanted;
        Arrangement {
            narrow,
            panes: visible().filter(is_shown).cloned().collect(),
            members_folded,
        }
    }
}

fn shown() -> bool {
    true
}

fn shown_unless_false<'de, D: Deserializer<'de>>(value: D) -> Result<bool, D::Error> {
    Ok(Value::deserialize(value)? != Value::Bool(false))
}

/// A width that is no number is none.
fn lenient<'de, D: Deserializer<'de>>(value: D) -> Result<Option<f64>, D::Error> {
    Ok(Value::deserialize(value)?.as_f64())
}
