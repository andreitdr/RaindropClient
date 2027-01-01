//! In the place of a server's conversation when this device has no session with it, which is rare: a lapsed one is
//! renewed without a word. Each case asks for the one thing that is missing.

use std::sync::Arc;

use chrono::DateTime;
use raindrop_core::{
    error::ApiError,
    identity::authenticator,
    servers::{
        Connection, Server, ServerProfile,
        sign_in::{Answers, SignInError},
    },
};

use super::{
    pair, remove,
    settings::{self, Place},
};
use crate::{
    page::{Button, Field, FieldKind, Page},
    screen::Ui,
    wording::day_and_time,
};

#[derive(Clone, Copy, PartialEq, Eq)]
enum Need {
    Code,
    /// This device is waiting to be let in without one.
    Waiting,
    Username,
    /// This device was removed from the account, and has to set itself up afresh.
    FreshDevice,
    /// The account belongs to another identity now.
    OtherIdentity,
    /// A moderator removed the person.
    Removed,
    Retry,
}

fn need(refusal: &ApiError, code_instead: bool) -> Need {
    match refusal.code.as_str() {
        code if authenticator::is_wanted_by(code) => Need::Code,
        "authenticator_locked" | "recovery_cancelled" => Need::Code,
        "recovery_pending" if !code_instead => Need::Waiting,
        "recovery_pending" => Need::Code,
        "invalid_username" => Need::Username,
        "invalid_credentials" | "device_exists" => Need::FreshDevice,
        "identity_mismatch" => Need::OtherIdentity,
        "banned" | "removed_from_server" => Need::Removed,
        _ => Need::Retry,
    }
}

/// Returns once there is something else to show.
pub async fn run(mut ui: Ui, server: Arc<Server>) {
    let app = ui.app();
    let mut standing = server.standing();
    let (mut code_instead, mut error) = (false, None);
    loop {
        let Some(profile) = app.core().shared.list.get(server.id()) else {
            return;
        };
        let now = standing.borrow_and_update().clone();
        let (page, need) = match &now.connection {
            Connection::New | Connection::Open(_) => return,
            Connection::Failed(why) => (unreachable(&profile, why), Need::Retry),
            Connection::SignedOut(refusal) => {
                let need = need(refusal, code_instead);
                let waits_until = app.core().shared.sessions.recovery_wait(server.id()).map(day_and_time);
                let is_replacing = app.core().shared.replacing.pending_on(server.id()).is_some();
                (
                    signed_out(&profile.name, refusal, need, waits_until, is_replacing),
                    need,
                )
            }
        };
        let page = page
            .error(&error)
            .action(Button::quiet("remove", "Remove server…"))
            // Without channels there is no button beside the person's name, so this is the way there.
            .action(Button::quiet("settings", "User settings"));
        ui.show(Page {
            busy: now.trying,
            ..page
        });
        let pressed = tokio::select! {
            pressed = ui.pressed() => pressed,
            Ok(()) = standing.changed() => continue,
        };
        error = None;
        let typed = ui.typed("answer");
        let done = match (pressed.as_str(), need) {
            ("remove", _) => {
                remove::remove(&app, profile).await;
                continue;
            }
            ("settings", _) => {
                settings::open(&app, Place::Device).await;
                continue;
            }
            ("instead", _) => {
                code_instead = true;
                continue;
            }
            ("lost", _) => {
                if !confirm_wait(&ui, &profile.name).await {
                    continue;
                }
                code_instead = false;
                let (starting, id) = (app.clone(), profile.id);
                ui.work(app.through(async move { starting.core().start_recovery(&id).await }))
                    .await
            }
            (_, Need::Code | Need::Username) if !ui.filled(&["answer"]) => continue,
            (_, Need::Code) => {
                let answers = Answers {
                    authenticator_code: Some(&typed),
                    ..Answers::default()
                };
                ui.work(server.sign_in(answers)).await
            }
            (_, Need::Username) => {
                let answers = Answers {
                    username: Some(&typed),
                    ..Answers::default()
                };
                ui.work(server.sign_in(answers)).await
            }
            (_, Need::FreshDevice) => {
                let again = server.clone();
                ui.work(app.through(async move { again.start_over().await })).await
            }
            (_, Need::OtherIdentity) => {
                app.page(pair::run).await;
                continue;
            }
            (_, Need::Waiting | Need::Removed | Need::Retry) => {
                server.try_again();
                continue;
            }
        };
        if let Err(why) = done {
            error = Some(why.to_string());
        }
        ui.clear("answer");
    }
}

/// It names the address, because one that has gone stale, that of a home server whose IP changed, looks exactly like a
/// server that is down.
fn unreachable(server: &ServerProfile, why: &SignInError) -> Page {
    let is_network = matches!(why, SignInError::Api(error) if error.is_network());
    let (name, address) = (&server.name, server.address());
    let page = if is_network {
        Page::pane().heading(format!("Can't reach {name}")).text(format!(
            "Nothing answered at {address}. Check your connection, that the server is running, and that its address \
             has not changed."
        ))
    } else {
        Page::pane()
            .heading(format!("Could not connect to {name}"))
            .text(why.to_string())
    };
    page.action(Button::main("go", "Try again"))
}

fn signed_out(name: &str, refusal: &ApiError, need: Need, waits_until: Option<String>, is_replacing: bool) -> Page {
    let was_stopped = refusal.is("recovery_cancelled");
    let (text, field, action) = match need {
        Need::Code => (
            if is_replacing {
                format!(
                    "Replacing your identity on {name} needs a code from your old authenticator, or one of your old \
                     backup codes."
                )
            } else if was_stopped {
                format!(
                    "One of your devices stopped this device from being added to your account on {name} without a \
                     code. Enter a code from your authenticator app, or a backup code — or add this device from one \
                     you still use."
                )
            } else {
                format!(
                    "Your account on {name} has an authenticator, and this device is new to it. Enter a code from \
                     your authenticator app, or a backup code."
                )
            },
            Some("Authenticator code"),
            "Sign in",
        ),
        Need::Waiting => (
            match waits_until {
                Some(ends) => format!(
                    "This device will be added to your account on {name} on {ends}, and signs in by itself then. Your \
                     other devices have been told and can stop it. If you find a code before then, you can use it \
                     instead."
                ),
                None => refusal.message.clone(),
            },
            None,
            "Check now",
        ),
        Need::Username => (
            format!("{name} no longer has your account — it may have been reset. Pick a username to join it again."),
            Some("Username"),
            "Join again",
        ),
        Need::FreshDevice => (
            format!(
                "This device can no longer sign in to {name}: it was removed from your account, or the account was \
                 reset. Set it up again to keep using it here. Messages already on this device for {name} will be gone."
            ),
            None,
            "Set this device up again",
        ),
        Need::OtherIdentity => (
            format!(
                "Your account on {name} now belongs to a different identity, so this device can no longer sign in to \
                 it. It was replaced with your recovery words on another device, or the account was taken back with a \
                 claim code from whoever runs the server. If that was you, use the device that holds your account \
                 now, or pair this one with it: your messages stay on this device."
            ),
            None,
            "Pair again",
        ),
        Need::Removed => (removed(name, refusal), None, "Try again"),
        Need::Retry => (refusal.message.clone(), None, "Try again"),
    };
    let field = field.map(|label| Field::new("answer", label, FieldKind::Exact));
    let page = Page::pane().heading(format!("Sign in to {name}")).text(text);
    let page = match field {
        Some(field) => page.field(field),
        None => page,
    };
    page.action(Button::main("go", action))
        .when(need == Need::Code && !was_stopped && !is_replacing, |page| {
            page.action(Button::quiet("lost", "I lost my authenticator and codes"))
        })
        .when(need == Need::Waiting, |page| {
            page.action(Button::quiet("instead", "Enter a code instead"))
        })
}

/// For a kick the server says until when.
fn removed(name: &str, refusal: &ApiError) -> String {
    let until = refusal
        .metadata
        .get("until")
        .and_then(|until| DateTime::parse_from_rfc3339(until).ok());
    match until {
        Some(until) => format!(
            "A moderator removed you from {name} until {}. You can sign in again after that.",
            day_and_time(until.into())
        ),
        None => format!("You are banned from {name}. Only its moderators can let you back in."),
    }
}

async fn confirm_wait(ui: &Ui, name: &str) -> bool {
    let text = format!(
        "If you have lost your authenticator and every backup code, this device can still be added to your account on \
         {name} — after a wait the server sets, usually a week. Any device you still use Raindrop on is told at once \
         and can stop it, so nobody with only your recovery words can quietly get in. If you still have another \
         device, add this one from it instead."
    );
    let yes = Button::main("start", "Start the wait");
    ui.confirm("Lost your authenticator?", &text, yes).await
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn an_identity_being_replaced_needs_a_code_of_the_old_authenticator() {
        let refusal = ApiError::new("authenticator_required", "A code is needed.");
        let need = need(&refusal, false);
        let page = |is_replacing| format!("{:?}", signed_out("Home", &refusal, need, None, is_replacing));
        assert!(page(false).contains("I lost my authenticator and codes"));
        let replacing = page(true);
        assert!(replacing.contains("Replacing your identity on Home needs a code from your old authenticator"));
        // Waiting to be let in is for a device of the identity that the account has.
        assert!(!replacing.contains("I lost my authenticator"));
    }
}
