//! The person's own picture and line on a server, and their name there.

use std::sync::Arc;

use raindrop_core::{
    members::{MAX_ABOUT, Picture, Profile, picture_from},
    servers::OpenServer,
};

use super::settings::username;
use crate::{
    app::App,
    observe::Changes,
    page::{Button, Field, FieldKind, Icon, Link, Page, Row},
    screen::{Act, Ui},
};

pub async fn open(app: &Arc<App>, open: &Arc<OpenServer>) {
    app.dialog(|ui| run(ui, open.clone())).await;
}

async fn run(mut ui: Ui, open: Arc<OpenServer>) {
    let app = ui.app();
    let me = open.session.user.user_id.clone();
    let before = open.profiles().and_then(|profiles| profiles.get(&me));
    let before = before.as_deref().cloned().unwrap_or_default();
    let mut picture = before.picture.clone();
    let mut error = None;
    loop {
        let changes = Changes::new().and(open.username());
        ui.show(page(&app, &open, picture.as_ref(), &before.about, &error));
        let act = tokio::select! {
            act = ui.act() => act,
            () = changes.any() => continue,
        };
        let Act::Pressed(id) = act else {
            continue;
        };
        error = None;
        match id.as_str() {
            "username" => username::change(&app, open.clone()).await,
            "choose" => match ui.work(choose(&app)).await {
                Ok(Some(chosen)) => picture = Some(chosen),
                Ok(None) => {}
                Err(why) => error = Some(why.into()),
            },
            "clear" => picture = None,
            "save" => {
                let about = ui.typed("about");
                if about.chars().count() > MAX_ABOUT {
                    ui.complain("about", &format!("At most {MAX_ABOUT} characters."));
                    continue;
                }
                let profile = Profile {
                    picture: picture.clone(),
                    about,
                };
                let Some(profiles) = open.profiles() else {
                    return;
                };
                match ui.work(profiles.set_own(profile)).await {
                    Ok(()) => return,
                    Err(why) => error = Some(why.to_string()),
                }
            }
            _ => return,
        }
    }
}

/// `None` when the person gave up.
async fn choose(app: &Arc<App>) -> Result<Option<Picture>, &'static str> {
    const UNREADABLE: &str = "That picture could not be read. Try a JPEG or PNG.";
    let folder = app.core().shared.files.new_opened("picture");
    let folder = folder
        .ok()
        .and_then(|path| Some(path.parent()?.to_string_lossy().into_owned()));
    let folder = folder.ok_or("There is no room on this device for the picture.")?;
    let Some(path) = app.platform().pick_picture(folder).await else {
        return Ok(None);
    };
    let read = app.blocking(move |_| picture_from(&std::fs::read(path).ok()?)).await;
    read.map(|jpeg| Some(jpeg.into())).ok_or(UNREADABLE)
}

fn page(app: &App, open: &OpenServer, picture: Option<&Picture>, about: &str, error: &Option<String>) -> Page {
    let name = open.username().borrow().clone();
    let username = Link::to("username", Icon::Account, "Username").detail(&name);
    let page = Page::dialog("Your profile");
    if open.profiles().is_none() {
        return page
            .row(username.into())
            .muted("This server does not keep profiles.")
            .action(Button::quiet("close", "Close"));
    }
    let choose = match picture {
        Some(_) => "Change",
        None => "Choose picture",
    };
    let mut buttons = vec![Button::quiet("choose", choose).icon(Icon::Image)];
    buttons.extend(picture.map(|_| Button::quiet("clear", "Remove")));
    page.row(Row::Picture {
        avatar: app.avatar_with(&open.session.user.user_id, &name, picture),
    })
    .row(Row::Buttons { buttons })
    .row(username.into())
    .field(Field::new("about", "About you", FieldKind::Paragraph).starting_as(about))
    .muted("Encrypted on this device. Members see it once they have read a message from you; the server cannot.")
    .error(error)
    .action(Button::main("save", "Save"))
    .action(Button::cancel())
}
