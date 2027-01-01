//! The colours to draw with, as a UI takes them.

use raindrop_core::look::{Palette, Surfaces, Theme, person_tone};

use crate::home::initial;

/// What stands for a member: a letter on a colour that is always theirs.
#[derive(Clone, Debug, Default, PartialEq, uniffi::Record)]
pub struct Avatar {
    pub initial: String,
    /// Dark enough for white. Like the colours of [`Paint`].
    pub tone: u32,
    /// Asks for the picture that takes the letter's place, which [`App::picture`](crate::App::picture) has under this
    /// name.
    #[uniffi(default)]
    pub picture: Option<String>,
}

impl Avatar {
    pub(crate) fn of(user_id: &str, name: &str) -> Self {
        Self {
            initial: initial(name),
            tone: person_tone(user_id).to_argb(),
            picture: None,
        }
    }
}

macro_rules! paint {
    ($($surface:ident),+; $($color:ident),+) => {
        /// Each colour as `0xAARRGGBB`. What they are for is in `raindrop_core::look`.
        #[derive(Clone, Copy, Debug, Default, PartialEq, Eq, uniffi::Record)]
        pub struct Paint {
            #[uniffi(default)]
            pub dark: bool,
            /// The one warm colour, for what wants the person. It only glows: as text it is `attention`.
            #[uniffi(default)]
            pub lamp: u32,
            $(#[uniffi(default)] pub $surface: u32,)+
            $(#[uniffi(default)] pub $color: u32,)+
        }

        impl From<&Theme> for Paint {
            fn from(theme: &Theme) -> Self {
                let Palette { surfaces: Surfaces { $($surface,)+ .. }, $($color,)+ } = theme.palette();
                let lamp = theme.surfaces.attention.to_argb();
                Self {
                    dark: theme.dark,
                    lamp,
                    $($surface: $surface.to_argb(),)+
                    $($color: $color.to_argb(),)+
                }
            }
        }
    };
}

paint!(
    rail, sidebar, chat, raised, online;
    ink, muted, accent, on_accent, tint, on_tint, attention, on_attention, attention_tint, error, on_error, error_tint,
    between, field, outline, hairline, on_ink, accent_on_ink
);
