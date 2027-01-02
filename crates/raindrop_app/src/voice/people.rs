//! Somebody in a call, as every list and tile shows them.

use raindrop_core::{
    servers::OpenServer,
    voice::{members::MemberMedia, roster::Participant},
};

use crate::{app::App, page::Icon, paint::Avatar};

#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct CallPerson {
    pub id: String,
    pub name: String,
    pub avatar: Avatar,
    /// Those who are still on their way in are drawn fainter.
    pub is_connected: bool,
    /// Everybody else has a menu: [`ServerView::open_caller`](crate::ServerView::open_caller).
    pub is_you: bool,
    pub marks: Vec<CallMark>,
}

#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct CallMark {
    pub icon: Icon,
    /// The same in words.
    pub label: String,
    /// It is nothing they chose themselves.
    pub is_wrong: bool,
}

/// Who speaks in the call that this device is in. Apart from everything else, as it changes all the time.
#[derive(Clone, Debug, Default, PartialEq, Eq, uniffi::Record)]
pub struct Speaking {
    pub server: String,
    pub members: Vec<String>,
}

impl App {
    pub(crate) fn media_of(&self, server: &str, member: &str) -> MemberMedia {
        self.core().shared.members.get(server, member)
    }

    pub(crate) fn caller(&self, open: &OpenServer, participant: &Participant) -> CallPerson {
        let is_you = participant.user == open.session.user.user_id;
        let name = open.names().show(&participant.user);
        let media = if is_you {
            MemberMedia::default()
        } else {
            self.media_of(&open.session.server.id, &participant.user)
        };
        CallPerson {
            avatar: self.avatar(open, &participant.user, &name),
            id: participant.user.clone(),
            name,
            is_connected: participant.is_connected,
            is_you,
            marks: marks(participant, &media),
        }
    }
}

/// `media` is how the person has them.
fn marks(participant: &Participant, media: &MemberMedia) -> Vec<CallMark> {
    let mut marks = Vec::new();
    let mut add = |when: bool, icon: Icon, label: &str, is_wrong: bool| {
        marks.extend(when.then(|| CallMark {
            icon,
            label: label.into(),
            is_wrong,
        }));
    };
    let (by_moderator, only_listens) = (participant.is_server_muted, participant.is_suppressed);
    add(by_moderator, Icon::VoiceOff, "Muted for everyone by a moderator", true);
    add(
        !by_moderator && only_listens,
        Icon::Silenced,
        "Can listen but not speak here",
        true,
    );
    // Being deafened says it already.
    let is_muted = !by_moderator && !only_listens && participant.is_muted && !participant.is_deafened;
    add(is_muted, Icon::VoiceOff, "Muted", false);
    add(participant.is_deafened, Icon::HeadsetOff, "Deafened", false);
    add(media.muted, Icon::SoundOff, "Muted by you", false);
    add(
        participant.has_camera && media.video_hidden,
        Icon::VideoOff,
        "Camera hidden by you",
        false,
    );
    if let Some(share) = participant.share {
        let label = match (share.is_window, share.has_sound) {
            (true, true) => "Sharing a window, with its sound",
            (true, false) => "Sharing a window",
            (false, true) => "Sharing their screen, with its sound",
            (false, false) => "Sharing their screen",
        };
        add(true, Icon::ShareScreen, label, false);
    }
    marks
}

#[cfg(test)]
mod tests {
    use raindrop_core::voice::roster::SharedThing;

    use super::*;

    #[test]
    fn what_matters_most_about_somebody_is_said_once() {
        let quiet = Participant {
            user: "ana".into(),
            channel: "lounge".into(),
            is_connected: true,
            is_muted: false,
            is_deafened: false,
            is_server_muted: false,
            is_suppressed: false,
            is_camera_suppressed: false,
            is_share_suppressed: false,
            has_camera: false,
            share: None,
            picks_share_sound: true,
            joined_at_ms: 0,
        };
        let said = |participant: &Participant, media: &MemberMedia| -> Vec<_> {
            let marks = marks(participant, media).into_iter();
            marks.map(|mark| (mark.label, mark.is_wrong)).collect()
        };
        let usual = MemberMedia::default();
        assert!(said(&quiet, &usual).is_empty());
        let deafened = Participant {
            is_muted: true,
            is_deafened: true,
            ..quiet.clone()
        };
        assert_eq!(said(&deafened, &usual), [("Deafened".into(), false)]);
        let muted = Participant {
            is_muted: true,
            is_suppressed: true,
            is_server_muted: true,
            has_camera: true,
            share: Some(SharedThing {
                is_window: true,
                has_sound: false,
            }),
            ..quiet
        };
        let hidden = MemberMedia {
            muted: true,
            video_hidden: true,
            ..usual
        };
        assert_eq!(
            said(&muted, &hidden),
            [
                ("Muted for everyone by a moderator".into(), true),
                ("Muted by you".into(), false),
                ("Camera hidden by you".into(), false),
                ("Sharing a window".into(), false),
            ]
        );
    }
}
