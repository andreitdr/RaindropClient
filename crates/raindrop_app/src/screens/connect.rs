//! Adding a server. There is nothing to sign in with: this device does that. Only a new account needs a name.

use std::sync::Arc;

use raindrop_core::{
    identity::authenticator,
    servers::{
        ClaimCode, Connecting,
        sign_in::{Answers, SignInError},
    },
};
use raindrop_proto::v1::{GetUserStatusResponse, Session, UserState};

use super::address;
use crate::{
    app::App,
    page::{Button, Field, FieldKind, Page},
    screen::Ui,
};

/// Returns the new server's id.
pub async fn run(mut ui: Ui) -> String {
    let app = ui.app();
    let mut error = None;
    loop {
        let page = Page::card("Add a server")
            .heading("Connect to a Raindrop server")
            .text("Raindrop servers are self-hosted. Enter the address someone gave you.");
        let page = address::fields(page)
            .field(Field::new("name", "Nickname (optional)", FieldKind::Plain))
            .error(&error)
            .action(Button::main("connect", "Connect"));
        ui.ask(page).await;
        error = None;
        let Some((host, port)) = address::read(&ui) else {
            continue;
        };
        let name = Some(ui.typed("name"))
            .filter(|name| !name.is_empty())
            .unwrap_or_else(|| host.clone());
        let (mut connecting, status) = match ui.work(reach(&app, &host, port)).await {
            Ok(reached) => reached,
            Err(why) => {
                error = Some(explain(why, "Could not connect: "));
                continue;
            }
        };
        let joined = app.page(|ui| join(ui, &mut connecting, status, &name)).await;
        let Some(session) = joined else {
            // Keys made for a server that nothing lists would never be used.
            app.through(connecting.abandon()).await;
            continue;
        };
        let adding = app.clone();
        let added = app.through(async move { adding.core().add(connecting, session, &name).await });
        match ui.work(added).await {
            Ok(id) => return id,
            Err(why) => error = Some(explain(why, "Something went wrong: ")),
        }
    }
}

async fn reach(app: &Arc<App>, host: &str, port: u16) -> Result<(Connecting, GetUserStatusResponse), SignInError> {
    app.platform().allow_reaching(host.into()).await;
    let shared = &app.core().shared;
    let identity = shared
        .identity
        .current()
        .ok_or(raindrop_core::identity::IdentityError::Missing)?;
    let vault = shared.vault.current();
    let connecting = Connecting::reach(shared.list.clone(), identity, &vault, host, port).await?;
    let status = connecting.status().await?;
    Ok((connecting, status))
}

/// A server's refusal is worded for the person. Anything else needs a few words before it.
fn explain(error: SignInError, before: &str) -> String {
    match error {
        SignInError::Api(error) => error.message,
        error => format!("{before}{error}"),
    }
}

/// Signs this device in. Nothing at all is asked when the person has an account there: another device of theirs joined,
/// or they are adding back a server they removed.
async fn join(mut ui: Ui, connecting: &mut Connecting, status: GetUserStatusResponse, server: &str) -> Session {
    let is_new = matches!(status.state(), UserState::Unregistered | UserState::Erased);
    let (mut needs_invite, mut needs_code, mut claiming) = (connecting.invite_only(), false, false);
    let mut error = None;
    let mut asks = is_new;
    loop {
        let page = Page::card(if is_new { "Join this server" } else { "Signing you in" }).heading(server);
        let page = if needs_code {
            page.text(
                "Your account has an authenticator, and this device is new to it. Enter a code from your \
                 authenticator app.",
            )
        } else if claiming {
            page.text(
                "Lost everything — every device, your recovery words? Whoever runs this server can give you a claim \
                 code to take your account back with this identity. Your username and roles stay; messages from \
                 before cannot be read, and other members see that your identity changed.",
            )
        } else if is_new {
            page.text("Pick the name you go by on this server. There is no password: this device signs you in.")
        } else {
            page.text(match &status.username {
                Some(name) => format!("You are {name} on this server."),
                None => "You already have an account on this server.".into(),
            })
        };
        if !asks {
            ui.show(page.row(crate::page::Row::Waiting { label: None }));
        } else {
            let claim = Field::new("claim", "Claim code", FieldKind::Exact).detail("From whoever runs this server");
            let invite = Field::new("invite", "Invite code", FieldKind::Capitals)
                .detail("This server lets people in by invite. Ask a member for a code.");
            let code = Field::new("code", "Authenticator code", FieldKind::Exact).detail("Or one of your backup codes");
            let page = page
                .when(claiming, |page| page.field(claim))
                .when(is_new && !claiming, |page| {
                    page.field(Field::new("username", "Username", FieldKind::Exact))
                        .when(needs_invite, |page| page.field(invite))
                })
                .when(needs_code, |page| page.field(code))
                .error(&error)
                .action(Button::main(
                    "go",
                    match (is_new, claiming, needs_code) {
                        (true, true, _) => "Take my account back",
                        (true, false, _) => "Join",
                        (false, _, true) => "Sign in",
                        (false, _, false) => "Try again",
                    },
                ))
                .when(is_new && !needs_code, |page| {
                    page.action(Button::quiet(
                        "claim",
                        if claiming {
                            "Join with a new username instead"
                        } else {
                            "I have a claim code from the owner"
                        },
                    ))
                });
            if ui.ask(page).await == "claim" {
                (claiming, error) = (!claiming, None);
                continue;
            }
            let wanted: Vec<_> = [
                ("claim", claiming),
                ("username", is_new && !claiming),
                ("invite", is_new && !claiming && needs_invite),
                ("code", needs_code),
            ]
            .into_iter()
            .filter_map(|(field, is_wanted)| is_wanted.then_some(field))
            .collect();
            if !ui.filled(&wanted) {
                continue;
            }
            if claiming {
                let Some(claim) = ClaimCode::parse(&ui.typed("claim")) else {
                    error = Some("That is not a claim code. It starts with RDC1-.".into());
                    continue;
                };
                ui.work(connecting.use_claim(claim)).await;
            }
        }

        let (username, code, invite) = (ui.typed("username"), ui.typed("code"), ui.typed("invite"));
        let answers = Answers {
            username: (is_new && !claiming).then_some(username.as_str()),
            authenticator_code: needs_code.then_some(code.as_str()),
            invite_code: (is_new && !claiming && needs_invite).then_some(invite.as_str()),
            ..Answers::default()
        };
        match ui.work(connecting.sign_in(answers)).await {
            Ok(session) => return session,
            // A server that did not say so when it was reached.
            Err(SignInError::Api(why)) if why.is("invite_required") && !needs_invite => {
                (needs_invite, error) = (true, None);
            }
            Err(SignInError::Api(why)) if authenticator::is_wanted_by(&why.code) => {
                // The first refusal only says that a code is wanted.
                error = needs_code.then_some(why.message);
                needs_code = true;
                ui.clear("code");
            }
            Err(why) => error = Some(explain(why, "Something went wrong: ")),
        }
        asks = true;
    }
}
