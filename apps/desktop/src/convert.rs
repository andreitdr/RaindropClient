//! From what the core describes to Slint's own types.

use raindrop_app::{
    Avatar, Button, ButtonStyle, Choice, Field, FieldKind as CoreFieldKind, Icon, Link, Look, Mark, MenuItem, Nav,
    Page, Paint, Preview, Qr, RailServer, Row, ThemeCard, Tone as CoreTone,
};
use slint::{Color, ComponentHandle, Image, ModelRc, Rgba8Pixel, SharedPixelBuffer, SharedString, VecModel};

use crate::{
    AvatarData, ButtonData, ButtonLook, ChoiceData, Colors, FieldKind, MainWindow, MenuData, NavData, NavKind,
    PageLook, PaintData, PaneKind, PreviewState, RailData, RowData, RowKind, SegmentData, SourceData, Symbol,
    ThemeData, Tone,
    chat::{file, styled},
};

pub fn list<T: Clone + 'static>(items: impl IntoIterator<Item = T>) -> ModelRc<T> {
    ModelRc::new(VecModel::from_iter(items))
}

pub fn pane_kind(kind: raindrop_app::PaneKind) -> PaneKind {
    match kind {
        raindrop_app::PaneKind::Servers => PaneKind::Servers,
        raindrop_app::PaneKind::Channels => PaneKind::Channels,
        raindrop_app::PaneKind::Content => PaneKind::Content,
        raindrop_app::PaneKind::Members => PaneKind::Members,
    }
}

pub fn text(text: Option<String>) -> SharedString {
    text.unwrap_or_default().into()
}

impl From<Icon> for Symbol {
    fn from(icon: Icon) -> Self {
        match icon {
            Icon::Account => Self::Account,
            Icon::Add => Self::Add,
            Icon::AddMember => Self::AddMember,
            Icon::Archive => Self::Archive,
            Icon::Attach => Self::Attach,
            Icon::Back => Self::Back,
            Icon::Block => Self::Block,
            Icon::Blur => Self::Blur,
            Icon::Call => Self::Call,
            Icon::Camera => Self::Camera,
            Icon::Channel => Self::Channel,
            Icon::Check => Self::Check,
            Icon::Close => Self::Close,
            Icon::Cloud => Self::Cloud,
            Icon::Code => Self::Code,
            Icon::Computer => Self::Computer,
            Icon::Copy => Self::Copy,
            Icon::Dark => Self::Dark,
            Icon::DataSaver => Self::DataSaver,
            Icon::Delete => Self::Delete,
            Icon::Devices => Self::Devices,
            Icon::Direct => Self::Direct,
            Icon::Document => Self::Document,
            Icon::Done => Self::Done,
            Icon::Down => Self::Down,
            Icon::Earpiece => Self::Earpiece,
            Icon::Edit => Self::Edit,
            Icon::Error => Self::Error,
            Icon::File => Self::File,
            Icon::Flag => Self::Flag,
            Icon::Fold => Self::Fold,
            Icon::Folder => Self::Folder,
            Icon::FullView => Self::FullView,
            Icon::HangUp => Self::HangUp,
            Icon::Headset => Self::Headset,
            Icon::HeadsetOff => Self::HeadsetOff,
            Icon::Hidden => Self::Hidden,
            Icon::Image => Self::Image,
            Icon::Info => Self::Info,
            Icon::Key => Self::Key,
            Icon::KeyOff => Self::KeyOff,
            Icon::Layout => Self::Layout,
            Icon::Leave => Self::Leave,
            Icon::Light => Self::Light,
            Icon::Lock => Self::Lock,
            Icon::LockWaiting => Self::LockWaiting,
            Icon::LostDevice => Self::LostDevice,
            Icon::MarkRead => Self::MarkRead,
            Icon::Members => Self::Members,
            Icon::Movie => Self::Movie,
            Icon::Mute => Self::Mute,
            Icon::NewFolder => Self::NewFolder,
            Icon::Newest => Self::Newest,
            Icon::Owner => Self::Owner,
            Icon::Pair => Self::Pair,
            Icon::Palette => Self::Palette,
            Icon::Pause => Self::Pause,
            Icon::Pdf => Self::Pdf,
            Icon::Phone => Self::Phone,
            Icon::Pin => Self::Pin,
            Icon::Pinned => Self::Pinned,
            Icon::Play => Self::Play,
            Icon::Quality => Self::Quality,
            Icon::React => Self::React,
            Icon::Remove => Self::Remove,
            Icon::Renew => Self::Renew,
            Icon::Reply => Self::Reply,
            Icon::Save => Self::Save,
            Icon::Scan => Self::Scan,
            Icon::Search => Self::Search,
            Icon::Send => Self::Send,
            Icon::Server => Self::Server,
            Icon::Settings => Self::Settings,
            Icon::ShareScreen => Self::ShareScreen,
            Icon::Shield => Self::Shield,
            Icon::Shown => Self::Shown,
            Icon::Silenced => Self::Silenced,
            Icon::Slides => Self::Slides,
            Icon::Sound => Self::Sound,
            Icon::SoundOff => Self::SoundOff,
            Icon::Speaker => Self::Speaker,
            Icon::Speech => Self::Speech,
            Icon::StopSharing => Self::StopSharing,
            Icon::Table => Self::Table,
            Icon::Timer => Self::Timer,
            Icon::Topic => Self::Topic,
            Icon::Tune => Self::Tune,
            Icon::Unfold => Self::Unfold,
            Icon::Unknown => Self::Unknown,
            Icon::Unlocked => Self::Unlocked,
            Icon::Unmute => Self::Unmute,
            Icon::Untrusted => Self::Untrusted,
            Icon::Up => Self::Up,
            Icon::Video => Self::Video,
            Icon::VideoOff => Self::VideoOff,
            Icon::Voice => Self::Voice,
            Icon::VoiceOff => Self::VoiceOff,
            Icon::Warning => Self::Warning,
            Icon::Window => Self::Window,
        }
    }
}

pub fn symbol(icon: Option<Icon>) -> Symbol {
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
            // The systems' own menus have one line for each entry.
            label: match item.detail {
                Some(detail) => format!("{} ({detail})", item.label).into(),
                None => item.label.into(),
            },
            symbol: item.icon.into(),
            enabled: item.enabled,
            apart: item.apart,
            chosen: item.chosen,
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
            unread: server.unread,
            muted: server.muted,
            menu: list(server.menu.into_iter().map(MenuData::from)),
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
            Look::Panel => Self::Panel,
            Look::Picker => Self::Picker,
            Look::Layout => Self::Layout,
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
                CoreFieldKind::Search => FieldKind::Search,
                CoreFieldKind::Lines => FieldKind::Lines,
                CoreFieldKind::Paragraph => FieldKind::Paragraph,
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
            danger: link.danger,
            menu: list(link.menu.into_iter().map(MenuData::from)),
            buttons: list(link.button.map(ButtonData::from)),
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
            Row::Switch {
                id,
                label,
                detail,
                on,
                enabled,
            } => Self {
                id: id.into(),
                detail: text(detail),
                on,
                enabled,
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
                options: list(options.into_iter().map(|option| ChoiceData {
                    label: option.label.into(),
                    enabled: option.enabled,
                })),
                ..plain(RowKind::Choice, label)
            },
            Row::Segments {
                id,
                label,
                options,
                chosen,
                enabled,
            } => Self {
                id: id.into(),
                chosen: options
                    .iter()
                    .position(|option| option.id == chosen)
                    .and_then(|place| place.try_into().ok())
                    .unwrap_or(-1),
                segments: list(options.into_iter().map(|option| SegmentData {
                    symbol: option.icon.into(),
                    label: option.label.into(),
                })),
                enabled,
                ..plain(RowKind::Segments, label)
            },
            Row::Slider { slider } => Self {
                id: slider.id.into(),
                symbol: symbol(slider.icon),
                level: slider.value as f32,
                most: slider.most as f32,
                step: slider.step as f32,
                value: slider.shown.into(),
                ..plain(RowKind::Slider, slider.label)
            },
            Row::Preview { view } => match view {
                Preview::Waiting => plain(RowKind::Preview, String::new()),
                Preview::Failed { text, detail } => Self {
                    preview: PreviewState::Failed,
                    detail: detail.into(),
                    ..plain(RowKind::Preview, text)
                },
                Preview::Live { feed, is_mirrored } => Self {
                    preview: PreviewState::Live,
                    feed: feed.to_string().into(),
                    is_mirrored,
                    ..plain(RowKind::Preview, String::new())
                },
            },
            Row::Sources { sources } => Self {
                sources: list(sources.into_iter().map(|source| SourceData {
                    id: source.id.into(),
                    name: source.name.into(),
                    symbol: source.icon.into(),
                    picture: source.picture.as_deref().map(small).unwrap_or_default(),
                    chosen: source.chosen,
                })),
                ..plain(RowKind::Sources, String::new())
            },
            Row::Link { link } => link.into(),
            Row::Person { avatar, name, about } => Self {
                avatar: avatar.into(),
                detail: text(about),
                ..plain(RowKind::Person, name)
            },
            Row::Picture { avatar } => Self {
                avatar: avatar.into(),
                ..plain(RowKind::Picture, String::new())
            },
            Row::Files { files, .. } => Self {
                files: list(files.into_iter().map(file)),
                ..plain(RowKind::Files, String::new())
            },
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
            Row::Number {
                label,
                digits,
                detail,
                strong,
            } => Self {
                value: in_groups(&digits).into(),
                detail: detail.into(),
                on: strong,
                ..plain(RowKind::Number, label)
            },
            Row::Found { found } => Self {
                id: found.id.into(),
                detail: found.place.into(),
                value: found
                    .text
                    .iter()
                    .map(|span| span.text.as_str())
                    .collect::<String>()
                    .into(),
                // Nobody is mentioned in what was found.
                styled: styled(&found.text, Default::default()),
                buttons: list(found.button.map(ButtonData::from)),
                ..plain(RowKind::Found, found.author)
            },
            Row::Notice { notice } => Self {
                symbol: notice.icon.into(),
                buttons: list([notice.button.into()]),
                ..plain(RowKind::Notice, notice.text)
            },
            Row::Themes { themes, button } => Self {
                buttons: list([ButtonData::from(button)]),
                themes: list(themes.into_iter().map(ThemeData::from)),
                ..plain(RowKind::Themes, String::new())
            },
            Row::Theme { paint } => Self {
                paints: list([PaintData::from(&paint)]),
                ..plain(RowKind::Theme, String::new())
            },
            Row::Color { color, field } => Self {
                kind: RowKind::Color,
                tint: Color::from_argb_encoded(color),
                ..field.into()
            },
            // The page has it.
            Row::Layout { .. } => plain(RowKind::Text, String::new()),
            // It has none here, as a core on these systems does not scan.
            Row::Scanner { without, .. } => plain(RowKind::Text, without),
            Row::Waiting { label } => plain(RowKind::Waiting, label.unwrap_or_default()),
            Row::Progress { label, part } => Self {
                // Below nothing while nobody knows.
                part: part.map_or(-1., |part| part as f32),
                ..plain(RowKind::Progress, label)
            },
        }
    }
}

impl From<ThemeCard> for ThemeData {
    fn from(theme: ThemeCard) -> Self {
        Self {
            id: theme.id.into(),
            name: theme.name.into(),
            detail: text(theme.detail),
            paints: list(theme.paints.iter().map(PaintData::from)),
            chosen: theme.chosen,
            buttons: list(theme.buttons.into_iter().map(ButtonData::from)),
        }
    }
}

impl From<&Paint> for PaintData {
    fn from(paint: &Paint) -> Self {
        let color = Color::from_argb_encoded;
        Self {
            rail: color(paint.rail),
            sidebar: color(paint.sidebar),
            chat: color(paint.chat),
            raised: color(paint.raised),
            online: color(paint.online),
            lamp: color(paint.lamp),
            ink: color(paint.ink),
            muted: color(paint.muted),
            accent: color(paint.accent),
        }
    }
}

/// The list beside settings, one line after another.
pub fn nav(nav: Nav) -> Vec<NavData> {
    let mut lines = Vec::new();
    for group in nav.groups {
        let said = |kind, label: String| NavData {
            kind,
            label: label.into(),
            ..NavData::default()
        };
        lines.push(said(NavKind::Heading, group.heading));
        if group.entries.is_empty() {
            lines.extend(group.nothing.map(|nothing| said(NavKind::Nothing, nothing)));
        }
        lines.extend(group.entries.into_iter().map(|entry| NavData {
            kind: NavKind::Entry,
            id: entry.id.into(),
            label: entry.label.into(),
            symbol: entry.icon.into(),
            chosen: entry.chosen,
        }));
    }
    lines
}

/// Four groups of five digits to a line.
fn in_groups(digits: &str) -> String {
    let digits: Vec<_> = digits.chars().collect();
    let groups: Vec<String> = digits.chunks(5).map(|group| group.iter().collect()).collect();
    let lines: Vec<_> = groups.chunks(4).map(|line| line.join(" ")).collect();
    lines.join("\n")
}

impl From<Avatar> for AvatarData {
    fn from(avatar: Avatar) -> Self {
        Self {
            initial: avatar.initial.into(),
            tone: Color::from_argb_encoded(avatar.tone),
            picture: text(avatar.picture),
        }
    }
}

fn place_of(options: &[Choice], chosen: &str) -> i32 {
    let place = options.iter().position(|option| option.id == chosen);
    place.and_then(|place| place.try_into().ok()).unwrap_or(-1)
}

/// The id of the option at `place` of a choice, which is all that Slint knows it by.
pub fn option(page: &Page, choice: &str, place: usize) -> Option<String> {
    let mut rows = page.sections.iter().flat_map(|section| &section.rows);
    rows.find_map(|row| match row {
        Row::Choice { id, options, .. } if id == choice => options.get(place).map(|option| option.id.clone()),
        Row::Segments { id, options, .. } if id == choice => options.get(place).map(|option| option.id.clone()),
        _ => None,
    })
}

/// How a screen or a window looks right now.
fn small(encoded: &[u8]) -> Image {
    let Ok(picture) = image::load_from_memory(encoded) else {
        return Image::default();
    };
    let picture = picture.into_rgba8();
    let pixels = SharedPixelBuffer::<Rgba8Pixel>::clone_from_slice(picture.as_raw(), picture.width(), picture.height());
    Image::from_rgba8(pixels)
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

/// One of a page's rows, which Slint has one after another whatever their section.
#[derive(Clone, PartialEq)]
pub enum Line {
    Heading(String),
    Row {
        row: Row,
        starts: bool,
        ends: bool,
        apart: bool,
    },
}

pub fn lines(page: &Page) -> Vec<Line> {
    let mut lines = Vec::new();
    for section in &page.sections {
        lines.extend(section.heading.clone().map(Line::Heading));
        let last = section.rows.len().saturating_sub(1);
        lines.extend(section.rows.iter().enumerate().map(|(place, row)| Line::Row {
            row: row.clone(),
            starts: place == 0,
            ends: place == last,
            apart: place == 0 && section.heading.is_none(),
        }));
    }
    lines
}

impl From<Line> for RowData {
    fn from(line: Line) -> Self {
        match line {
            Line::Heading(text) => Self {
                kind: RowKind::Section,
                text: text.into(),
                apart: true,
                ..Self::default()
            },
            Line::Row {
                row,
                starts,
                ends,
                apart,
            } => Self {
                starts,
                ends,
                apart,
                ..row.into()
            },
        }
    }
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
    colors.set_attention(color(paint.attention));
    colors.set_attention_tint(color(paint.attention_tint));
    colors.set_error_tint(color(paint.error_tint));
    colors.set_between(color(paint.between));
}
