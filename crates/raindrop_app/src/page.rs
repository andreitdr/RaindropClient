//! What a screen shows, in words that all three UIs draw with their own controls. A UI adds no text and no rule of its
//! own, so a screen is written and tested once.
//!
//! Some have another name in Swift and Kotlin, where a button already means the one that is drawn.

use std::sync::Arc;

use raindrop_core::voice::members::MAXIMUM_VOLUME;

use crate::{
    paint::{Avatar, Paint},
    qr::Qr,
    screens::{LayoutDraft, LayoutRules},
    shelf::{FileRow, FileShelf},
};

/// One screen, or one dialog.
#[derive(Clone, Debug, Default, PartialEq, uniffi::Record)]
pub struct Page {
    pub look: Look,
    /// Of the bar above a page, or of a dialog. A cover has none.
    pub title: String,
    /// What is beside it, where the window has room.
    pub nav: Option<Nav>,
    pub sections: Vec<Section>,
    /// What went wrong, just above the buttons.
    pub error: Option<String>,
    /// The return key presses the one that is [`Main`](ButtonStyle::Main).
    pub actions: Vec<Button>,
    /// Only its own buttons lead away from it.
    pub stays: bool,
    /// The button that going back presses, on one that stays.
    pub back: Option<String>,
    /// Something is under way: nothing can be changed or pressed.
    pub busy: bool,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, uniffi::Enum)]
pub enum Look {
    /// The whole window, with nothing around it: there is nowhere else to go.
    Cover,
    /// A few things to fill in, in the middle of a page with a way back.
    #[default]
    Card,
    /// Like that, but in the place of the conversation, with no bar of its own.
    Pane,
    /// Sections to scroll through, each a card of its own under its heading.
    Settings,
    /// Over what is there. The buttons are at its foot.
    Dialog,
    /// Like that, but only a few words and buttons, any of which ends it. Systems have their own way to ask.
    Question,
    /// A dialog with room for pictures beside each other.
    Picker,
    /// A long list, with what there is to write or choose above it staying in place: the whole of a narrow window, and
    /// a tall dialog in a wide one. It has a button to close it.
    Panel,
    /// The layout editor, over the whole window: its buttons are in the bar above it.
    Layout,
}

/// The list of pages that this one is chosen from.
#[derive(Clone, Debug, PartialEq, uniffi::Record)]
#[uniffi(name = "PageNav")]
pub struct Nav {
    /// Of the chosen one.
    pub heading: String,
    pub groups: Vec<NavGroup>,
}

#[derive(Clone, Debug, PartialEq, uniffi::Record)]
#[uniffi(name = "PageNavGroup")]
pub struct NavGroup {
    pub heading: String,
    pub entries: Vec<NavEntry>,
    /// What it says without any.
    pub nothing: Option<String>,
}

/// Pressed like a button.
#[derive(Clone, Debug, PartialEq, uniffi::Record)]
#[uniffi(name = "PageNavEntry")]
pub struct NavEntry {
    pub id: String,
    pub icon: Icon,
    pub label: String,
    pub chosen: bool,
}

/// Rows that belong together.
#[derive(Clone, Debug, Default, PartialEq, uniffi::Record)]
#[uniffi(name = "PageSection")]
pub struct Section {
    pub heading: Option<String>,
    pub rows: Vec<Row>,
}

#[derive(Clone, Debug, PartialEq, uniffi::Enum)]
#[uniffi(name = "PageRow")]
pub enum Row {
    Mark {
        mark: Mark,
    },
    /// What this is about, larger than the rest.
    Heading {
        text: String,
    },
    Text {
        text: String,
        tone: Tone,
    },
    Field {
        field: Field,
    },
    Switch {
        id: String,
        label: String,
        detail: Option<String>,
        on: bool,
        /// Otherwise it only says how it is.
        enabled: bool,
    },
    /// One of a few.
    Choice {
        id: String,
        label: String,
        detail: Option<String>,
        options: Vec<Choice>,
        chosen: String,
    },
    /// Like that, all of them in sight beside each other.
    Segments {
        id: String,
        /// What it is that is chosen, for those who hear the page.
        label: String,
        options: Vec<Segment>,
        chosen: String,
        enabled: bool,
    },
    /// Anything between nothing and the most.
    Slider {
        slider: Slider,
    },
    /// Leads somewhere, or stands for something with a menu.
    Link {
        link: Link,
    },
    /// What the person's camera sees, as wide as there is room, with sides like 16 to 9.
    Preview {
        view: Preview,
    },
    /// Screens or windows to choose one of, as many beside each other as there is room for. Pressed like buttons.
    Sources {
        sources: Vec<Source>,
    },
    /// Who this is about.
    Person {
        avatar: Avatar,
        name: String,
        /// What they say about themselves.
        about: Option<String>,
    },
    /// The person's own picture, large and in the middle.
    Picture {
        avatar: Avatar,
    },
    /// As they are in a conversation.
    Files {
        files: Vec<FileRow>,
        shelf: Arc<FileShelf>,
    },
    /// Side by side, as far as there is room.
    Buttons {
        buttons: Vec<Button>,
    },
    /// Numbered, in columns, and made to be selected.
    Words {
        words: Vec<String>,
    },
    /// Digits to compare with somebody else's, in lines of four groups. What says nothing takes no room.
    Number {
        label: String,
        digits: String,
        detail: String,
        /// The one that matters more.
        strong: bool,
    },
    /// A message found somewhere else, to go to. Pressed like a button.
    Found {
        found: Found,
    },
    /// To be scanned or copied by another device.
    Code {
        text: String,
        qr: Option<Qr>,
    },
    /// What the camera sees. What each code in it says is written as if it were a field's, once.
    Scanner {
        id: String,
        /// What to say when there is no camera, or when the person does not let the app use it.
        without: String,
    },
    Waiting {
        label: Option<String>,
    },
    /// How far something has got.
    Progress {
        /// What it is that gets there, for those who hear the page.
        label: String,
        /// From 0 to 1. `None` while nobody knows.
        part: Option<f64>,
    },
    /// Something the person should do, on the tint of what wants them.
    Notice {
        notice: Notice,
    },
    /// As many beside each other as there is room for. Not in a card, as each is one.
    Themes {
        themes: Vec<ThemeCard>,
        /// Below them, at the end.
        button: Button,
    },
    /// A picture of the main view in these colours, as wide as there is room.
    Theme {
        paint: Paint,
    },
    /// A colour, and the field for its six digits. Like those of [`Paint`].
    Color {
        color: u32,
        field: Field,
    },
    /// Only on a page of that look.
    Layout {
        draft: LayoutDraft,
        rules: Arc<LayoutRules>,
    },
}

#[derive(Clone, Debug, PartialEq, uniffi::Record)]
#[uniffi(name = "PageNotice")]
pub struct Notice {
    pub icon: Icon,
    pub text: String,
    pub button: Button,
}

#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct Found {
    pub id: String,
    /// Who wrote it.
    pub author: String,
    /// Where and when.
    pub place: String,
    /// At most three lines of it.
    pub text: Vec<Span>,
    /// At its end.
    pub button: Option<Button>,
}

/// Words within a text that are drawn in one way.
#[derive(Clone, Debug, PartialEq, uniffi::Record)]
#[uniffi(name = "TextSpan")]
pub struct Span {
    pub text: String,
    pub look: SpanLook,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
#[uniffi(name = "TextSpanLook")]
pub enum SpanLook {
    Plain,
    /// What was searched for.
    Bold,
    /// The name of another member.
    Mention,
    /// The person's own.
    MentionOfYou,
}

/// A theme to choose, with a small picture of the main view in it. Pressed like a button.
#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct ThemeCard {
    pub id: String,
    pub name: String,
    pub detail: Option<String>,
    /// Two when it is one or the other: the second is drawn on the right, past a slanted line.
    pub paints: Vec<Paint>,
    pub chosen: bool,
    /// Without words, beside its name.
    pub buttons: Vec<Button>,
}

/// The app's own drawings.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum Mark {
    /// A drop that falls into the page.
    FallingDrop,
    Drop,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum Tone {
    Normal,
    Muted,
    Error,
}

/// Something to type into. The UI keeps what is typed and says so on every change. It starts over with `value` when
/// `version` is another than before.
#[derive(Clone, Debug, PartialEq, uniffi::Record)]
#[uniffi(name = "PageField")]
pub struct Field {
    pub id: String,
    pub version: u32,
    pub label: String,
    pub value: String,
    /// Shown while it is empty.
    pub example: Option<String>,
    pub detail: Option<String>,
    /// What is wrong with it, in place of `detail`.
    pub problem: Option<String>,
    pub kind: FieldKind,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum FieldKind {
    /// Ordinary writing.
    Plain,
    /// A name or a code, which nothing may correct.
    Exact,
    /// Like that, in capitals.
    Capitals,
    Address,
    Number,
    Secret,
    /// Words to look for. It has no label but its example, and stays above what is found.
    Search,
    /// Several lines that nothing may correct.
    Lines,
    /// Ordinary writing that may take a few lines.
    Paragraph,
}

#[derive(Clone, Debug, PartialEq, uniffi::Record)]
#[uniffi(name = "PageChoice")]
pub struct Choice {
    pub id: String,
    pub label: String,
    /// Otherwise it is only there to be seen.
    pub enabled: bool,
}

#[derive(Clone, Debug, PartialEq, uniffi::Record)]
#[uniffi(name = "PageSegment")]
pub struct Segment {
    pub id: String,
    pub icon: Icon,
    pub label: String,
}

#[derive(Clone, Debug, PartialEq, uniffi::Record)]
#[uniffi(name = "PageSlider")]
pub struct Slider {
    pub id: String,
    pub icon: Option<Icon>,
    pub label: String,
    pub value: f64,
    /// It begins at 0.
    pub most: f64,
    /// It only stops at multiples of this.
    pub step: f64,
    /// The value in words, for where it stands now.
    pub shown: String,
}

#[derive(Clone, Debug, PartialEq, uniffi::Enum)]
#[uniffi(name = "PagePreview")]
pub enum Preview {
    Waiting,
    Failed {
        text: String,
        /// In the system's words.
        detail: String,
    },
    Live {
        /// For [`App::draw_feed`](crate::App::draw_feed).
        feed: u64,
        is_mirrored: bool,
    },
}

/// A screen or a window that could be shared.
#[derive(Clone, Debug, PartialEq, uniffi::Record)]
#[uniffi(name = "PageSource")]
pub struct Source {
    pub id: String,
    pub name: String,
    /// In the place of its picture, while there is none.
    pub icon: Icon,
    /// A JPEG or a PNG.
    pub picture: Option<Vec<u8>>,
    pub chosen: bool,
}

#[derive(Clone, Debug, PartialEq, uniffi::Record)]
#[uniffi(name = "PageLink")]
pub struct Link {
    pub id: String,
    pub icon: Option<Icon>,
    pub label: String,
    pub detail: Option<String>,
    pub enabled: bool,
    pub danger: bool,
    /// Whether it leads somewhere. Otherwise it only says something.
    pub opens: bool,
    /// At its end.
    pub button: Option<Button>,
    pub menu: Vec<MenuItem>,
}

#[derive(Clone, Debug, PartialEq, uniffi::Record)]
#[uniffi(name = "PageButton")]
pub struct Button {
    pub id: String,
    pub icon: Option<Icon>,
    pub label: String,
    pub style: ButtonStyle,
    pub enabled: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
#[uniffi(name = "PageButtonStyle")]
pub enum ButtonStyle {
    /// What most people came for. It shows that the page is busy.
    Main,
    Outlined,
    Quiet,
    /// Cannot be taken back.
    Danger,
    QuietDanger,
}

/// One entry of a menu. The system draws it.
#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct MenuItem {
    pub id: String,
    pub icon: Icon,
    pub label: String,
    /// Smaller, below it.
    pub detail: Option<String>,
    pub enabled: bool,
    pub danger: bool,
    /// Whether a line is drawn above it.
    pub apart: bool,
    /// Whether it is the one of several that counts now.
    pub chosen: bool,
}

/// Each UI has its own drawing for every one.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
#[uniffi(name = "PageIcon")]
pub enum Icon {
    Account,
    Add,
    AddMember,
    Archive,
    Attach,
    Back,
    Block,
    Blur,
    Call,
    Camera,
    Channel,
    Check,
    Close,
    Cloud,
    Code,
    Computer,
    Copy,
    Dark,
    DataSaver,
    Delete,
    Devices,
    Direct,
    Document,
    Done,
    Down,
    Earpiece,
    Edit,
    Error,
    File,
    Flag,
    Fold,
    Folder,
    FullView,
    HangUp,
    Headset,
    HeadsetOff,
    Hidden,
    Image,
    Info,
    Key,
    KeyOff,
    Layout,
    Leave,
    Light,
    Lock,
    LockWaiting,
    LostDevice,
    MarkRead,
    Members,
    Movie,
    Mute,
    Newest,
    NewFolder,
    Owner,
    Pair,
    Palette,
    Pause,
    Pdf,
    Phone,
    Pin,
    Pinned,
    Play,
    Quality,
    React,
    Remove,
    Renew,
    Reply,
    Save,
    Scan,
    Search,
    Send,
    Server,
    Settings,
    ShareScreen,
    Shield,
    Shown,
    Silenced,
    Slides,
    Sound,
    SoundOff,
    Speaker,
    Speech,
    StopSharing,
    Table,
    Timer,
    Topic,
    Tune,
    Unfold,
    Unknown,
    Unlocked,
    Unmute,
    Untrusted,
    Up,
    Video,
    VideoOff,
    Voice,
    VoiceOff,
    Warning,
    Window,
}

impl Span {
    pub(crate) fn new(text: impl Into<String>, look: SpanLook) -> Self {
        Self {
            text: text.into(),
            look,
        }
    }
}

impl Page {
    fn new(look: Look, title: impl Into<String>) -> Self {
        Self {
            look,
            title: title.into(),
            ..Self::default()
        }
    }

    pub(crate) fn cover() -> Self {
        Self::new(Look::Cover, "")
    }

    pub(crate) fn card(title: impl Into<String>) -> Self {
        Self::new(Look::Card, title)
    }

    pub(crate) fn pane() -> Self {
        Self::new(Look::Pane, "")
    }

    pub(crate) fn settings(title: impl Into<String>, sections: Vec<Section>) -> Self {
        Self {
            sections,
            ..Self::new(Look::Settings, title)
        }
    }

    pub(crate) fn dialog(title: impl Into<String>) -> Self {
        Self::new(Look::Dialog, title)
    }

    pub(crate) fn picker(title: impl Into<String>) -> Self {
        Self::new(Look::Picker, title)
    }

    pub(crate) fn panel(title: impl Into<String>) -> Self {
        Self::new(Look::Panel, title)
    }

    pub(crate) fn question(title: impl Into<String>) -> Self {
        Self::new(Look::Question, title)
    }

    pub(crate) fn row(mut self, row: Row) -> Self {
        if self.sections.is_empty() {
            self.sections.push(Section::default());
        }
        if let Some(section) = self.sections.last_mut() {
            section.rows.push(row);
        }
        self
    }

    pub(crate) fn mark(self, mark: Mark) -> Self {
        self.row(Row::Mark { mark })
    }

    pub(crate) fn heading(self, text: impl Into<String>) -> Self {
        self.row(Row::Heading { text: text.into() })
    }

    pub(crate) fn text(self, text: impl Into<String>) -> Self {
        self.toned(text, Tone::Normal)
    }

    pub(crate) fn muted(self, text: impl Into<String>) -> Self {
        self.toned(text, Tone::Muted)
    }

    fn toned(self, text: impl Into<String>, tone: Tone) -> Self {
        let text = text.into();
        self.row(Row::Text { text, tone })
    }

    pub(crate) fn section(mut self, section: Section) -> Self {
        self.sections.push(section);
        self
    }

    pub(crate) fn field(self, field: Field) -> Self {
        self.row(Row::Field { field })
    }

    pub(crate) fn waiting(self, label: impl Into<String>) -> Self {
        let label = Some(label.into());
        self.row(Row::Waiting { label })
    }

    /// Changes the page only when `when` says so.
    pub(crate) fn when(self, when: bool, change: impl FnOnce(Self) -> Self) -> Self {
        if when { change(self) } else { self }
    }

    pub(crate) fn error(mut self, error: &Option<String>) -> Self {
        self.error.clone_from(error);
        self
    }

    pub(crate) fn stays(mut self) -> Self {
        self.stays = true;
        self
    }

    pub(crate) fn action(mut self, button: Button) -> Self {
        self.actions.push(button);
        self
    }
}

impl Section {
    pub(crate) fn of(rows: impl IntoIterator<Item = Row>) -> Self {
        Self {
            heading: None,
            rows: rows.into_iter().collect(),
        }
    }

    /// What went wrong, in a page of settings, which has no other place for it.
    pub(crate) fn error(error: &Option<String>) -> Option<Self> {
        let text = error.clone()?;
        let tone = Tone::Error;
        Some(Self::of([Row::Text { text, tone }]))
    }

    pub(crate) fn headed(mut self, heading: &str) -> Self {
        self.heading = Some(heading.into());
        self
    }
}

impl NavGroup {
    pub(crate) fn new(heading: &str, entries: impl IntoIterator<Item = NavEntry>) -> Self {
        Self {
            heading: heading.into(),
            entries: entries.into_iter().collect(),
            nothing: None,
        }
    }
}

impl Row {
    pub(crate) fn text(text: impl Into<String>) -> Self {
        Self::Text {
            text: text.into(),
            tone: Tone::Normal,
        }
    }

    pub(crate) fn muted(text: impl Into<String>) -> Self {
        Self::Text {
            text: text.into(),
            tone: Tone::Muted,
        }
    }
}

impl From<Link> for Row {
    fn from(link: Link) -> Self {
        Self::Link { link }
    }
}

impl Link {
    /// One that leads somewhere.
    pub(crate) fn to(id: &str, icon: Icon, label: impl Into<String>) -> Self {
        Self {
            id: id.into(),
            icon: Some(icon),
            label: label.into(),
            detail: None,
            enabled: true,
            danger: false,
            opens: true,
            button: None,
            menu: Vec::new(),
        }
    }

    /// One that only says something, beside its button or its menu.
    pub(crate) fn about(icon: Icon, label: impl Into<String>) -> Self {
        Self {
            opens: false,
            ..Self::to("", icon, label)
        }
    }

    pub(crate) fn detail(mut self, detail: impl Into<String>) -> Self {
        self.detail = Some(detail.into());
        self
    }

    pub(crate) fn button(mut self, button: Button) -> Self {
        self.button = Some(button);
        self
    }

    pub(crate) fn menu(mut self, menu: Vec<MenuItem>) -> Self {
        self.menu = menu;
        self
    }

    pub(crate) fn danger(mut self) -> Self {
        self.danger = true;
        self
    }
}

impl Field {
    pub(crate) fn new(id: &str, label: &str, kind: FieldKind) -> Self {
        Self {
            id: id.into(),
            version: 0,
            label: label.into(),
            value: String::new(),
            example: None,
            detail: None,
            problem: None,
            kind,
        }
    }

    pub(crate) fn starting_as(mut self, value: impl Into<String>) -> Self {
        self.value = value.into();
        self
    }

    pub(crate) fn example(mut self, example: &str) -> Self {
        self.example = Some(example.into());
        self
    }

    pub(crate) fn detail(mut self, detail: &str) -> Self {
        self.detail = Some(detail.into());
        self
    }
}

impl Button {
    fn new(id: &str, label: impl Into<String>, style: ButtonStyle) -> Self {
        Self {
            id: id.into(),
            icon: None,
            label: label.into(),
            style,
            enabled: true,
        }
    }

    pub(crate) fn main(id: &str, label: impl Into<String>) -> Self {
        Self::new(id, label, ButtonStyle::Main)
    }

    pub(crate) fn outlined(id: &str, label: impl Into<String>) -> Self {
        Self::new(id, label, ButtonStyle::Outlined)
    }

    pub(crate) fn quiet(id: &str, label: impl Into<String>) -> Self {
        Self::new(id, label, ButtonStyle::Quiet)
    }

    pub(crate) fn danger(id: &str, label: impl Into<String>) -> Self {
        Self::new(id, label, ButtonStyle::Danger)
    }

    pub(crate) fn cancel() -> Self {
        Self::quiet("cancel", "Cancel")
    }

    pub(crate) fn quiet_danger(id: &str, label: impl Into<String>) -> Self {
        Self::new(id, label, ButtonStyle::QuietDanger)
    }

    pub(crate) fn icon(mut self, icon: Icon) -> Self {
        self.icon = Some(icon);
        self
    }

    pub(crate) fn enabled(mut self, enabled: bool) -> Self {
        self.enabled = enabled;
        self
    }
}

impl Choice {
    pub(crate) fn new(id: impl Into<String>, label: impl Into<String>) -> Self {
        Self {
            id: id.into(),
            label: label.into(),
            enabled: true,
        }
    }
}

impl Slider {
    /// Of how loud something is, where 1 is as it was sent.
    pub(crate) fn volume(id: &str, label: &str, volume: f64) -> Self {
        Self {
            id: id.into(),
            icon: None,
            label: label.into(),
            value: volume,
            most: MAXIMUM_VOLUME,
            step: 0.05,
            shown: percent(volume),
        }
    }
}

pub(crate) fn percent(part: f64) -> String {
    format!("{}%", (part * 100.).round())
}

impl MenuItem {
    pub(crate) fn chosen(mut self, chosen: bool) -> Self {
        self.chosen = chosen;
        self
    }

    pub(crate) fn new(id: &str, icon: Icon, label: impl Into<String>) -> Self {
        Self {
            id: id.into(),
            icon,
            label: label.into(),
            detail: None,
            enabled: true,
            danger: false,
            apart: false,
            chosen: false,
        }
    }

    pub(crate) fn danger(mut self) -> Self {
        self.danger = true;
        self
    }

    pub(crate) fn detail(mut self, detail: Option<String>) -> Self {
        self.detail = detail;
        self
    }

    pub(crate) fn apart(mut self) -> Self {
        self.apart = true;
        self
    }

    pub(crate) fn enabled(mut self, enabled: bool) -> Self {
        self.enabled = enabled;
        self
    }
}
