//! The dialogs that channels and categories are made, changed and deleted with.

use std::sync::Arc;

use futures_util::future::BoxFuture;
use raindrop_core::{
    channels::{Category, Channel, ChannelKind, why_not_a_name},
    error::ApiResult,
    servers::OpenServer,
};

use crate::{
    app::App,
    page::{Button, Choice, Field, FieldKind, Icon, Link, Page, Row},
    screen::{Act, Ui},
    server::ServerView,
    wording::disappearing_label,
};

const DAY: u32 = 24 * 60 * 60;
/// How long messages can last, besides for ever.
const DISAPPEARING: [u32; 3] = [DAY, 7 * DAY, 28 * DAY];

/// One thing to write down.
struct Question {
    title: String,
    label: &'static str,
    confirm: &'static str,
    kind: FieldKind,
    before: String,
    detail: Option<&'static str>,
    note: Option<&'static str>,
    problem: fn(&str) -> Option<String>,
}

/// Asks until `answer` takes what is written, or the person gives up.
async fn ask(app: &Arc<App>, question: Question, answer: impl Fn(String) -> BoxFuture<'static, ApiResult<()>> + Send) {
    app.dialog(|ui| run(ui, question, answer)).await;
}

async fn run(mut ui: Ui, question: Question, answer: impl Fn(String) -> BoxFuture<'static, ApiResult<()>> + Send) {
    let mut error = None;
    loop {
        let mut field = Field::new("text", question.label, question.kind).starting_as(&question.before);
        field.detail = question.detail.map(str::to_owned);
        let mut page = Page::dialog(&question.title).field(field);
        if let Some(note) = question.note {
            page = page.muted(note);
        }
        let page = page
            .error(&error)
            .action(Button::main("save", question.confirm))
            .action(Button::cancel());
        if ui.ask(page).await != "save" {
            return;
        }
        error = None;
        let text = ui.typed("text");
        if let Some(problem) = (question.problem)(&text) {
            ui.complain("text", &problem);
            continue;
        }
        let app = ui.app();
        match ui.work(app.through(answer(text))).await {
            Ok(()) => return,
            Err(why) => error = Some(why.to_string()),
        }
    }
}

fn channel_name(title: String, confirm: &'static str, before: &str) -> Question {
    Question {
        title,
        label: "Channel name",
        confirm,
        kind: FieldKind::Exact,
        before: before.into(),
        detail: Some("Letters, digits and _ . - only"),
        note: None,
        problem: why_not_a_name,
    }
}

fn category_name(title: &str, confirm: &'static str, before: &str) -> Question {
    Question {
        title: title.into(),
        label: "Name",
        confirm,
        kind: FieldKind::Plain,
        before: before.into(),
        detail: None,
        note: None,
        problem: |name| match name.encode_utf16().count() {
            0 => Some("Required".into()),
            1..=64 => None,
            _ => Some("At most 64 characters.".into()),
        },
    }
}

pub async fn create(view: &ServerView, kind: ChannelKind) {
    let title = format!("Create {} channel", kind.wire_name());
    let (app, open) = (view.app().clone(), view.open().clone());
    ask(view.app(), channel_name(title, "Create", ""), move |name| {
        let (app, open) = (app.clone(), open.clone());
        Box::pin(async move {
            let id = open.channels().create(&name, kind).await?;
            app.choose_channel(&open.session.server.id, id);
            Ok(())
        })
    })
    .await;
}

pub async fn rename(view: &ServerView, channel: &Channel) {
    let question = channel_name("Rename channel".into(), "Rename", &channel.name);
    let (open, id) = (view.open().clone(), channel.id.clone());
    ask(view.app(), question, move |name| {
        let (open, id) = (open.clone(), id.clone());
        Box::pin(async move { open.channels().rename(&id, &name).await })
    })
    .await;
}

pub async fn edit_topic(view: &ServerView, channel: &Channel) {
    let question = Question {
        title: format!("Topic of #{}", channel.name),
        label: "What this channel is about",
        confirm: "Save",
        kind: FieldKind::Plain,
        before: channel.topic.clone().unwrap_or_default(),
        detail: None,
        note: Some("Everyone who can see the channel sees its topic, and so can the server, as with its name."),
        problem: |topic| (topic.encode_utf16().count() > 1024).then(|| "At most 1024 characters.".into()),
    };
    let (open, id) = (view.open().clone(), channel.id.clone());
    ask(view.app(), question, move |topic| {
        let (open, id) = (open.clone(), id.clone());
        Box::pin(async move { open.channels().set_topic(&id, &topic).await })
    })
    .await;
}

pub async fn create_category(view: &ServerView) {
    let open = view.open().clone();
    ask(view.app(), category_name("New category", "Create", ""), move |name| {
        let open = open.clone();
        Box::pin(async move { open.channels().create_category(&name).await })
    })
    .await;
}

pub async fn rename_category(view: &ServerView, category: &Category) {
    let question = category_name("Rename category", "Rename", &category.name);
    let (open, id) = (view.open().clone(), category.id.clone());
    ask(view.app(), question, move |name| {
        let (open, id) = (open.clone(), id.clone());
        Box::pin(async move { open.channels().rename_category(&id, &name).await })
    })
    .await;
}

pub async fn delete_category(view: &ServerView, category: &Category) {
    let title = format!("Delete {}?", category.name);
    let text = "Its channels stay, outside any category.";
    if view
        .app()
        .confirm(&title, text, Button::danger("delete", "Delete"))
        .await
    {
        view.app()
            .report(view.open().channels().delete_category(&category.id).await);
    }
}

pub async fn delete(view: &ServerView, channel: &Channel) {
    let (title, text) = match channel.kind {
        ChannelKind::Voice => (
            format!("Delete {}?", channel.name),
            "This deletes the voice channel for everyone, and ends its call for anybody in it. It can't be undone.",
        ),
        _ => (
            format!("Delete #{}?", channel.name),
            "This deletes the channel and every message in it, for everyone. It can't be undone. The server owner \
             keeps a copy of any messages sent before end-to-end encryption.",
        ),
    };
    if view
        .app()
        .confirm(&title, text, Button::danger("delete", "Delete"))
        .await
    {
        view.app().report(view.open().channels().delete(&channel.id).await);
    }
}

pub async fn choose_category(view: &ServerView, channel: &Channel) {
    let categories = view.open().channels().list().get().unwrap_or_default().categories;
    let now = channel.category.as_deref().unwrap_or_default();
    let place = |id: &str, name: &str| {
        let mut link = Link::to(&format!("to {id}"), Icon::Folder, name);
        link.icon = (id == now).then_some(Icon::Done);
        Row::from(link)
    };
    let page = Page::dialog(format!("Move {} to", channel.name)).row(place("", "No category"));
    let page = categories
        .iter()
        .fold(page, |page, category| page.row(place(&category.id, &category.name)));
    let page = page.action(Button::cancel());
    let answer = view.app().dialog(|mut ui| async move { ui.ask(page).await }).await;
    let Some(category) = answer.as_deref().and_then(|answer| answer.strip_prefix("to ")) else {
        return;
    };
    let category = (!category.is_empty()).then_some(category);
    view.place(&channel.id, category, None).await;
}

pub async fn set_disappearing(app: &Arc<App>, open: &Arc<OpenServer>, channel: &Channel) {
    let before = channel.disappear_after;
    let chosen = app.dialog(|ui| choose_disappearing(ui, before)).await.flatten();
    if let Some(after) = chosen.filter(|after| *after != before) {
        app.report(open.channels().set_disappearing(&channel.id, after).await);
    }
}

async fn choose_disappearing(mut ui: Ui, before: Option<u32>) -> Option<Option<u32>> {
    let mut chosen = before;
    loop {
        let choice = |after: Option<u32>| {
            let label = after.map_or_else(|| "Off".into(), disappearing_label);
            Choice::new(after.unwrap_or_default().to_string(), label)
        };
        let mut lengths = DISAPPEARING.to_vec();
        // Another app may have set one that is not offered here.
        lengths.extend(before.filter(|before| !DISAPPEARING.contains(before)));
        let options = [None].into_iter().chain(lengths.into_iter().map(Some));
        let page = Page::dialog("Disappearing messages")
            .text(
                "Messages sent from now on disappear for everyone after this long, from the server and from every \
                 device. Those already sent keep the time they had.",
            )
            .row(Row::Choice {
                id: "after".into(),
                label: "Messages disappear after".into(),
                detail: None,
                options: options.map(choice).collect(),
                chosen: choice(chosen).id,
            })
            .muted("Anyone who can see a message can still copy it or take a screenshot before it goes.")
            .action(Button::main("save", "Save"))
            .action(Button::cancel());
        ui.show(page);
        match ui.act().await {
            Act::Chose(_, after) => chosen = after.parse().ok().filter(|after| *after > 0),
            Act::Pressed(id) => return (id == "save").then_some(chosen),
            _ => {}
        }
    }
}
