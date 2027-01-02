//! Who is in every call on a server.

use std::{sync::Arc, time::Duration};

use raindrop_proto::v1::{
    GetVoiceStatusRequest, GetVoiceStatusResponse, ScreenShareKind, VoiceParticipant, server_event::Event,
};

use super::quality::Ceiling;
use crate::{
    net::{Api, EventStream},
    servers::followed::{Applied, Followed, changes_permissions},
    tasks::Tasks,
    time::stamp_ms,
};

/// How often it is read while the event stream is down: it changes often, and is in sight all the time.
const POLL: Duration = Duration::from_secs(15);

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Participant {
    pub user: String,
    pub channel: String,
    /// Whether they are heard already, or still on their way in.
    pub is_connected: bool,
    pub is_muted: bool,
    pub is_deafened: bool,
    /// By a moderator, for everybody.
    pub is_server_muted: bool,
    /// They may only listen, watch, or not share: they lack the permission, or every place for it is taken.
    pub is_suppressed: bool,
    pub is_camera_suppressed: bool,
    pub is_share_suppressed: bool,
    pub has_camera: bool,
    pub share: Option<SharedThing>,
    /// Whether their app plays one version of a share's sound where there are two.
    pub picks_share_sound: bool,
    pub joined_at_ms: i64,
}

/// What somebody shares, as they said.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct SharedThing {
    pub is_window: bool,
    pub has_sound: bool,
}

impl From<&VoiceParticipant> for Participant {
    fn from(participant: &VoiceParticipant) -> Self {
        Self {
            user: participant.user_id.clone(),
            channel: participant.channel_id.clone(),
            is_connected: participant.connected,
            is_muted: participant.self_mute,
            is_deafened: participant.self_deaf,
            is_server_muted: participant.server_mute,
            is_suppressed: participant.suppressed,
            is_camera_suppressed: participant.camera_suppressed,
            is_share_suppressed: participant.screen_share_suppressed,
            has_camera: participant.camera_on,
            share: participant.screen_share_on.then(|| SharedThing {
                is_window: participant.screen_share_kind() == ScreenShareKind::Window,
                has_sound: participant.screen_share_audio,
            }),
            picks_share_sound: participant.picks_share_sound,
            joined_at_ms: stamp_ms(participant.joined_at.as_ref()),
        }
    }
}

/// In the order in which they joined.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CallRoster {
    /// Whether there can be calls at all.
    pub is_available: bool,
    pub most_participants: u32,
    /// 0 where the server carries none.
    pub most_cameras: u32,
    pub most_shares: u32,
    /// The best that the server's owner lets a share be sent at.
    pub ceiling: Ceiling,
    pub participants: Vec<Participant>,
}

impl Default for CallRoster {
    fn default() -> Self {
        Self {
            is_available: false,
            most_participants: 0,
            most_cameras: 0,
            most_shares: 0,
            ceiling: Ceiling::NONE,
            participants: Vec::new(),
        }
    }
}

impl From<GetVoiceStatusResponse> for CallRoster {
    fn from(status: GetVoiceStatusResponse) -> Self {
        let count = |count: i32| u32::try_from(count).unwrap_or_default();
        let mut roster = Self {
            is_available: status.available,
            most_participants: count(status.maximum_participants),
            most_cameras: count(status.maximum_camera_publishers),
            most_shares: count(status.maximum_screen_shares),
            ceiling: Ceiling::of(
                status.maximum_screen_share_height,
                status.maximum_screen_share_frame_rate,
            ),
            participants: status.participants.iter().map(Participant::from).collect(),
        };
        roster.sort();
        roster
    }
}

impl CallRoster {
    pub fn in_channel<'a>(&'a self, channel: &'a str) -> impl Iterator<Item = &'a Participant> {
        self.participants
            .iter()
            .filter(move |participant| participant.channel == channel)
    }

    fn sort(&mut self) {
        self.participants
            .sort_by(|a, b| (a.joined_at_ms, &a.user).cmp(&(b.joined_at_ms, &b.user)));
    }

    fn apply(&mut self, event: &Event) -> Applied {
        let before = self.participants.len();
        match event {
            // A member is in one call at a time, so this may also move them.
            Event::VoiceState(participant) => {
                let participant = Participant::from(participant);
                if self.participants.contains(&participant) {
                    return Applied::Nothing;
                }
                self.participants.retain(|other| other.user != participant.user);
                self.participants.push(participant);
                self.sort();
                return Applied::Changed;
            }
            Event::VoiceLeft(left) => self
                .participants
                .retain(|other| other.user != left.user_id || other.channel != left.channel_id),
            Event::ChannelDeleted(deleted) => {
                self.participants.retain(|other| other.channel != deleted.channel_id);
            }
            // Which calls the person sees may be others now.
            event if changes_permissions(event) => return Applied::ReadAgain,
            _ => {}
        }
        if self.participants.len() == before {
            Applied::Nothing
        } else {
            Applied::Changed
        }
    }
}

pub(crate) fn start(api: Api, events: &EventStream, tasks: &Tasks) -> Arc<Followed<CallRoster>> {
    let roster = Arc::<Followed<CallRoster>>::default();
    let read = move || -> futures_util::future::BoxFuture<'static, _> {
        let api = api.clone();
        Box::pin(async move {
            match api.get_voice_status(GetVoiceStatusRequest {}).await {
                Ok(status) => Ok(status.into()),
                // An older server, which has no calls.
                Err(error) if error.is("unimplemented") => Ok(CallRoster::default()),
                Err(error) => Err(error),
            }
        })
    };
    let updates = events.updates(Some(POLL));
    tasks.spawn(roster.clone().follow(updates, read, CallRoster::apply));
    roster
}

#[cfg(test)]
mod tests {
    use raindrop_proto::v1::{ChannelDeletedEvent, VoiceLeftEvent};

    use super::*;

    fn joins(user: &str, channel: &str, at: i64) -> VoiceParticipant {
        VoiceParticipant {
            user_id: user.into(),
            channel_id: channel.into(),
            joined_at: Some(prost_types::Timestamp { seconds: at, nanos: 0 }),
            ..Default::default()
        }
    }

    #[test]
    fn everybody_is_in_one_call_in_the_order_they_came() {
        let mut roster = CallRoster::from(GetVoiceStatusResponse {
            available: true,
            maximum_screen_share_height: 720,
            participants: vec![joins("late", "lounge", 9), joins("early", "lounge", 1)],
            ..Default::default()
        });
        assert_eq!(roster.ceiling, Ceiling::of(720, 0));
        let names = |roster: &CallRoster, channel: &str| -> Vec<_> {
            roster
                .in_channel(channel)
                .map(|participant| participant.user.clone())
                .collect()
        };
        assert_eq!(names(&roster, "lounge"), ["early", "late"]);

        // Muting changes nothing about the order.
        let muted = VoiceParticipant {
            self_mute: true,
            ..joins("early", "lounge", 1)
        };
        assert_eq!(roster.apply(&Event::VoiceState(muted.clone())), Applied::Changed);
        assert_eq!(roster.apply(&Event::VoiceState(muted)), Applied::Nothing);
        assert!(roster.participants[0].is_muted);
        assert_eq!(names(&roster, "lounge"), ["early", "late"]);

        assert_eq!(
            roster.apply(&Event::VoiceState(joins("early", "office", 12))),
            Applied::Changed
        );
        assert_eq!(names(&roster, "lounge"), ["late"]);
        let left = |user: &str, channel: &str| {
            Event::VoiceLeft(VoiceLeftEvent {
                user_id: user.into(),
                channel_id: channel.into(),
                ..Default::default()
            })
        };
        // Of the call they are in no longer.
        assert_eq!(roster.apply(&left("early", "lounge")), Applied::Nothing);
        assert_eq!(roster.apply(&left("late", "lounge")), Applied::Changed);
        let deleted = Event::ChannelDeleted(ChannelDeletedEvent {
            channel_id: "office".into(),
        });
        assert_eq!(roster.apply(&deleted), Applied::Changed);
        assert!(roster.participants.is_empty());
    }
}
