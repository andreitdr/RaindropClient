//! How the person hears and sees somebody in calls, and muting them for everybody.

use std::sync::Arc;

use raindrop_core::{
    servers::{OpenServer, permissions},
    voice::{self, members::MemberMedia},
};

use crate::{
    app::App,
    observe::Changes,
    page::{Button, Icon, Page, Row, Slider},
    screen::{Act, Ui},
};

const VOLUME: &str = "volume";
const HIDE: &str = "hide";
const MUTE: &str = "mute";

pub(crate) async fn open(app: &Arc<App>, open: &Arc<OpenServer>, member: String) {
    if member != open.session.user.user_id {
        app.dialog(|ui| run(ui, open.clone(), member)).await;
    }
}

async fn run(mut ui: Ui, open: Arc<OpenServer>, member: String) {
    let app = ui.app();
    let server = open.session.server.id.clone();
    let mut error = None;
    loop {
        let changes = Changes::new()
            .and(app.core().shared.preferences.watch())
            .and(open.calls().watch())
            .and(open.names().watch())
            .and(open.roles().roles().watch());
        let roster = open.calls().get().unwrap_or_default();
        let Some(caller) = roster.participants.iter().find(|caller| caller.user == member) else {
            // They left the call, and with it what there is to set.
            return;
        };
        let media = app.media_of(&server, &member);
        let may_mute = open.roles().can(permissions::MUTE_MEMBERS);
        let switch = |id: &str, label: &str, detail: &str, on: bool| Row::Switch {
            id: id.into(),
            label: label.into(),
            detail: Some(detail.into()),
            on,
            enabled: true,
        };
        let slider = Slider::volume(VOLUME, "Volume", media.volume);
        let mut page = Page::dialog(open.names().show(&member)).row(Row::Slider { slider });
        if caller.has_camera {
            page = page.row(switch(
                HIDE,
                "Hide camera",
                "Only for you — they are not told",
                media.video_hidden,
            ));
        }
        page = page.row(switch(MUTE, "Mute", "Only for you", media.muted));
        let is_muted = caller.is_server_muted;
        if may_mute {
            let button = if is_muted {
                Button::outlined("everyone", "Unmute for everyone").icon(Icon::Voice)
            } else {
                Button::quiet_danger("everyone", "Mute for everyone").icon(Icon::VoiceOff)
            };
            page = page.row(Row::Buttons { buttons: vec![button] });
        }
        ui.show(page.error(&error).action(Button::quiet("close", "Close")));
        let act = tokio::select! {
            act = ui.act() => act,
            () = changes.any() => continue,
        };
        error = None;
        let media = match act {
            Act::Slid(id, volume) if id == VOLUME => MemberMedia { volume, ..media },
            Act::Switched(id, on) if id == HIDE => MemberMedia {
                video_hidden: on,
                ..media
            },
            Act::Switched(id, on) if id == MUTE => MemberMedia { muted: on, ..media },
            Act::Pressed(id) if id == "everyone" => {
                let done = ui.work(voice::mute_for_everyone(&open, &member, !is_muted)).await;
                error = done.err().map(|error| error.to_string());
                continue;
            }
            Act::Pressed(_) => return,
            _ => continue,
        };
        app.report(app.core().shared.members.set(&server, &member, media));
    }
}
