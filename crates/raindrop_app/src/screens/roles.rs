//! A server's roles: the list, and making, changing and handing out one of them.

use std::{collections::BTreeSet, sync::Arc};

use futures_util::future::{BoxFuture, FutureExt};
use raindrop_core::{
    error::ApiResult,
    members::roles::{self, Kind, MAX_NAME, Role},
    servers::OpenServer,
};

use super::pick;
use crate::{
    app::App,
    observe::Changes,
    page::{Button, Field, FieldKind, Icon, Link, Page, Row, Section},
    screen::{Act, Ui},
};

const ROLE: &str = "role ";
const ALLOW: &str = "allow ";
const TAKE: &str = "take ";

pub fn open<'a>(app: &'a Arc<App>, open: &Arc<OpenServer>) -> BoxFuture<'a, ()> {
    let open = open.clone();
    app.page(|ui| list(ui, open)).map(drop).boxed()
}

/// What the person may do on the whole server.
fn mine(open: &OpenServer) -> Vec<String> {
    let mine = open.roles().roles().get();
    mine.map(|mine| mine.permissions).unwrap_or_default()
}

async fn list(mut ui: Ui, open: Arc<OpenServer>) {
    let app = ui.app();
    loop {
        let changes = Changes::new()
            .and(open.all_roles().all().watch())
            .and(open.all_roles().permissions().watch())
            .and(open.roles().roles().watch());
        ui.show(list_page(&open));
        let act = tokio::select! {
            act = ui.act() => act,
            () = changes.any() => continue,
        };
        if let Act::Pressed(id) = act {
            let role = id.strip_prefix(ROLE).map(str::to_owned);
            if role.is_some() || id == "new" {
                app.page(|ui| edit(ui, open.clone(), role)).boxed().await;
            }
        }
    }
}

fn list_page(open: &OpenServer) -> Page {
    let intro = Row::text(
        "Members can do everything any of their roles allows. Roles and their permissions belong to this server only.",
    );
    let there_are = open
        .all_roles()
        .permissions()
        .get()
        .map(|permissions| permissions.len());
    let rows: Vec<Row> = match open.all_roles().all().get() {
        None => vec![Row::Waiting { label: None }],
        Some(all) => {
            let link = |role: &Role| {
                let icon = match role.kind {
                    Kind::Owner => Icon::Owner,
                    Kind::Everyone => Icon::Members,
                    Kind::Custom => Icon::Shield,
                };
                Link::to(&format!("{ROLE}{}", role.id), icon, &role.name)
                    .detail(describe(role, there_are))
                    .into()
            };
            all.iter().map(link).collect()
        }
    };
    let mut sections = vec![Section::of([intro]), Section::of(rows).headed("Roles")];
    if roles::can_manage(&mine(open)) {
        let new = Button::quiet("new", "New role").icon(Icon::Add);
        sections.push(Section::of([Row::Buttons { buttons: vec![new] }]));
    }
    Page::settings("Roles", sections)
}

/// What a role allows, in one line.
fn describe(role: &Role, there_are: Option<usize>) -> String {
    let kind = match role.kind {
        Kind::Owner => "Built in · ",
        Kind::Everyone => "Every member · ",
        Kind::Custom => "",
    };
    if role
        .permissions
        .iter()
        .any(|held| held == raindrop_core::servers::permissions::ADMINISTRATOR)
    {
        return format!("{kind}Administrator: every permission");
    }
    match (role.permissions.len(), there_are) {
        (0, _) => format!("{kind}No permissions"),
        (count, Some(all)) => format!("{kind}{count} of {all} permissions"),
        (1, None) => format!("{kind}1 permission"),
        (count, None) => format!("{kind}{count} permissions"),
    }
}

/// The role as the server has it, and as it is to be.
struct Editing {
    /// `None` for a new one.
    role: Option<Role>,
    holders: Vec<String>,
    allowed: BTreeSet<String>,
    error: Option<String>,
}

impl Editing {
    fn is_changed(&self) -> bool {
        let before = self.role.iter().flat_map(|role| &role.permissions);
        self.allowed != before.cloned().collect()
    }

    /// Whether the person may change it: as it is now, and as it was.
    fn can_edit(&self, mine: &[String]) -> bool {
        let Some(role) = &self.role else {
            return roles::can_manage(mine);
        };
        role.kind != Kind::Owner && roles::can_give(mine, &role.permissions)
    }
}

async fn edit(mut ui: Ui, open: Arc<OpenServer>, id: Option<String>) {
    let app = ui.app();
    let mut editing = Editing {
        role: None,
        holders: Vec::new(),
        allowed: BTreeSet::new(),
        error: None,
    };
    if let Some(id) = &id {
        ui.show(Page::settings(
            "Role",
            vec![Section::of([Row::Waiting { label: None }])],
        ));
        match open.all_roles().one(id).await {
            Ok((role, holders)) => {
                editing.allowed.extend(role.permissions.iter().cloned());
                editing.holders = holders;
                editing.role = Some(role);
            }
            Err(error) => {
                let text = format!("This role could not be read: {error}");
                ui.ask(Page::settings("Role", vec![Section::of([Row::muted(text)])]))
                    .await;
                return;
            }
        }
    }
    let mut changed = open.all_roles().watch();
    loop {
        let changes = Changes::new()
            .and(open.all_roles().permissions().watch())
            .and(open.roles().roles().watch())
            .and(open.names().watch());
        ui.show(editor(&open, &editing));
        let act = tokio::select! {
            act = ui.act() => act,
            () = changes.any() => continue,
            Ok(()) = changed.changed() => {
                // Who has it may be another. What is being changed here stays as the person has it.
                if let Some(id) = &id {
                    match open.all_roles().one(id).await {
                        Ok((_, holders)) => editing.holders = holders,
                        // Somebody deleted it.
                        Err(error) if !error.is_network() => return,
                        Err(_) => {}
                    }
                }
                continue;
            }
        };
        let done = match act {
            Act::Switched(id, on) => {
                let name = id.strip_prefix(ALLOW).unwrap_or_default();
                if on {
                    editing.allowed.insert(name.to_owned());
                } else {
                    editing.allowed.remove(name);
                }
                Ok(false)
            }
            Act::Pressed(id) => press(&mut ui, &app, &open, &mut editing, &id).await,
            _ => Ok(false),
        };
        match done {
            Ok(true) => return,
            Ok(false) => {}
            Err(error) => editing.error = Some(error.to_string()),
        }
    }
}

/// Returns whether that was all.
async fn press(ui: &mut Ui, app: &Arc<App>, open: &OpenServer, editing: &mut Editing, id: &str) -> ApiResult<bool> {
    editing.error = None;
    let roles = open.all_roles();
    match (&editing.role, id) {
        (role, "save") => {
            let name = match role {
                Some(role) if role.kind == Kind::Everyone => role.name.clone(),
                _ => ui.typed("name"),
            };
            let problem = match name.encode_utf16().count() {
                0 => Some("A role needs a name.".to_owned()),
                length if length > MAX_NAME => Some(format!("At most {MAX_NAME} characters.")),
                _ => None,
            };
            if let Some(problem) = problem {
                ui.complain("name", &problem);
                return Ok(false);
            }
            // In the order the server has them, so that what is sent reads like the screen.
            let known = roles.permissions().get().unwrap_or_default();
            let allowed: Vec<_> = known
                .into_iter()
                .map(|known| known.name)
                .filter(|known| editing.allowed.contains(known))
                .collect();
            let Some(role) = role else {
                ui.work(roles.create(&name, allowed)).await?;
                return Ok(true);
            };
            let name = (name != role.name).then_some(name);
            let is_changed = editing.is_changed();
            ui.work(roles.change(&role.id, name, is_changed.then_some(allowed)))
                .await?;
            let (saved, _) = ui.work(roles.one(&role.id)).await?;
            app.say(format!("Saved \"{}\".", saved.name));
            editing.role = Some(saved);
        }
        (Some(role), "delete") => {
            let text = "Everyone holding it loses what it grants. This cannot be undone.";
            let title = format!("Delete \"{}\"?", role.name);
            if app.confirm(&title, text, Button::danger("delete", "Delete")).await {
                ui.work(roles.delete(&role.id)).await?;
                return Ok(true);
            }
        }
        (Some(role), "give") => {
            let members = open.roster().get().unwrap_or_default();
            let others = members
                .into_iter()
                .filter(|member| !editing.holders.contains(&member.id));
            let mut others: Vec<_> = others.map(|member| (member.id, member.username)).collect();
            others.sort_by_cached_key(|(_, name)| name.to_lowercase());
            let nobody = others.is_empty().then_some("Every member already holds it.");
            if let Some(member) = pick(app, &format!("Give \"{}\" to", role.name), nobody, others).await {
                ui.work(roles.give(&role.id, &member)).await?;
            }
        }
        (Some(role), id) => {
            if let Some(member) = id.strip_prefix(TAKE) {
                ui.work(roles.take(&role.id, member)).await?;
            }
        }
        (None, _) => {}
    }
    Ok(false)
}

fn editor(open: &OpenServer, editing: &Editing) -> Page {
    let mine = mine(open);
    let can_edit = editing.can_edit(&mine);
    let role = editing.role.as_ref();
    let mut sections = Vec::new();
    if let Some(why) = note(role, roles::can_manage(&mine), can_edit) {
        sections.push(Section::of([Row::muted(why)]));
    }
    let name = role.map(|role| role.name.as_str()).unwrap_or_default();
    let is_named_here = can_edit && role.is_none_or(|role| role.kind == Kind::Custom);
    let row = if is_named_here {
        Row::Field {
            field: Field::new("name", "Role name", FieldKind::Plain).starting_as(name),
        }
    } else {
        Link::about(Icon::Shield, name).into()
    };
    sections.push(Section::of([row]).headed("Name"));
    let known = open.all_roles().permissions().get();
    match &known {
        None => sections.push(Section::of([Row::Waiting { label: None }])),
        Some(known) => sections.extend(roles::grouped(known).into_iter().map(|(title, group)| {
            let switches = group.into_iter().map(|permission| Row::Switch {
                id: format!("{ALLOW}{}", permission.name),
                label: permission.title.clone(),
                detail: Some(permission.summary.clone()).filter(|summary| !summary.is_empty()),
                on: editing.allowed.contains(&permission.name),
                enabled: can_edit && mine.contains(&permission.name),
            });
            Section::of(switches).headed(title)
        })),
    }
    sections.extend(Section::error(&editing.error));
    if can_edit {
        let (label, is_custom) = match role {
            Some(role) => ("Save", role.kind == Kind::Custom),
            None => ("Create role", false),
        };
        let mut buttons = vec![Button::main("save", label).enabled(known.is_some())];
        buttons.extend(is_custom.then(|| Button::quiet_danger("delete", "Delete role").icon(Icon::Delete)));
        sections.push(Section::of([Row::Buttons { buttons }]));
    }
    if let Some(role) = role.filter(|role| role.kind != Kind::Everyone) {
        sections.push(holders(open, editing, roles::can_give(&mine, &role.permissions)));
    }
    let title = role.map_or("New role", |role| role.name.as_str());
    Page::settings(title, sections)
}

fn holders(open: &OpenServer, editing: &Editing, can_give: bool) -> Section {
    let mut rows: Vec<Row> = editing
        .holders
        .iter()
        .map(|member| {
            let link = Link::about(Icon::Account, open.names().show(member));
            let take = || Button::quiet(&format!("{TAKE}{member}"), "Take away");
            if can_give {
                link.button(take()).into()
            } else {
                link.into()
            }
        })
        .collect();
    if rows.is_empty() {
        rows.push(Row::muted("Nobody holds this role yet."));
    }
    if can_give {
        let give = Button::quiet("give", "Give to a member").icon(Icon::AddMember);
        rows.push(Row::Buttons { buttons: vec![give] });
    }
    Section::of(rows).headed("Members with this role")
}

/// Why it cannot be changed, or what there is to know about it.
fn note(role: Option<&Role>, can_manage: bool, can_edit: bool) -> Option<&'static str> {
    let kind = role.map(|role| role.kind);
    if kind == Some(Kind::Owner) {
        return Some(
            "The owner role holds administrator — every permission, including ones added later. It cannot be changed \
             or deleted.",
        );
    }
    if !can_manage {
        return Some("You can see this role, but changing roles needs the Manage roles permission.");
    }
    if !can_edit {
        return Some("This role grants permissions you do not hold yourself, so you cannot change it or hand it out.");
    }
    (kind == Some(Kind::Everyone)).then_some(
        "Every member holds this role. Its permissions are what a member can do before anybody gives them a role.",
    )
}

/// Whether the server has roles to look at.
pub fn is_there(open: &OpenServer) -> bool {
    open.all_roles().permissions().get().is_some()
}
