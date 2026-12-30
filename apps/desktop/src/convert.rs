//! From what the core describes to Slint's own types.

use raindrop_app::{
    Button, ButtonStyle, Choice, Field, FieldKind as CoreFieldKind, Icon, Link, Look, Mark, MenuItem, Page, Paint, Qr,
    RailServer, Row, Tone as CoreTone,
};
use slint::{Color, ComponentHandle, Image, ModelRc, Rgba8Pixel, SharedPixelBuffer, SharedString, VecModel};

use crate::{
    ButtonData, ButtonLook, Colors, FieldKind, MainWindow, MenuData, PageLook, RailData, RowData, RowKind, Symbol, Tone,
};

pub fn list<T: Clone + 'static>(items: impl IntoIterator<Item = T>) -> ModelRc<T> {
    ModelRc::new(VecModel::from_iter(items))
}

fn text(text: Option<String>) -> SharedString {
    text.unwrap_or_default().into()
}

impl From<Icon> for Symbol {
    fn from(icon: Icon) -> Self {
        match icon {
            Icon::Add => Self::Add,
            Icon::Back => Self::Back,
            Icon::Camera => Self::Camera,
            Icon::Copy => Self::Copy,
            Icon::Devices => Self::Devices,
            Icon::Layout => Self::Layout,
            Icon::Leave => Self::Leave,
            Icon::MarkRead => Self::MarkRead,
            Icon::Mute => Self::Mute,
            Icon::Palette => Self::Palette,
            Icon::Remove => Self::Remove,
            Icon::Save => Self::Save,
            Icon::Scan => Self::Scan,
            Icon::Server => Self::Server,
            Icon::Settings => Self::Settings,
            Icon::Speech => Self::Speech,
            Icon::Unmute => Self::Unmute,
            Icon::Voice => Self::Voice,
        }
    }
}

fn symbol(icon: Option<Icon>) -> Symbol {
    icon.map_or(Symbol::None, Symbol::from)
}

impl From<Button> for ButtonData {
    fn from(button: Button) -> Self {
        Self {
            id: button.id.into(),
            label: button.label.into(),
            symbol: symbol(button.icon),
            look: match button.style {
                ButtonStyle::Main => ButtonLook::Main,
                ButtonStyle::Outlined => ButtonLook::Outlined,
                ButtonStyle::Quiet => ButtonLook::Quiet,
                ButtonStyle::Danger => ButtonLook::Danger,
                ButtonStyle::QuietDanger => ButtonLook::QuietDanger,
            },
            enabled: button.enabled,
        }
    }
}

impl From<MenuItem> for MenuData {
    fn from(item: MenuItem) -> Self {
        Self {
            id: item.id.into(),
            label: item.label.into(),
            symbol: item.icon.into(),
            enabled: item.enabled,
            apart: item.apart,
        }
    }
}

impl From<RailServer> for RailData {
    fn from(server: RailServer) -> Self {
        Self {
            id: server.id.into(),
            name: server.name.into(),
            initial: server.initial.into(),
            selected: server.selected,
        }
    }
}

impl From<Look> for PageLook {
    fn from(look: Look) -> Self {
        match look {
            Look::Cover => Self::Cover,
            Look::Card => Self::Card,
            Look::Pane => Self::Pane,
            Look::Settings => Self::Settings,
            Look::Dialog | Look::Question => Self::Dialog,
        }
    }
}

impl From<Field> for RowData {
    fn from(field: Field) -> Self {
        Self {
            kind: RowKind::Field,
            id: field.id.into(),
            text: field.label.into(),
            is_wrong: field.problem.is_some(),
            detail: text(field.problem.or(field.detail)),
            field_kind: match field.kind {
                CoreFieldKind::Plain => FieldKind::Plain,
                CoreFieldKind::Exact | CoreFieldKind::Capitals | CoreFieldKind::Address => FieldKind::Exact,
                CoreFieldKind::Number => FieldKind::Number,
                CoreFieldKind::Secret => FieldKind::Secret,
                CoreFieldKind::Lines => FieldKind::Lines,
            },
            value: field.value.into(),
            version: field.version.cast_signed(),
            example: text(field.example),
            ..Self::default()
        }
    }
}

impl From<Link> for RowData {
    fn from(link: Link) -> Self {
        Self {
            kind: RowKind::Link,
            id: link.id.into(),
            text: link.label.into(),
            detail: text(link.detail),
            symbol: symbol(link.icon),
            enabled: link.enabled,
            opens: link.opens,
            menu: list(link.menu.into_iter().map(MenuData::from)),
            ..Self::default()
        }
    }
}

impl From<Row> for RowData {
    fn from(row: Row) -> Self {
        let plain = |kind, text: String| Self {
            kind,
            text: text.into(),
            ..Self::default()
        };
        match row {
            Row::Mark { mark } => plain(
                match mark {
                    Mark::FallingDrop => RowKind::FallingDrop,
                    Mark::Drop => RowKind::Drop,
                },
                String::new(),
            ),
            Row::Heading { text } => plain(RowKind::Heading, text),
            Row::Text { text, tone } => Self {
                tone: match tone {
                    CoreTone::Normal => Tone::Normal,
                    CoreTone::Muted => Tone::Muted,
                    CoreTone::Error => Tone::Error,
                },
                ..plain(RowKind::Text, text)
            },
            Row::Field { field } => field.into(),
            Row::Switch { id, label, detail, on } => Self {
                id: id.into(),
                detail: text(detail),
                on,
                ..plain(RowKind::Switch, label)
            },
            Row::Choice {
                id,
                label,
                detail,
                options,
                chosen,
            } => Self {
                id: id.into(),
                detail: text(detail),
                chosen: place_of(&options, &chosen),
                options: list(options.into_iter().map(|option| option.label.into())),
                ..plain(RowKind::Choice, label)
            },
            Row::Link { link } => link.into(),
            Row::Buttons { buttons } => Self {
                buttons: list(buttons.into_iter().map(ButtonData::from)),
                ..plain(RowKind::Buttons, String::new())
            },
            Row::Words { words } => Self {
                words: list(words.into_iter().map(SharedString::from)),
                ..plain(RowKind::Words, String::new())
            },
            Row::Code { text, qr } => Self {
                picture: qr.as_ref().map(picture).unwrap_or_default(),
                ..plain(RowKind::Code, text)
            },
            Row::Waiting { label } => plain(RowKind::Waiting, label.unwrap_or_default()),
        }
    }
}

fn place_of(options: &[Choice], chosen: &str) -> i32 {
    let place = options.iter().position(|option| option.id == chosen);
    place.and_then(|place| place.try_into().ok()).unwrap_or(-1)
}

/// The id of the option at `place` of a choice, which is all that Slint knows it by.
pub fn option(page: &Page, choice: &str, place: usize) -> Option<String> {
    rows(page).into_iter().find_map(|row| match row {
        Row::Choice { id, options, .. } if id == choice => options.into_iter().nth(place).map(|option| option.id),
        _ => None,
    })
}

/// A pixel for each square, which the UI enlarges.
fn picture(qr: &Qr) -> Image {
    let mut pixels = SharedPixelBuffer::<Rgba8Pixel>::new(qr.size, qr.size);
    for (pixel, dark) in pixels.make_mut_slice().iter_mut().zip(&qr.dark) {
        let shade = if *dark { 0 } else { 255 };
        *pixel = Rgba8Pixel::new(shade, shade, shade, 255);
    }
    Image::from_rgba8(pixels)
}

/// The rows of every section, one after another.
pub fn rows(page: &Page) -> Vec<Row> {
    let of_section = |section: &raindrop_app::Section| {
        let heading = section.heading.clone().map(|text| Row::Heading { text });
        heading.into_iter().chain(section.rows.clone()).collect::<Vec<_>>()
    };
    page.sections.iter().flat_map(of_section).collect()
}

pub fn paint(window: &MainWindow, paint: &Paint) {
    let colors = window.global::<Colors<'_>>();
    let color = Color::from_argb_encoded;
    colors.set_dark(paint.dark);
    colors.set_lamp(color(paint.lamp));
    colors.set_rail(color(paint.rail));
    colors.set_sidebar(color(paint.sidebar));
    colors.set_chat(color(paint.chat));
    colors.set_raised(color(paint.raised));
    colors.set_online(color(paint.online));
    colors.set_ink(color(paint.ink));
    colors.set_muted(color(paint.muted));
    colors.set_accent(color(paint.accent));
    colors.set_on_accent(color(paint.on_accent));
    colors.set_tint(color(paint.tint));
    colors.set_on_tint(color(paint.on_tint));
    colors.set_error(color(paint.error));
    colors.set_on_error(color(paint.on_error));
    colors.set_field(color(paint.field));
    colors.set_outline(color(paint.outline));
    colors.set_hairline(color(paint.hairline));
    colors.set_on_ink(color(paint.on_ink));
}
