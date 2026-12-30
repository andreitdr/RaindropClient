//! The messages that members reported, for a server's administrators to judge.

use std::{collections::HashSet, sync::Arc};

use futures_util::future::{BoxFuture, FutureExt};
use raindrop_core::{
    channels::Channel,
    members::{
        Reports,
        reports::{MAX_NOTE, Report, Status},
    },
    servers::{OpenServer, followed::Reading, permissions},
};

use super::removal;
use crate::{
    app::App,
    observe::Changes,
    page::{Button, Choice, Field, FieldKind, Icon, Link, MenuItem, Page, Row, Section},
    screen::{Act, Ui},
    server::Badge,
    shelf::{FileShelf, Shown},
    wording::{counted, moment},
};

pub fn open<'a>(app: &'a Arc<App>, open: &Arc<OpenServer>) -> BoxFuture<'a, ()> {
    let open = open.clone();
    app.page(|ui| run(ui, open)).map(drop).boxed()
}

/// How many wait for an administrator. `None` when there are none, or they are not the person's to judge.
pub fn waiting(open: &OpenServer) -> Option<Badge> {
    let pages = open.reports(true)?.pages().get()?;
    let count = pages.reports.len();
    let label = match pages.has_more() {
        // Everything that was read may have been dealt with.
        true => format!("{}+", count.max(1)),
        false if count == 0 => return None,
        false => count.to_string(),
    };
    let what = if label == "1" { "open report" } else { "open reports" };
    Some(Badge {
        description: format!("{label} {what}"),
        label,
    })
}

struct Looking {
    are_open: bool,
    /// The reports whose files the person asked to see. What was reported may be something that nobody wants to come
    /// across.
    uncovered: HashSet<String>,
    shelf: Arc<FileShelf>,
    error: Option<String>,
}

async fn run(mut ui: Ui, open: Arc<OpenServer>) {
    let app = ui.app();
    let (of_open, of_closed) = (open.reports(true), open.reports(false));
    let Some((of_open, of_closed)) = of_open.zip(of_closed) else {
        return;
    };
    let lists = [of_open.pages().watch(), of_closed.pages().watch()];
    let find = move |id: &str| {
        lists.iter().find_map(|pages| {
            let pages = pages.borrow();
            let mut files = pages.ready()?.reports.iter().flat_map(|report| &report.files);
            let mut received = files.by_ref().filter_map(|file| file.received.clone());
            received
                .find(|received| received.file.id == id)
                .map(|file| Shown::Received(file.into()))
        })
    };
    let mut looking = Looking {
        are_open: true,
        uncovered: HashSet::new(),
        shelf: FileShelf::new(app.clone(), open.clone(), Box::new(find)),
        error: None,
    };
    looking.shelf.read_policy().await;
    loop {
        let reports = if looking.are_open { of_open } else { of_closed };
        let changes = Changes::new()
            .and(of_open.pages().watch())
            .and(of_closed.pages().watch())
            .and(open.names().watch())
            .and(open.channels().list().watch())
            .and(open.roles().roles().watch())
            .and(looking.shelf.watch());
        ui.show(page(&open, reports, &looking));
        let act = tokio::select! {
            act = ui.act() => act,
            () = changes.any() => continue,
        };
        looking.error = None;
        match act {
            Act::Chose(_, tab) => looking.are_open = tab == "open",
            Act::Pressed(id) if id == "more" => {
                looking.error = ui.work(reports.read_more()).await.err().map(|error| error.to_string());
            }
            Act::Pressed(id) => {
                let Some((action, report)) = id.split_once(' ') else {
                    continue;
                };
                let known = reports.pages().get().unwrap_or_default().reports;
                let Some(report) = known.into_iter().find(|known| known.id == report) else {
                    continue;
                };
                match act_on(&mut ui, &app, &open, reports, &mut looking, &report, action).await {
                    Ok(true) => return,
                    Ok(false) => {}
                    Err(error) => looking.error = Some(error.to_string()),
                }
            }
            _ => {}
        }
    }
}

/// Returns whether it led somewhere else.
async fn act_on(
    ui: &mut Ui,
    app: &Arc<App>,
    open: &OpenServer,
    reports: &Reports,
    looking: &mut Looking,
    report: &Report,
    action: &str,
) -> raindrop_core::error::ApiResult<bool> {
    let name = || open.names().show(&report.author);
    match action {
        "files" => {
            if !looking.uncovered.remove(&report.id) {
                looking.uncovered.insert(report.id.clone());
                let received = report.files.iter().filter_map(|file| file.received.clone());
                looking.shelf.bring(received.map(|received| (received, false)));
            }
        }
        "resolve" | "dismiss" => {
            let status = if action == "resolve" {
                Status::Resolved
            } else {
                Status::Dismissed
            };
            if let Some(note) = ask_note(app, status).await {
                let note = Some(note).filter(|note| !note.is_empty());
                ui.work(reports.answer(&report.id, status, note)).await?;
            }
        }
        "reopen" => ui.work(reports.answer(&report.id, Status::Open, None)).await?,
        "jump" => {
            app.close_pages();
            app.go_to(&open.session.server.id, &report.channel, report.message.clone());
            return Ok(true);
        }
        "delete" => {
            let text = "This deletes the message for everyone. It was end-to-end encrypted, so the server keeps no copy, \
                        apart from this report.";
            if app
                .confirm("Delete message?", text, Button::danger("delete", "Delete"))
                .await
            {
                ui.work(reports.delete_message(&report.message)).await?;
                offer_to_close(ui, app, reports, report, "The message is deleted.").await?;
            }
        }
        "kick" | "ban" => {
            let (removal, done) = match action {
                "kick" => (removal::ask_kick(app, &name()).await, format!("{} is kicked.", name())),
                _ => (removal::ask_ban(app, &name()).await, format!("{} is banned.", name())),
            };
            if let Some(removal) = removal {
                ui.work(open.moderation().remove(&report.author, removal)).await?;
                offer_to_close(ui, app, reports, report, &done).await?;
            }
        }
        _ => {}
    }
    Ok(false)
}

/// Nothing that is done about a report closes it by itself.
async fn offer_to_close(
    ui: &mut Ui,
    app: &Arc<App>,
    reports: &Reports,
    report: &Report,
    done: &str,
) -> raindrop_core::error::ApiResult<()> {
    if !report.status.is_open() {
        app.say(done);
        return Ok(());
    }
    let yes = Button::main("resolve", "Mark resolved");
    if app.confirm(done, "Is the report dealt with?", yes).await {
        ui.work(reports.answer(&report.id, Status::Resolved, None)).await?;
    }
    Ok(())
}

/// `None` when the person gives up, and nothing when they write nothing.
async fn ask_note(app: &Arc<App>, status: Status) -> Option<String> {
    let (title, text, yes) = match status {
        Status::Dismissed => (
            "Dismiss report?",
            "Dismiss it when it needed nothing. The other administrators see who dismissed it and why.",
            "Dismiss",
        ),
        _ => (
            "Mark resolved?",
            "Say what was done about it, for the other administrators.",
            "Resolve",
        ),
    };
    let asked = app.dialog(|mut ui| async move {
        loop {
            let page = Page::dialog(title)
                .text(text)
                .field(Field::new("note", "Note (optional)", FieldKind::Plain))
                .action(Button::main("yes", yes))
                .action(Button::cancel());
            if ui.ask(page).await != "yes" {
                return None;
            }
            let note = ui.typed("note");
            if note.encode_utf16().count() <= MAX_NOTE {
                return Some(note);
            }
            ui.complain("note", &format!("At most {MAX_NOTE} characters."));
        }
    });
    asked.await.flatten()
}

fn page(open: &OpenServer, reports: &Reports, looking: &Looking) -> Page {
    let tab = |id: &str, label: &str| Choice {
        id: id.into(),
        label: label.into(),
    };
    let (chosen, heading, nothing) = match looking.are_open {
        true => (
            "open",
            "Waiting for an administrator",
            "Nothing is waiting for an administrator.",
        ),
        false => ("closed", "Dealt with", "No report has been resolved or dismissed yet."),
    };
    let top = [
        Row::Choice {
            id: "tab".into(),
            label: "Reports".into(),
            detail: None,
            options: vec![tab("open", "Open"), tab("closed", "Closed")],
            chosen: chosen.into(),
        },
        Row::muted(
            "Members report messages they think break this server's rules. The text was end-to-end encrypted; the \
             reporter revealed it, and the server checked that its author's device sent it.",
        ),
    ];
    let top = [Section::of(top)].into_iter().chain(Section::error(&looking.error));
    let mut page = Page::settings("Reported messages", top.collect());
    let pages = reports.pages().watch();
    let pages = pages.borrow();
    match &*pages {
        Reading::Loading => page.section(Section::of([Row::Waiting { label: None }]).headed(heading)),
        Reading::Failed(error) => {
            let text = format!("The reports could not be read: {error}");
            page.section(Section::of([Row::muted(text)]).headed(heading))
        }
        Reading::Ready(pages) => {
            if pages.reports.is_empty() && !pages.has_more() {
                return page.section(Section::of([Row::muted(nothing)]).headed(heading));
            }
            for (at, report) in pages.reports.iter().enumerate() {
                let card = Section::of(card(open, report, looking));
                page = page.section(if at == 0 { card.headed(heading) } else { card });
            }
            page.when(pages.has_more(), |page| {
                let more = Button::quiet("more", "Load more");
                page.section(Section::of([Row::Buttons { buttons: vec![more] }]))
            })
        }
    }
}

fn card(open: &OpenServer, report: &Report, looking: &Looking) -> Vec<Row> {
    let names = open.names();
    let list = open.channels().list().get().unwrap_or_default();
    let channel = list.get(&report.channel);
    let place = match channel {
        _ if report.is_direct => "a direct message".into(),
        Some(channel) => format!("#{}", channel.name),
        None => "a channel you cannot see, or one deleted since".into(),
    };
    let mut rows = vec![
        Link::about(Icon::Flag, format!("{} in {place}", names.show(&report.author)))
            .menu(actions(open, report, channel))
            .into(),
        match report.text.as_str() {
            "" => Row::muted("The message had no text."),
            text => Row::text(format!("“{text}”")),
        },
    ];
    rows.extend(files(report, looking));
    if let Some(reason) = &report.reason {
        rows.push(Row::text(format!("Reason: {reason}")));
    }
    rows.push(Row::muted(format!(
        "Reported by {} · {} · sent {}",
        names.show(&report.reporter),
        moment(report.reported_at_ms),
        moment(report.sent_at_ms),
    )));
    if !report.status.is_open() {
        let how = if report.status == Status::Resolved {
            "Resolved"
        } else {
            "Dismissed"
        };
        let who = report
            .closed_by
            .as_ref()
            .map_or("the server owner".into(), |who| names.show(who));
        let when = report
            .closed_at_ms
            .map(|at| format!(" · {}", moment(at)))
            .unwrap_or_default();
        let note = report
            .note
            .as_ref()
            .map(|note| format!(" · {note}"))
            .unwrap_or_default();
        rows.push(Row::muted(format!("{how} by {who}{when}{note}")));
    }
    rows
}

fn files(report: &Report, looking: &Looking) -> Vec<Row> {
    if report.files.is_empty() {
        return Vec::new();
    }
    let count = counted(report.files.len(), "file");
    if report.files.iter().all(|file| file.received.is_none()) {
        return vec![Row::muted(format!(
            "{count}, which cannot be opened from this report: the reporter's app did not send the keys, or the report \
             was closed more than a week ago."
        ))];
    }
    let is_shown = looking.uncovered.contains(&report.id);
    let (label, icon) = match is_shown {
        true => ("Hide files".into(), Icon::Hidden),
        false => (format!("Show {count}"), Icon::Shown),
    };
    let button = Button::outlined(&format!("files {}", report.id), label).icon(icon);
    let mut rows = vec![Row::Buttons { buttons: vec![button] }];
    if is_shown {
        rows.push(Row::Files {
            files: report
                .files
                .iter()
                .map(|file| looking.shelf.reported_file(file))
                .collect(),
            shelf: looking.shelf.clone(),
        });
    }
    rows
}

/// `channel` is where the message was, if the person can see that.
fn actions(open: &OpenServer, report: &Report, channel: Option<&Channel>) -> Vec<MenuItem> {
    let is_mine = report.author == open.session.user.user_id;
    let can = |permission| open.roles().can(permission);
    let is_open = report.status.is_open();
    let can_delete = channel.is_some_and(|channel| {
        !report.is_direct && !channel.is_direct() && (is_mine || channel.can(permissions::MANAGE_MESSAGES))
    });
    let all = [
        (is_open, "resolve", Icon::Done, "Resolve…"),
        (is_open, "dismiss", Icon::Close, "Dismiss…"),
        (!is_open, "reopen", Icon::Flag, "Reopen"),
        (channel.is_some(), "jump", Icon::Speech, "Jump to message"),
        (can_delete, "delete", Icon::Delete, "Delete message…"),
        (
            can(permissions::KICK_MEMBERS) && !is_mine,
            "kick",
            Icon::Timer,
            "Kick author…",
        ),
        (
            can(permissions::BAN_MEMBERS) && !is_mine,
            "ban",
            Icon::Block,
            "Ban author…",
        ),
    ];
    let offered = all.into_iter().filter(|(is_offered, ..)| *is_offered);
    offered
        .map(|(_, id, icon, label)| {
            let item = MenuItem::new(&format!("{id} {}", report.id), icon, label);
            if matches!(id, "delete" | "ban") {
                item.danger()
            } else {
                item
            }
        })
        .collect()
}
