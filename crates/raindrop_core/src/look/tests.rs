use std::{collections::BTreeMap, sync::Arc};

use serde::Deserialize;

use super::{color::contrast, *};
use crate::storage::Preferences;

/// What the Flutter client made of a theme.
#[derive(Deserialize)]
struct Sample {
    theme: serde_json::Value,
    palette: BTreeMap<String, String>,
}

fn named(palette: &Palette) -> [(&'static str, Color); 24] {
    let surfaces = &palette.surfaces;
    [
        ("rail", surfaces.rail),
        ("sidebar", surfaces.sidebar),
        ("chat", surfaces.chat),
        ("raised", surfaces.raised),
        ("online", surfaces.online),
        ("lamp", surfaces.attention),
        ("ink", palette.ink),
        ("muted", palette.muted),
        ("accent", palette.accent),
        ("on_accent", palette.on_accent),
        ("tint", palette.tint),
        ("on_tint", palette.on_tint),
        ("attention", palette.attention),
        ("on_attention", palette.on_attention),
        ("attention_tint", palette.attention_tint),
        ("error", palette.error),
        ("on_error", palette.on_error),
        ("error_tint", palette.error_tint),
        ("between", palette.between),
        ("field", palette.field),
        ("outline", palette.outline),
        ("hairline", palette.hairline),
        ("on_ink", palette.on_ink),
        ("accent_on_ink", palette.accent_on_ink),
    ]
}

#[test]
fn every_theme_looks_as_it_did_in_the_flutter_client() {
    let samples = include_str!("../../tests/samples/palettes.jsonl");
    assert_eq!(samples.lines().count(), 60);
    for line in samples.lines() {
        let sample: Sample = serde_json::from_str(line).unwrap();
        let theme: Theme = serde_json::from_value(sample.theme.clone()).unwrap();
        assert_eq!(serde_json::to_value(&theme).unwrap(), sample.theme);
        for (name, color) in named(&theme.palette()) {
            let argb = format!("{:08x}", color.to_argb());
            assert_eq!(argb, sample.palette[name], "{name} of {}", theme.id);
        }
    }
}

#[test]
fn the_shipped_themes_can_be_read_as_they_are() {
    let themes = Themes::new(preferences().1);
    for theme in themes.all() {
        let palette = theme.palette();
        assert_eq!(palette.accent, theme.accent, "nothing had to be adjusted");
        let Surfaces {
            rail,
            sidebar,
            chat,
            raised,
            online,
            attention,
        } = theme.surfaces;
        for ground in [rail, sidebar, chat, raised] {
            for text in [
                palette.ink,
                palette.muted,
                palette.accent,
                palette.error,
                palette.attention,
            ] {
                assert!(contrast(text, ground) >= 4.5);
            }
            // Dots, which are shapes rather than words.
            assert!(contrast(online, ground) >= 3.0 && contrast(attention, ground) >= 3.0);
        }
    }
}

#[test]
fn a_person_keeps_their_tone() {
    let tones = [
        ("", 1),
        ("a", 2),
        ("0f8fad5b-d9cb-469f-a165-70867728950e", 7),
        ("0ac8d8548-d3d9-4963-83fe-0", 4),
        ("1ac8d8548-d3d9-4963-83fe-1", 0),
        ("2ac8d8548-d3d9-4963-83fe-2", 7),
        ("3ac8d8548-d3d9-4963-83fe-3", 1),
        ("4ac8d8548-d3d9-4963-83fe-4", 6),
        ("5ac8d8548-d3d9-4963-83fe-5", 5),
        ("6ac8d8548-d3d9-4963-83fe-6", 6),
        ("7ac8d8548-d3d9-4963-83fe-7", 5),
        ("8ac8d8548-d3d9-4963-83fe-8", 5),
        ("9ac8d8548-d3d9-4963-83fe-9", 7),
        ("10ac8d8548-d3d9-4963-83fe-10", 0),
    ];
    let all: Vec<_> = [
        "#3F6FB5", "#2F7D7A", "#7A5FB0", "#4B7A45", "#9A5286", "#5A6B8C", "#8A6A3A", "#39789B",
    ]
    .into();
    for (id, tone) in tones {
        assert_eq!(person_tone(id).to_string(), all[tone], "{id}");
    }
    assert!(
        all.iter()
            .all(|tone| contrast(Color::parse(tone).unwrap(), color::WHITE) >= 4.5)
    );
}

fn preferences() -> (tempfile::TempDir, Arc<Preferences>) {
    let folder = tempfile::tempdir().unwrap();
    let preferences = Preferences::open(folder.path().join("preferences.json")).unwrap();
    (folder, Arc::new(preferences))
}

fn ocean(id: &str, name: &str) -> Theme {
    let mut theme = Themes::new(preferences().1).all().remove(1);
    (theme.id, theme.name, theme.built_in) = (id.into(), name.into(), false);
    theme
}

#[test]
fn the_persons_own_themes_come_and_go_and_the_shipped_ones_stay() {
    let (_folder, preferences) = preferences();
    let themes = Themes::new(preferences.clone());
    let ids = |themes: &Themes| themes.all().into_iter().map(|theme| theme.id).collect::<Vec<_>>();
    assert_eq!(
        (themes.active(false).id, themes.active(true).id),
        ("light".into(), "dark".into())
    );

    themes.save(ocean("light", "Hacked")).unwrap();
    themes.delete("dark").unwrap();
    assert_eq!(ids(&themes), ["light", "dark"]);
    assert_eq!(themes.all()[0].name, "Light");

    themes.save(ocean("abc", "Ocean")).unwrap();
    themes.save(ocean("abc", "Sea")).unwrap();
    themes.select("abc").unwrap();
    let again = Themes::new(preferences);
    assert_eq!(ids(&again), ["light", "dark", "abc"]);
    assert_eq!(again.active(false).name, "Sea");

    // Deleted on another device while it is the chosen one here, and then by the person.
    again.remove("abc").unwrap();
    assert_eq!(
        (again.active(true).id, again.active_id()),
        ("light".into(), "abc".into())
    );
    themes.delete("abc").unwrap();
    assert_eq!(themes.active_id(), SYSTEM);
}

#[test]
fn what_is_not_a_colour_is_refused() {
    for text in ["", "#12345", "#GGGGGG", "+12345", "red"] {
        assert!(Color::parse(text).is_none(), "{text}");
    }
    assert_eq!(Color::parse("4c6fff"), Color::parse("#4C6FFF"));
}
