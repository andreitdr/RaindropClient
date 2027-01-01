use serde_json::json;

use super::*;

const ORDER: [&str; 4] = [panes::SERVERS, panes::CHANNELS, panes::CONTENT, panes::MEMBERS];

fn order(layout: &Layout) -> Vec<&str> {
    layout.panes.iter().map(|pane| pane.id.as_str()).collect()
}

fn width(layout: &Layout, pane: &str) -> Option<f64> {
    layout.pane(pane).unwrap().width
}

fn read(value: Value) -> Layout {
    Layout::from_value(&value).unwrap()
}

fn at(slot: &str, index: usize) -> Place<'_> {
    Place { slot, index }
}

#[test]
fn it_ships_as_the_main_view_always_was() {
    let layout = Layout::default();
    assert_eq!(order(&layout), ORDER);
    assert_eq!(
        ORDER.map(|pane| width(&layout, pane)),
        [Some(76.0), Some(300.0), None, Some(240.0)]
    );
    assert_eq!(layout.slot(slots::RAIL_FOOTER), ["server.add"]);
    assert_eq!(
        layout.slot(slots::USER_PANEL),
        ["voice.mute", "voice.deafen", "voice.camera"]
    );
    assert_eq!(
        layout.slot(slots::TOP_BAR),
        ["messages.search", "messages.pins", "members.toggle"]
    );
    assert_eq!(layout.clone().normalize(), layout);
    for id in layout.slots.values().flatten() {
        assert!(BUTTONS.iter().any(|button| button.id == id), "{id}");
    }
}

#[test]
fn it_is_read_back_and_anything_else_is_refused() {
    let layout = Layout::default()
        .move_pane(panes::MEMBERS, 0)
        .resize_pane(panes::CHANNELS, 320.0)
        .place_button(buttons::SCREEN_SHARE, at(slots::TOP_BAR, 0), None);
    assert_eq!(Layout::parse(&layout.to_text()).unwrap(), layout);
    assert_eq!(read(json!({})), Layout::default());
    assert_eq!(
        layout.to_value()["panes"][0],
        json!({"id": "members", "width": 240.0, "visible": true})
    );
    // Of a newer version, with what is not a width, not a switch and not an id.
    let odd = json!({
        "version": 9,
        "panes": [{"id": "members", "width": "wide", "visible": 3, "colour": "red"}],
        "slots": {"rail.footer": [1, "server.add"]},
    });
    assert_eq!(width(&read(odd.clone()), panes::MEMBERS), Some(240.0));
    assert_eq!(read(odd).slot(slots::RAIL_FOOTER), ["server.add"]);

    let wrong = [
        "[]",
        "not json",
        r#"{"panes": {}}"#,
        r#"{"panes": [{"width": 3}]}"#,
        r#"{"slots": {"a": "x"}}"#,
    ];
    for text in wrong {
        assert!(Layout::parse(text).is_err(), "{text}");
    }
}

#[test]
fn what_is_wrong_with_a_layout_is_put_right() {
    let twice = read(json!({"panes": [
        {"id": "members", "width": 200}, {"id": "servers"}, {"id": "channels"}, {"id": "content"}, {"id": "members"},
    ]}));
    assert_eq!(order(&twice), ["members", "servers", "channels", "content"]);
    assert_eq!(width(&twice, panes::MEMBERS), Some(200.0));

    let missing = read(json!({"panes": [{"id": "content"}, {"id": "servers"}]}));
    assert_eq!(order(&missing), ["content", "members", "servers", "channels"]);

    let layout = Layout::default();
    assert_eq!(
        width(&layout.resize_pane(panes::CHANNELS, 10.0), panes::CHANNELS),
        Some(220.0)
    );
    assert_eq!(
        width(&layout.resize_pane(panes::CHANNELS, f64::NAN), panes::CHANNELS),
        Some(300.0)
    );
    assert_eq!(
        width(&layout.resize_pane(panes::MEMBERS, 9000.0), panes::MEMBERS),
        Some(400.0)
    );
    assert_eq!(
        width(&layout.resize_pane(panes::SERVERS, 300.0), panes::SERVERS),
        Some(76.0)
    );
    assert_eq!(width(&layout.resize_pane(panes::CONTENT, 500.0), panes::CONTENT), None);
    assert!(
        layout
            .show_pane(panes::CHANNELS, false)
            .pane(panes::CHANNELS)
            .unwrap()
            .visible
    );
    assert!(
        !layout
            .show_pane(panes::MEMBERS, false)
            .pane(panes::MEMBERS)
            .unwrap()
            .visible
    );

    let slots = read(json!({"slots": {"topBar.trailing": [], "user.trailing": ["voice.mute", "voice.mute"]}}));
    assert!(slots.slot(slots::TOP_BAR).is_empty());
    assert_eq!(slots.slot(slots::USER_PANEL), ["voice.mute"]);
    assert_eq!(slots.slot(slots::RAIL_FOOTER), ["server.add"]);

    // An older version's, where the settings were a button like any other.
    let older = read(json!({"slots": {
        "user.trailing": ["voice.mute", "app.settings", "voice.deafen"], "topBar.trailing": ["app.settings"],
    }}));
    assert_eq!(older.slot(slots::USER_PANEL), ["voice.mute", "voice.deafen"]);
    assert!(older.slot(slots::TOP_BAR).is_empty());
}

#[test]
fn a_pane_has_to_be_wide_enough_for_its_buttons() {
    let usual = Layout::default();
    assert_eq!(usual.crowded(), None);
    assert_eq!(usual.resize_pane(panes::CHANNELS, 0.0).crowded(), None);
    let all = |layout: Layout| {
        BUTTONS.iter().fold(layout, |layout, button| {
            layout.place_button(button.id, at(slots::USER_PANEL, 9), None)
        })
    };
    let full = all(usual.clone());
    let crowded = Crowded {
        pane: panes::CHANNELS,
        buttons: BUTTONS.len(),
        needs: 376.0,
    };
    assert_eq!(full.crowded(), Some(crowded));
    assert_eq!(full.resize_pane(panes::CHANNELS, 375.0).crowded(), Some(crowded));
    let wide = full.resize_pane(panes::CHANNELS, 376.0);
    assert_eq!(wide.crowded(), None);
    // It is narrowed again, or a button goes instead.
    let narrow = wide.resize_pane(panes::CHANNELS, 340.0);
    assert!(narrow.crowded().is_some());
    assert_eq!(narrow.remove_button(at(slots::USER_PANEL, 0)).crowded(), None);

    // Nothing is drawn for these, and the chat has no width of its own.
    let odd = (0..20).fold(usual.clone(), |layout, button| {
        layout.place_button(&format!("plugin.{button}"), at(slots::USER_PANEL, 0), None)
    });
    assert_eq!(odd.crowded(), None);
    let head = BUTTONS.iter().fold(usual, |layout, button| {
        layout.place_button(button.id, at(slots::TOP_BAR, 9), None)
    });
    assert_eq!(head.crowded(), None);
}

#[test]
fn what_this_version_does_not_know_is_kept() {
    let layout = read(json!({
        "panes": [{"id": "plugin.notes", "width": 123}],
        "slots": {"topBar.trailing": ["plugin.button"], "plugin.slot": ["x"]},
    }));
    assert_eq!(width(&layout, "plugin.notes"), Some(123.0));
    assert_eq!(layout.slot(slots::TOP_BAR), ["plugin.button"]);
    assert_eq!(layout.slot("plugin.slot"), ["x"]);
    let drawn = layout.arrange(2000.0, false).panes;
    assert!(drawn.iter().all(|pane| pane.id != "plugin.notes"));
}

#[test]
fn panes_and_buttons_are_moved() {
    let layout = Layout::default();
    assert_eq!(
        order(&layout.move_pane(panes::MEMBERS, 0)),
        ["members", "servers", "channels", "content"]
    );
    assert_eq!(
        order(&layout.move_pane(panes::SERVERS, 4)),
        ["channels", "content", "members", "servers"]
    );
    assert_eq!(
        order(&layout.move_pane(panes::SERVERS, 2)),
        ["channels", "servers", "content", "members"]
    );

    let moved = layout.place_button(
        buttons::ADD_SERVER,
        at(slots::TOP_BAR, 0),
        Some(at(slots::RAIL_FOOTER, 0)),
    );
    assert!(moved.slot(slots::RAIL_FOOTER).is_empty());
    assert_eq!(
        moved.slot(slots::TOP_BAR),
        ["server.add", "messages.search", "messages.pins", "members.toggle"]
    );

    let last = layout.place_button(buttons::MUTE, at(slots::USER_PANEL, 3), Some(at(slots::USER_PANEL, 0)));
    assert_eq!(
        last.slot(slots::USER_PANEL),
        ["voice.deafen", "voice.camera", "voice.mute"]
    );

    let copied = layout.place_button(buttons::CAMERA, at(slots::TOP_BAR, 1), None);
    assert_eq!(
        copied.slot(slots::TOP_BAR),
        ["messages.search", "voice.camera", "messages.pins", "members.toggle"]
    );
    assert!(copied.slot(slots::USER_PANEL).contains(&"voice.camera".into()));
    let again = copied.place_button(buttons::CAMERA, at(slots::TOP_BAR, 0), None);
    assert_eq!(
        again.slot(slots::TOP_BAR),
        ["voice.camera", "messages.search", "messages.pins", "members.toggle"]
    );
    let removed = copied.remove_button(at(slots::USER_PANEL, 2));
    assert_eq!(removed.slot(slots::USER_PANEL), ["voice.mute", "voice.deafen"]);
    assert_eq!(layout.remove_button(at(slots::USER_PANEL, 9)), layout);
    // The settings have their own place.
    assert_eq!(
        layout.place_button(buttons::SETTINGS, at(slots::TOP_BAR, 0), None),
        layout
    );
}

#[test]
fn the_member_list_goes_behind_its_button_before_the_chat_gets_too_narrow() {
    let layout = Layout::default();
    let shown = |width, wanted| layout.arrange(width, wanted).panes.len();
    assert_eq!(
        (shown(1056.0, false), layout.arrange(1056.0, false).members_folded),
        (4, false)
    );
    assert_eq!(
        (shown(1055.0, false), layout.arrange(1055.0, false).members_folded),
        (3, true)
    );
    assert_eq!(shown(1055.0, true), 4);
    assert!(!layout.arrange(680.0, false).narrow);
    let narrow = layout.move_pane(panes::MEMBERS, 0).arrange(679.0, false);
    assert!(narrow.narrow && narrow.members_folded);
    // Nothing for the button to show.
    let hidden = layout.show_pane(panes::MEMBERS, false).arrange(500.0, false);
    assert!(!hidden.members_folded);
}

#[test]
fn it_is_kept_in_a_file_only_when_it_is_not_the_usual_one() {
    let folder = tempfile::tempdir().unwrap();
    let file = folder.path().join("layout.json");
    let layouts = Layouts::open(folder.path()).unwrap();
    assert_eq!(layouts.current(), Layout::default());
    let other = Layout::default().move_pane(panes::MEMBERS, 0);
    layouts.save(other.clone()).unwrap();
    assert_eq!(Layouts::open(folder.path()).unwrap().current(), other);
    layouts.save(Layout::default()).unwrap();
    layouts.save(Layout::default()).unwrap();
    assert!(!file.exists());

    std::fs::write(&file, "{ nope").unwrap();
    assert_eq!(Layouts::open(folder.path()).unwrap().current(), Layout::default());
    let aside = std::fs::read_to_string(folder.path().join("layout.json.bad")).unwrap();
    assert_eq!((aside.as_str(), file.exists()), ("{ nope", false));
}
