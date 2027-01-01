//! Making a theme of one's own, or changing one: its colours, and what they look like together.

use std::sync::Arc;

use raindrop_core::look::{Color, Theme, is_built_in};

use crate::{
    app::App,
    page::{Button, Field, FieldKind, Icon, Page, Row, Section, Segment},
    paint::Paint,
    screen::{Act, Ui},
};

const NAME: &str = "name";
const BRIGHTNESS: &str = "brightness";
const DARK: &str = "dark";
const LIGHT: &str = "light";

type Of = fn(&mut Theme) -> &mut Color;

/// Every colour that a theme is made of.
const COLORS: [(&str, &str, Of); 7] = [
    ("accent", "Accent", |theme| &mut theme.accent),
    ("rail", "Rail", |theme| &mut theme.surfaces.rail),
    ("sidebar", "Sidebar", |theme| &mut theme.surfaces.sidebar),
    ("chat", "Chat background", |theme| &mut theme.surfaces.chat),
    ("raised", "Raised surfaces", |theme| &mut theme.surfaces.raised),
    ("online", "Online indicator", |theme| &mut theme.surfaces.online),
    ("attention", "Unread and mentions", |theme| {
        &mut theme.surfaces.attention
    }),
];

/// Changes one of the person's own, or makes a new one that begins as `theme`.
pub async fn edit(app: &Arc<App>, theme: Theme, is_new: bool) {
    app.page(|ui| run(ui, theme, is_new)).await;
}

async fn run(mut ui: Ui, mut theme: Theme, is_new: bool) {
    let app = ui.app();
    if is_new {
        theme.name = format!("{} copy", theme.name);
    }
    loop {
        ui.show(page(&mut theme, is_new));
        match ui.act().await {
            Act::Wrote(id) => {
                let of = COLORS.iter().find(|(color, ..)| *color == id).map(|(.., of)| of);
                let typed = ui.typed(&id);
                let digits = typed.trim_start_matches('#');
                // What is no colour yet changes nothing.
                if let Some(of) = of
                    && digits.len() == 6
                    && let Some(color) = Color::parse(digits)
                {
                    *of(&mut theme) = color;
                }
            }
            Act::Chose(_, brightness) => theme.dark = brightness == DARK,
            Act::Pressed(id) if id == "cancel" => return,
            Act::Pressed(_) if ui.filled(&[NAME]) => {
                theme.name = ui.typed(NAME);
                if is_new || is_built_in(&theme.id) {
                    theme.id = uuid::Uuid::new_v4().to_string();
                }
                theme.built_in = false;
                let made = theme.clone();
                let saved = app.blocking(move |app| {
                    let themes = &app.core().shared.themes;
                    let id = made.id.clone();
                    themes.save(made).and_then(|()| themes.select(&id))
                });
                if app.report(saved.await).is_some() {
                    return;
                }
            }
            _ => {}
        }
    }
}

fn page(theme: &mut Theme, is_new: bool) -> Page {
    let segment = |id: &str, icon, label: &str| Segment {
        id: id.into(),
        icon,
        label: label.into(),
    };
    // First, so that a colour is seen changing where it is used.
    let sample = Row::Theme {
        paint: Paint::from(&*theme),
    };
    let name = Row::Field {
        field: Field {
            value: theme.name.clone(),
            ..Field::new(NAME, "Name", FieldKind::Plain)
        },
    };
    let brightness = Row::Segments {
        id: BRIGHTNESS.into(),
        label: "Brightness".into(),
        options: vec![segment(LIGHT, Icon::Light, "Light"), segment(DARK, Icon::Dark, "Dark")],
        chosen: if theme.dark { DARK } else { LIGHT }.into(),
        enabled: true,
    };
    let colors = COLORS.map(|(id, label, of)| {
        let color = *of(theme);
        Row::Color {
            color: color.to_argb(),
            field: Field {
                value: color.to_string().trim_start_matches('#').to_owned(),
                ..Field::new(id, label, FieldKind::Capitals)
            },
        }
    });
    Page::card(if is_new { "New theme" } else { "Edit theme" })
        .section(Section::of([sample, name, brightness]))
        .section(Section::of(colors).headed("Colors"))
        .action(Button::main("save", "Save"))
        .action(Button::cancel())
}

#[cfg(test)]
mod tests {
    use raindrop_core::look::{Surfaces, shipped};

    use super::*;

    #[test]
    fn every_colour_is_one_of_its_own() {
        let mut theme = shipped(true);
        for (at, (.., of)) in (0..).zip(COLORS) {
            *of(&mut theme) = Color::rgb(at);
        }
        let Surfaces {
            rail,
            sidebar,
            chat,
            raised,
            online,
            attention,
        } = theme.surfaces;
        let all = [theme.accent, rail, sidebar, chat, raised, online, attention];
        assert_eq!(all, std::array::from_fn(|at| Color::rgb(at as u32)));
    }
}
