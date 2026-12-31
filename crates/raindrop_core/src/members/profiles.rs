//! Members' pictures, and the line each says about themselves.
//!
//! The server keeps them sealed. The key to a member's comes with every message they send, so a profile can be opened
//! once a message from its member was read here. The person's own key follows from their identity, so each of their
//! devices has it.

use std::{collections::HashMap, fmt, io::Cursor, sync::Arc};

use aws_lc_rs::digest::{SHA256, digest};
use image::{
    DynamicImage, ImageDecoder, ImageReader, codecs::jpeg::JpegEncoder, imageops::FilterType, metadata::Orientation,
};
use parking_lot::Mutex;
use prost::Message;
use raindrop_crypto::profile::{open_profile, seal_profile};
use raindrop_proto::v1::{
    GetProfilesRequest, ListMembersRequest, ProfileContent, SetProfileRequest, server_event::Event,
};
use tokio::sync::{broadcast::error::RecvError, watch};

use crate::{
    device_sync::Arrival,
    error::{ApiError, ApiResult},
    files::on_white,
    messages::groups::{ChannelGroups, GroupEvent},
    net::{Update, Updates},
    servers::{ServerSession, Shared},
    tasks::Tasks,
    time::stamp_ms,
};

/// How long the line can be, in characters.
pub const MAX_ABOUT: usize = 190;

/// The side of a picture, in pixels.
const EDGE: u32 = 256;

/// The server takes 64 KiB, with the sealing and the line about them.
const MAX_PICTURE: usize = 60 * 1024;

/// How many the server gives at once.
const BATCH: usize = 12;

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Profile {
    pub picture: Option<Picture>,
    pub about: String,
}

/// A square JPEG.
#[derive(Clone, PartialEq, Eq)]
pub struct Picture {
    /// Another for each picture, wherever it comes from.
    pub id: String,
    pub jpeg: Arc<[u8]>,
}

impl From<Vec<u8>> for Picture {
    fn from(jpeg: Vec<u8>) -> Self {
        let hash = digest(&SHA256, &jpeg);
        Self {
            id: hash.as_ref()[..16].iter().map(|byte| format!("{byte:02x}")).collect(),
            jpeg: jpeg.into(),
        }
    }
}

impl fmt::Debug for Picture {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "a picture of {} bytes", self.jpeg.len())
    }
}

/// Those that this device can open, by member.
pub type Opened = HashMap<String, Arc<Profile>>;

#[derive(Debug, thiserror::Error)]
pub enum ProfileError {
    #[error(transparent)]
    Api(#[from] ApiError),
    #[error("Your profile could not be saved.")]
    NotSealed,
}

impl Profile {
    fn is_empty(&self) -> bool {
        self.picture.is_none() && self.about.trim().is_empty()
    }

    fn encode(&self) -> Vec<u8> {
        let content = ProfileContent {
            picture_jpeg: self.picture.as_ref().map(|picture| picture.jpeg.to_vec()),
            about: shortened(self.about.trim()),
        };
        content.encode_to_vec()
    }

    fn decode(bytes: &[u8]) -> Option<Self> {
        let content = ProfileContent::decode(bytes).ok()?;
        Some(Self {
            picture: content.picture_jpeg.map(Picture::from),
            about: shortened(&content.about),
        })
    }
}

fn shortened(about: &str) -> String {
    about.chars().take(MAX_ABOUT).collect()
}

/// The middle of a picture, made small enough for a profile. `None` for what is no picture. Takes its time.
///
/// Only the pixels are kept: where and when a photograph was taken is nobody's business.
pub fn picture_from(bytes: &[u8]) -> Option<Vec<u8>> {
    let reader = ImageReader::new(Cursor::new(bytes)).with_guessed_format().ok()?;
    let mut decoder = reader.into_decoder().ok()?;
    let orientation = decoder.orientation().unwrap_or(Orientation::NoTransforms);
    let mut image = DynamicImage::from_decoder(decoder).ok()?;
    image.apply_orientation(orientation);
    let (width, height) = (image.width(), image.height());
    let side = width.min(height);
    let square = image.crop_imm((width - side) / 2, (height - side) / 2, side, side);
    let small = on_white(square.resize_exact(EDGE, EDGE, FilterType::Triangle));
    [85, 70, 55, 40].into_iter().find_map(|quality| {
        let mut jpeg = Vec::new();
        small
            .write_with_encoder(JpegEncoder::new_with_quality(&mut jpeg, quality))
            .ok()?;
        (jpeg.len() <= MAX_PICTURE).then_some(jpeg)
    })
}

pub struct Profiles(Arc<State>);

struct State {
    shared: Arc<Shared>,
    session: Arc<ServerSession>,
    opened: watch::Sender<Opened>,
    /// When each was changed that was fetched, so that only another is fetched again.
    fetched: Mutex<HashMap<String, i64>>,
}

impl Profiles {
    pub(crate) fn start(
        shared: Arc<Shared>,
        session: Arc<ServerSession>,
        groups: watch::Receiver<Option<Arc<ChannelGroups>>>,
        updates: Updates,
        tasks: &Tasks,
    ) -> Self {
        let state = Arc::new(State {
            shared,
            session,
            opened: watch::Sender::default(),
            fetched: Mutex::default(),
        });
        tasks.spawn(state.clone().follow(groups, updates));
        Self(state)
    }

    pub fn watch(&self) -> watch::Receiver<Opened> {
        self.0.opened.subscribe()
    }

    pub fn get(&self, member: &str) -> Option<Arc<Profile>> {
        self.0.opened.borrow().get(member).cloned()
    }

    /// Everybody who has read a message from the person sees it. An empty one takes it away.
    pub async fn set_own(&self, profile: Profile) -> Result<(), ProfileError> {
        let State { session, shared, .. } = &*self.0;
        let me = &session.user.user_id;
        let sealed_profile = if profile.is_empty() {
            Vec::new()
        } else {
            let key = shared.profile_key(session).ok_or(ProfileError::NotSealed)?;
            seal_profile(&key, me, &profile.encode()).map_err(|error| {
                log::warn!("profiles: not sealed: {error}");
                ProfileError::NotSealed
            })?
        };
        let is_gone = sealed_profile.is_empty();
        let set = session.api.set_profile(SetProfileRequest { sealed_profile }).await?;
        if is_gone {
            self.0.forget(me);
        } else {
            let at = stamp_ms(set.updated_at.as_ref());
            self.0.fetched.lock().insert(me.clone(), at);
            self.0.put(me, profile);
        }
        Ok(())
    }
}

impl State {
    async fn follow(self: Arc<Self>, mut groups: watch::Receiver<Option<Arc<ChannelGroups>>>, mut updates: Updates) {
        let mut identity = self.shared.identity.watch();
        let mut arrivals = self.shared.sync.arrivals();
        let mut learned = groups.borrow_and_update().as_ref().map(|groups| groups.events());
        self.read_all().await;
        loop {
            let from_groups = async {
                match &mut learned {
                    Some(events) => events.recv().await,
                    None => std::future::pending().await,
                }
            };
            tokio::select! {
                event = from_groups => match event {
                    // A message from somebody new brought their key.
                    Ok(GroupEvent::ProfileKey(member)) => {
                        self.fetched.lock().remove(&member);
                        self.fetch(vec![member]).await;
                    }
                    Ok(GroupEvent::Epoch(_)) => {}
                    Err(RecvError::Lagged(_)) => self.read_all().await,
                    Err(RecvError::Closed) => learned = None,
                },
                Ok(()) = groups.changed() => {
                    learned = groups.borrow_and_update().as_ref().map(|groups| groups.events());
                    self.read_all().await;
                }
                // Another device of the person's had keys that this one had not.
                arrival = arrivals.recv() => {
                    let is_here = |arrival: Arrival| arrival.people.contains(&self.session.server.id);
                    if arrival.map_or_else(|error| matches!(error, RecvError::Lagged(_)), is_here) {
                        self.read_all().await;
                    }
                }
                // Another identity has another key.
                Ok(()) = identity.changed() => {
                    let me = &self.session.user.user_id;
                    self.fetched.lock().remove(me);
                    self.fetch(vec![me.clone()]).await;
                }
                update = updates.next() => match update {
                    Some(Update::Resync) => self.read_all().await,
                    Some(Update::Event(event)) => {
                        if let Event::MemberProfile(changed) = &*event {
                            match changed.updated_at {
                                Some(_) => self.fetch(vec![changed.user_id.clone()]).await,
                                None => self.forget(&changed.user_id),
                            }
                        }
                    }
                    None => return,
                },
            }
        }
    }

    /// Fetches everybody's that can be opened here and is another than before.
    async fn read_all(&self) {
        let listed = match self.session.api.list_members(ListMembersRequest {}).await {
            Ok(listed) => listed,
            Err(error) => return log::warn!("profiles: could not read who is here: {error}"),
        };
        let mut wanted = Vec::new();
        for member in listed.members {
            let Some(at) = &member.profile_updated_at else {
                self.forget(&member.user_id);
                continue;
            };
            let is_new = self.fetched.lock().get(&member.user_id) != Some(&stamp_ms(Some(at)));
            if is_new && self.key_of(&member.user_id).await.is_some() {
                wanted.push(member.user_id);
            }
        }
        self.fetch(wanted).await;
    }

    async fn fetch(&self, members: Vec<String>) {
        for batch in members.chunks(BATCH) {
            if let Err(error) = self.fetch_some(batch).await {
                log::warn!("profiles: could not fetch them: {error}");
            }
        }
    }

    async fn fetch_some(&self, members: &[String]) -> ApiResult<()> {
        let request = GetProfilesRequest {
            user_ids: members.to_vec(),
        };
        let sealed = self.session.api.get_profiles(request).await?.profiles;
        for member in members {
            if !sealed.iter().any(|profile| profile.user_id == *member) {
                self.forget(member);
            }
        }
        for profile in sealed {
            let member = &profile.user_id;
            let Some(key) = self.key_of(member).await else {
                continue;
            };
            let opened = open_profile(&key, member, &profile.sealed_profile);
            match opened.ok().and_then(|bytes| Profile::decode(&bytes)) {
                Some(opened) => {
                    let at = stamp_ms(profile.updated_at.as_ref());
                    self.fetched.lock().insert(member.clone(), at);
                    self.put(member, opened);
                }
                // Under a key that a message has yet to bring.
                None => self.forget(member),
            }
        }
        Ok(())
    }

    async fn key_of(&self, member: &str) -> Option<Vec<u8>> {
        if member == self.session.user.user_id {
            return self.shared.profile_key(&self.session);
        }
        let id = member.to_owned();
        let read = self
            .session
            .store
            .run(move |store| store.store().profile_key(&id))
            .await;
        read.unwrap_or_else(|error| {
            log::warn!("profiles: no key: {error}");
            None
        })
        .map(|key| key.to_vec())
    }

    fn put(&self, member: &str, profile: Profile) {
        self.opened.send_if_modified(|opened| {
            let before = opened.insert(member.to_owned(), Arc::new(profile.clone()));
            before.as_deref() != Some(&profile)
        });
    }

    fn forget(&self, member: &str) {
        self.fetched.lock().remove(member);
        self.opened.send_if_modified(|opened| opened.remove(member).is_some());
    }
}

#[cfg(test)]
mod tests {
    use image::{Rgb, RgbImage};

    use super::*;

    #[test]
    fn a_picture_is_the_middle_of_what_was_chosen() {
        // Red on the left, green in the middle, blue on the right.
        let wide = RgbImage::from_fn(900, 300, |x, _| {
            Rgb([[255, 0, 0], [0, 255, 0], [0, 0, 255]][x as usize / 300])
        });
        let mut png = Cursor::new(Vec::new());
        wide.write_to(&mut png, image::ImageFormat::Png).unwrap();
        let jpeg = picture_from(png.get_ref()).unwrap();
        assert!(jpeg.len() <= MAX_PICTURE);
        let picture = image::load_from_memory(&jpeg).unwrap().into_rgb8();
        assert_eq!(picture.dimensions(), (EDGE, EDGE));
        let Rgb([red, green, blue]) = *picture.get_pixel(EDGE / 2, EDGE / 2);
        assert!(red < 40 && green > 200 && blue < 40);
        assert!(picture_from(b"no picture").is_none());
    }

    #[test]
    fn a_profile_comes_back_as_it_was_but_never_longer_than_it_may_be() {
        let profile = Profile {
            picture: Some(vec![1, 2, 3].into()),
            about: "  Likes boats. ".into(),
        };
        let back = Profile::decode(&profile.encode()).unwrap();
        assert_eq!(back.about, "Likes boats.");
        assert_eq!(back.picture, profile.picture);
        let long = Profile {
            picture: None,
            about: "ö".repeat(300),
        };
        assert_eq!(
            Profile::decode(&long.encode()).unwrap().about.chars().count(),
            MAX_ABOUT
        );
        assert!(Profile::default().is_empty());
    }
}
