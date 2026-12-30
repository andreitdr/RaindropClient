//! What a screen shows, in words that all three UIs draw with their own controls. A UI adds no text and no rule of its
//! own, so a screen is written and tested once.
//!
//! Some have another name in Swift and Kotlin, where a button already means the one that is drawn.

use qrcode::{Color, EcLevel, QrCode};

/// One screen, or one dialog.
#[derive(Clone, Debug, Default, PartialEq, uniffi::Record)]
pub struct Page {
    pub look: Look,
    /// Of the bar above a page, or of a dialog. A cover has none.
    pub title: String,
    pub sections: Vec<Section>,
    /// What went wrong, just above the buttons.
    pub error: Option<String>,
    /// The return key presses the one that is [`Main`](ButtonStyle::Main).
    pub actions: Vec<Button>,
    /// Only its own buttons lead away from it.
    pub stays: bool,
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
    /// Sections to scroll through.
    Settings,
    /// Over what is there. The buttons are at its foot.
    Dialog,
    /// Like that, but only a few words and buttons, any of which ends it. Systems have their own way to ask.
    Question,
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
    },
    /// One of a few.
    Choice {
        id: String,
        label: String,
        detail: Option<String>,
        options: Vec<Choice>,
        chosen: String,
    },
    /// Leads somewhere, or stands for something with a menu.
    Link {
        link: Link,
    },
    /// Side by side, as far as there is room.
    Buttons {
        buttons: Vec<Button>,
    },
    /// Numbered, in columns, and made to be selected.
    Words {
        words: Vec<String>,
    },
    /// To be scanned or copied by another device.
    Code {
        text: String,
        qr: Option<Qr>,
    },
    Waiting {
        label: Option<String>,
    },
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
    /// Several lines that nothing may correct.
    Lines,
}

#[derive(Clone, Debug, PartialEq, uniffi::Record)]
#[uniffi(name = "PageChoice")]
pub struct Choice {
    pub id: String,
    pub label: String,
}

#[derive(Clone, Debug, PartialEq, uniffi::Record)]
#[uniffi(name = "PageLink")]
pub struct Link {
    pub id: String,
    pub icon: Option<Icon>,
    pub label: String,
    pub detail: Option<String>,
    pub enabled: bool,
    /// Whether it leads somewhere. Otherwise there is only its menu, if it has one.
    pub opens: bool,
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
    pub enabled: bool,
    pub danger: bool,
    /// Whether a line is drawn above it.
    pub apart: bool,
}

/// Each UI has its own drawing for every one.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
#[uniffi(name = "PageIcon")]
pub enum Icon {
    Add,
    Back,
    Camera,
    Copy,
    Devices,
    Layout,
    Leave,
    MarkRead,
    Mute,
    Palette,
    Remove,
    Save,
    Scan,
    Server,
    Settings,
    Speech,
    Unmute,
    Voice,
}

/// A QR code: `size` squares each way, row by row.
#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct Qr {
    pub size: u32,
    pub dark: Vec<bool>,
}

impl Qr {
    /// `None` when the text is too long for one.
    pub fn new(text: &str) -> Option<Self> {
        let code = QrCode::with_error_correction_level(text, EcLevel::M).ok()?;
        Some(Self {
            size: code.width().try_into().ok()?,
            dark: code
                .into_colors()
                .into_iter()
                .map(|color| color == Color::Dark)
                .collect(),
        })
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

    pub(crate) fn dialog(title: impl Into<String>) -> Self {
        Self::new(Look::Dialog, title)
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
}

impl MenuItem {
    pub(crate) fn new(id: &str, icon: Icon, label: impl Into<String>) -> Self {
        Self {
            id: id.into(),
            icon,
            label: label.into(),
            enabled: true,
            danger: false,
            apart: false,
        }
    }

    pub(crate) fn danger(mut self) -> Self {
        self.danger = true;
        self
    }
}
