//! The places on the screen where feeds are drawn. One feed may have several, and it is sent as large as the largest of
//! them needs.

use std::{collections::HashMap, sync::Arc};

use parking_lot::Mutex;
use raindrop_media_api::{Command, FeedId, Pixels, Size};

/// Draws what comes. Called from the engine's threads, which wait for it.
pub trait Canvas: Send + Sync {
    /// `turned` is how far it has to be turned clockwise to be upright, in degrees. The bytes are rows without gaps.
    fn draw(&self, size: Size, turned: u16, bytes: &[u8]);
}

struct Place {
    number: u64,
    size: Size,
    canvas: Arc<dyn Canvas>,
}

#[derive(Default)]
struct Places {
    next: u64,
    by_feed: HashMap<FeedId, Vec<Place>>,
}

pub(super) struct Pictures {
    pixels: Pixels,
    places: Mutex<Places>,
    say: Box<dyn Fn(&Command) + Send + Sync>,
}

/// Drawn for as long as this is kept.
pub struct Drawing {
    pictures: Arc<Pictures>,
    feed: FeedId,
    number: u64,
}

impl Pictures {
    /// `pixels` is how the app draws.
    pub fn new(pixels: Pixels, say: impl Fn(&Command) + Send + Sync + 'static) -> Arc<Self> {
        Arc::new(Self {
            pixels,
            places: Mutex::default(),
            say: Box::new(say),
        })
    }

    /// `size` is that of the place, in pixels.
    pub fn draw(self: &Arc<Self>, feed: FeedId, size: Size, canvas: Arc<dyn Canvas>) -> Drawing {
        let number = {
            let mut places = self.places.lock();
            places.next += 1;
            let number = places.next;
            let place = Place { number, size, canvas };
            places.by_feed.entry(feed).or_default().push(place);
            number
        };
        self.tell(feed);
        Drawing {
            pictures: self.clone(),
            feed,
            number,
        }
    }

    pub fn picture(&self, feed: FeedId, size: Size, turned: u16, bytes: &[u8]) {
        // Not under the lock, as a canvas may take its time.
        let canvases: Vec<_> = match self.places.lock().by_feed.get(&feed) {
            Some(places) => places.iter().map(|place| place.canvas.clone()).collect(),
            None => return,
        };
        for canvas in canvases {
            canvas.draw(size, turned, bytes);
        }
    }

    /// Says how large everything is, to an engine that has just started.
    pub fn tell_all(&self) {
        let feeds: Vec<_> = self.places.lock().by_feed.keys().copied().collect();
        for feed in feeds {
            self.tell(feed);
        }
    }

    fn tell(&self, feed: FeedId) {
        let largest = |places: &Vec<Place>| {
            let sizes = places.iter().map(|place| place.size);
            sizes.reduce(|a, b| Size {
                width: a.width.max(b.width),
                height: a.height.max(b.height),
            })
        };
        let size = self.places.lock().by_feed.get(&feed).and_then(largest);
        (self.say)(&Command::Draw {
            feed,
            size,
            pixels: self.pixels,
        });
    }
}

impl Drawing {
    pub fn resize(&self, size: Size) {
        let has_changed = {
            let mut places = self.pictures.places.lock();
            let mut places = places.by_feed.get_mut(&self.feed).into_iter().flatten();
            let place = places.find(|place| place.number == self.number);
            place.is_some_and(|place| std::mem::replace(&mut place.size, size) != size)
        };
        if has_changed {
            self.pictures.tell(self.feed);
        }
    }
}

impl Drop for Drawing {
    fn drop(&mut self) {
        {
            let mut places = self.pictures.places.lock();
            if let Some(of_feed) = places.by_feed.get_mut(&self.feed) {
                of_feed.retain(|place| place.number != self.number);
                if of_feed.is_empty() {
                    places.by_feed.remove(&self.feed);
                }
            }
        }
        self.pictures.tell(self.feed);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    struct Counted(Mutex<Vec<Size>>);

    impl Canvas for Counted {
        fn draw(&self, size: Size, _: u16, _: &[u8]) {
            self.0.lock().push(size);
        }
    }

    #[test]
    fn a_feed_is_as_large_as_the_largest_place_it_is_drawn_in() {
        let said = Arc::new(Mutex::new(Vec::new()));
        let heard = said.clone();
        let pictures = Pictures::new(Pixels::Rgba, move |command| {
            if let Command::Draw { feed: 7, size, .. } = command {
                heard.lock().push(size.map(|size| (size.width, size.height)));
            }
        });
        let canvas = Arc::new(Counted(Mutex::default()));
        let size = |width, height| Size { width, height };
        let tile = pictures.draw(7, size(160, 90), canvas.clone());
        let stage = pictures.draw(7, size(100, 900), canvas.clone());
        pictures.picture(7, size(4, 4), 0, &[]);
        pictures.picture(8, size(4, 4), 0, &[]);
        assert_eq!(canvas.0.lock().len(), 2, "in both places, and no other's");
        tile.resize(size(200, 90));
        tile.resize(size(200, 90));
        drop(stage);
        drop(tile);
        let expected = [
            Some((160, 90)),
            Some((160, 900)),
            Some((200, 900)),
            Some((200, 90)),
            None,
        ];
        assert_eq!(*said.lock(), expected);
    }
}
