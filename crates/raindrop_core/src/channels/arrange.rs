//! The order of channels and categories, and what it takes to change it.

use raindrop_proto::v1::ChannelPlacement;

use super::{Category, Channel, ChannelKind, ChannelList};

/// Channels under one heading.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Section<'a> {
    pub title: SectionTitle<'a>,
    pub channels: Vec<&'a Channel>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum SectionTitle<'a> {
    /// Those of a kind that are in no category.
    Kind(ChannelKind),
    Category(&'a Category),
}

impl ChannelList {
    /// Puts the channels in order: those in no category first, then each category's. One whose category is gone counts
    /// as being in none.
    pub(super) fn sort(&mut self) {
        let categories = &self.categories;
        let place = |channel: &Channel| {
            let category = channel.category.as_deref()?;
            categories.iter().position(|known| known.id == category)
        };
        self.channels
            .sort_by_cached_key(|channel| (place(channel), channel.position, channel.name.to_lowercase()));
    }

    fn category_of(&self, channel: &Channel) -> Option<&Category> {
        let category = channel.category.as_deref()?;
        self.categories.iter().find(|known| known.id == category)
    }

    /// The channel list as it is drawn: a heading for each kind of channel in no category, and then one for each
    /// category, though there is nothing in it. `even_empty` names kinds that have a heading without a channel, for
    /// whoever may make the first. Direct messages are apart.
    pub fn sections(&self, even_empty: &[ChannelKind]) -> Vec<Section<'_>> {
        let shared = || self.channels.iter().filter(|channel| !channel.is_direct());
        let kinds = [ChannelKind::Text, ChannelKind::Voice, ChannelKind::Unknown];
        let by_kind = kinds.into_iter().filter_map(|kind| {
            let channels: Vec<_> = shared()
                .filter(|channel| channel.kind == kind && self.category_of(channel).is_none())
                .collect();
            let title = SectionTitle::Kind(kind);
            (!channels.is_empty() || even_empty.contains(&kind)).then_some(Section { title, channels })
        });
        let by_category = self.categories.iter().map(|category| Section {
            title: SectionTitle::Category(category),
            channels: shared()
                .filter(|channel| self.category_of(channel) == Some(category))
                .collect(),
        });
        by_kind.chain(by_category).collect()
    }

    /// Where everything in `category` goes when the channel `id` moves there, in front of `before` or to the end. Empty
    /// when nothing would change. Outside the categories a channel stays among its own kind.
    pub fn placements(&self, id: &str, category: Option<&str>, before: Option<&str>) -> Vec<ChannelPlacement> {
        let shared = || self.channels.iter().filter(|channel| !channel.is_direct());
        let Some(moving) = shared().find(|channel| channel.id == id) else {
            return Vec::new();
        };
        let target = category.and_then(|id| self.categories.iter().find(|known| known.id == id));
        let is_there = |channel: &Channel| self.category_of(channel) == target;
        let by_kind = target.is_none();

        let mut now: Vec<_> = shared().filter(|channel| is_there(channel)).collect();
        if by_kind {
            now.sort_by_key(|channel| channel.kind);
        }
        let mut after: Vec<_> = now.iter().copied().filter(|channel| channel.id != id).collect();
        let at = after
            .iter()
            .position(|channel| Some(channel.id.as_str()) == before && (!by_kind || channel.kind == moving.kind));
        let end = after
            .iter()
            .rposition(|channel| !by_kind || channel.kind <= moving.kind)
            .map_or(0, |last| last + 1);
        after.insert(at.unwrap_or(end), moving);
        if now == after {
            return Vec::new();
        }
        let place = |(position, channel): (usize, &&Channel)| ChannelPlacement {
            channel_id: channel.id.clone(),
            category_id: target.map(|category| category.id.clone()),
            position: position as i32,
        };
        after.iter().enumerate().map(place).collect()
    }

    pub(super) fn place(&mut self, places: &[ChannelPlacement]) {
        for channel in &mut self.channels {
            if let Some(place) = places.iter().find(|place| place.channel_id == channel.id) {
                channel.category.clone_from(&place.category_id);
                channel.position = place.position;
            }
        }
        self.sort();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn channel(id: &str, kind: ChannelKind, category: Option<&str>, position: i32) -> Channel {
        Channel {
            id: id.into(),
            name: id.into(),
            kind,
            permissions: Vec::new(),
            position,
            category: category.map(str::to_owned),
            topic: None,
            participants: Vec::new(),
            disappear_after: None,
        }
    }

    fn text(id: &str, category: Option<&str>, position: i32) -> Channel {
        channel(id, ChannelKind::Text, category, position)
    }

    fn list(channels: Vec<Channel>) -> ChannelList {
        let category = |id: &str| Category {
            id: id.to_lowercase(),
            name: id.into(),
        };
        let mut list = ChannelList {
            channels,
            categories: vec![category("Work"), category("Food")],
        };
        list.sort();
        list
    }

    fn direct() -> Channel {
        Channel {
            participants: vec!["me".into(), "them".into()],
            ..text("dm", None, 0)
        }
    }

    fn ids<'a>(channels: impl IntoIterator<Item = &'a Channel>) -> Vec<&'a str> {
        channels.into_iter().map(|channel| channel.id.as_str()).collect()
    }

    #[test]
    fn channels_are_in_their_categories_by_place_and_then_by_name() {
        let list = list(vec![
            text("lunch", Some("food"), 1),
            text("breakfast", Some("food"), 0),
            text("Zebra", None, 0),
            text("apple", None, 0),
            text("first", None, -1),
            text("standup", Some("work"), 0),
            text("lost", Some("gone"), 5),
        ]);
        assert_eq!(
            ids(&list.channels),
            ["first", "apple", "Zebra", "lost", "standup", "breakfast", "lunch"]
        );
    }

    #[test]
    fn headings_are_for_the_kinds_and_then_for_every_category() {
        let list = list(vec![
            text("general", None, 0),
            channel("call", ChannelKind::Voice, None, 0),
            text("menu", Some("food"), 0),
            channel("kitchen", ChannelKind::Voice, Some("food"), 0),
            direct(),
        ]);
        let sections = list.sections(&[ChannelKind::Text]);
        let titles: Vec<_> = sections.iter().map(|section| section.title).collect();
        assert_eq!(
            titles,
            [
                SectionTitle::Kind(ChannelKind::Text),
                SectionTitle::Kind(ChannelKind::Voice),
                SectionTitle::Category(&list.categories[0]),
                SectionTitle::Category(&list.categories[1]),
            ]
        );
        let channels: Vec<_> = sections
            .iter()
            .map(|section| ids(section.channels.iter().copied()))
            .collect();
        assert_eq!(
            channels,
            [vec!["general"], vec!["call"], vec![], vec!["kitchen", "menu"]]
        );
        assert_eq!(ids(list.direct()), ["dm"]);
        let nothing = ChannelList::default();
        assert_eq!(nothing.sections(&[]), []);
        assert_eq!(nothing.sections(&[ChannelKind::Text]).len(), 1);
    }

    #[test]
    fn moving_a_channel_places_all_where_it_goes() {
        let list = list(vec![
            text("a", Some("food"), 0),
            text("b", Some("food"), 1),
            text("c", Some("food"), 2),
            text("general", None, 0),
            text("random", None, 1),
            channel("call", ChannelKind::Voice, None, 2),
            direct(),
        ]);
        let moved = |id, category, before| -> Vec<String> {
            list.placements(id, category, before)
                .iter()
                .map(|place| {
                    let category = place.category_id.as_deref().unwrap_or("-");
                    format!("{} {category} {}", place.channel_id, place.position)
                })
                .collect()
        };
        assert_eq!(
            moved("c", Some("food"), Some("a")),
            ["c food 0", "a food 1", "b food 2"]
        );
        assert_eq!(
            moved("random", Some("food"), None),
            ["a food 0", "b food 1", "c food 2", "random food 3"]
        );
        let to_the_end_of_its_kind = ["general - 0", "random - 1", "a - 2", "call - 3"];
        assert_eq!(moved("a", None, None), to_the_end_of_its_kind);
        assert_eq!(moved("a", Some("gone"), None), to_the_end_of_its_kind);
        assert_eq!(
            moved("general", None, Some("call")),
            ["random - 0", "general - 1", "call - 2"],
            "never among another kind"
        );
        let nothing: [&str; 0] = [];
        assert_eq!(moved("b", Some("food"), Some("c")), nothing);
        assert_eq!(moved("random", None, None), nothing);
        assert_eq!(moved("nowhere", None, None), nothing);
        assert_eq!(moved("dm", Some("food"), None), nothing);
    }

    #[test]
    fn a_direct_channel_is_with_the_other_and_never_opens_by_itself() {
        let dm = direct();
        assert_eq!((dm.other_than("me"), dm.other_than("ME")), (Some("them"), Some("them")));
        assert_eq!(text("general", None, 0).other_than("me"), None);
        let list = list(vec![
            direct(),
            channel("call", ChannelKind::Voice, None, -1),
            text("general", None, 0),
        ]);
        let opened = |last| list.to_open(last).map(|channel| channel.id.as_str());
        assert_eq!(opened(None), Some("general"));
        assert_eq!(opened(Some("gone")), Some("general"));
        assert_eq!(opened(Some("dm")), Some("dm"));
        let only_direct = ChannelList {
            channels: vec![direct()],
            ..Default::default()
        };
        assert_eq!(only_direct.to_open(None), None);
    }
}
