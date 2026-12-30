//! A theme: a name, whether it is dark, an accent and the six colours the app is painted on. The shipped ones and the
//! person's own are the same JSON, so changing or adding one is a matter of writing a file.

use serde::{Deserialize, Serialize};

use super::color::{Color, Hsl, WHITE, contrast, readable_on};

/// What body text needs to be read (WCAG AA).
const READABLE: f64 = 4.5;

#[derive(Clone, Debug, PartialEq)]
pub struct Theme {
    pub id: String,
    pub name: String,
    pub dark: bool,
    /// Used as it is wherever it can be read.
    pub accent: Color,
    pub surfaces: Surfaces,
    /// A shipped one can be chosen and copied, but not changed or deleted.
    pub built_in: bool,
}

/// The ground (`rail`, `sidebar`) that everything lies on, the sheet (`chat`) the conversation is on, and what is
/// `raised` above either.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Surfaces {
    pub rail: Color,
    pub sidebar: Color,
    pub chat: Color,
    pub raised: Color,
    pub online: Color,
    /// The one warm colour, the lamp: only for what wants the person, such as something unread or a mention.
    pub attention: Color,
}

/// Every colour the app draws with, from one theme.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Palette {
    pub surfaces: Surfaces,
    /// Text.
    pub ink: Color,
    pub muted: Color,
    pub accent: Color,
    pub on_accent: Color,
    /// Selected things and tonal buttons.
    pub tint: Color,
    pub on_tint: Color,
    /// The lamp as text. `surfaces.attention` itself only glows.
    pub attention: Color,
    pub on_attention: Color,
    pub attention_tint: Color,
    pub error: Color,
    pub on_error: Color,
    pub error_tint: Color,
    /// Half way from the sheet to what is raised.
    pub between: Color,
    /// What is typed into.
    pub field: Color,
    pub outline: Color,
    pub hairline: Color,
    /// On something painted in the ink, such as a tooltip.
    pub on_ink: Color,
    pub accent_on_ink: Color,
}

impl Theme {
    fn either<T>(&self, on_dark: T, on_light: T) -> T {
        if self.dark { on_dark } else { on_light }
    }

    pub fn palette(&self) -> Palette {
        let Surfaces {
            rail,
            sidebar,
            chat,
            raised,
            attention: lamp,
            ..
        } = self.surfaces;
        let grounds = [rail, sidebar, chat, raised];

        // The ink is the sheet's own hue, nearly white or nearly black.
        let sheet = Hsl::from(chat);
        let ink_of = |(lightness, saturation)| sheet.shade(lightness, saturation);
        let ink = readable_on(ink_of(self.either((0.92, 0.36), (0.13, 0.39))), &grounds, 7.0);
        let muted = readable_on(ink_of(self.either((0.70, 0.22), (0.35, 0.20))), &grounds, READABLE);
        let accent = readable_on(self.accent, &grounds, READABLE);
        let attention = readable_on(lamp, &grounds, READABLE);
        let error = Color::rgb(self.either(0xff_8a_80, 0xb3_26_1e));
        let error = readable_on(error, &grounds, READABLE);
        let deep = ink_of((0.10, 0.39));
        let on = |under| {
            if contrast(WHITE, under) >= contrast(deep, under) {
                WHITE
            } else {
                deep
            }
        };
        let tint = raised.mix(accent, self.either(0.26, 0.14));
        Palette {
            surfaces: self.surfaces,
            ink,
            muted,
            accent,
            on_accent: on(accent),
            tint,
            on_tint: readable_on(ink, &[tint], READABLE),
            attention,
            on_attention: on(attention),
            attention_tint: raised.mix(lamp, 0.2),
            error,
            on_error: on(error),
            error_tint: raised.mix(error, self.either(0.22, 0.12)),
            between: chat.mix(raised, 0.5),
            field: raised.mix(ink, 0.07),
            // Ink thinned out rather than a colour of its own, so an edge shows on the ground as it does on the sheet.
            outline: ink.with_alpha(0.45),
            hairline: ink.with_alpha(0.14),
            on_ink: on(ink),
            accent_on_ink: readable_on(self.accent, &[ink], READABLE),
        }
    }
}

#[derive(Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
struct Written {
    id: String,
    name: String,
    brightness: String,
    seed_color: String,
    surfaces: WrittenSurfaces,
}

#[derive(Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
struct WrittenSurfaces {
    rail: String,
    sidebar: String,
    chat: String,
    raised: String,
    online_indicator: String,
    /// Themes saved before this colour existed do not have it.
    #[serde(default)]
    attention: Option<String>,
}

impl Serialize for Theme {
    fn serialize<S: serde::Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        let surfaces = &self.surfaces;
        Written {
            id: self.id.clone(),
            name: self.name.clone(),
            brightness: if self.dark { "dark" } else { "light" }.into(),
            seed_color: self.accent.to_string(),
            surfaces: WrittenSurfaces {
                rail: surfaces.rail.to_string(),
                sidebar: surfaces.sidebar.to_string(),
                chat: surfaces.chat.to_string(),
                raised: surfaces.raised.to_string(),
                online_indicator: surfaces.online.to_string(),
                attention: Some(surfaces.attention.to_string()),
            },
        }
        .serialize(serializer)
    }
}

/// Never as a shipped one: a file cannot say that of itself.
impl<'de> Deserialize<'de> for Theme {
    fn deserialize<D: serde::Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        let read = Written::deserialize(deserializer)?;
        let color = |text: &str| {
            let not_one = || serde::de::Error::custom(format!("{text:?} is not a colour"));
            Color::parse(text).ok_or_else(not_one)
        };
        let dark = read.brightness == "dark";
        Ok(Self {
            accent: color(&read.seed_color)?,
            surfaces: Surfaces {
                rail: color(&read.surfaces.rail)?,
                sidebar: color(&read.surfaces.sidebar)?,
                chat: color(&read.surfaces.chat)?,
                raised: color(&read.surfaces.raised)?,
                online: color(&read.surfaces.online_indicator)?,
                attention: match &read.surfaces.attention {
                    Some(text) => color(text)?,
                    None => Color::rgb(if dark { 0xf2_b4_5c } else { 0xb5_6a_00 }),
                },
            },
            id: read.id,
            name: read.name,
            dark,
            built_in: false,
        })
    }
}
