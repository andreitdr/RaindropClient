//! How calls sound, and what the camera shows.

use std::sync::Arc;

use raindrop_core::voice::settings::VoiceSettings;
use raindrop_media_api::Device;

use crate::{
    app::App,
    page::{Icon, Link, Row, Section, Slider},
    screen::Act,
    voice::camera::{self, chosen_device, device_row},
};

const CAMERA: &str = "voice camera";
const MICROPHONE: &str = "voice microphone";
const SPEAKER: &str = "voice speaker";
const VOLUME: &str = "voice volume";
const ECHO: &str = "voice echo";
const NOISE: &str = "voice noise";
const GAIN: &str = "voice gain";

/// Every microphone and every speaker. `None` until the system has said.
pub type Devices = Option<(Vec<Device>, Vec<Device>)>;

/// A phone sends the sound where it wants, and its choice between two speakers is a button in the call.
pub fn has_devices(app: &App) -> bool {
    !app.is_phone()
}

pub fn section(app: &App, devices: &Devices) -> Section {
    let settings = app.core().shared.voice.get();
    let mut rows = vec![
        Link::to(CAMERA, Icon::Video, "Camera & effects")
            .detail(camera::summary(app))
            .into(),
    ];
    if has_devices(app) {
        let (microphones, speakers) = devices.clone().unwrap_or_default();
        let row = |id: &str, label: &str, devices: &[Device], chosen: &Option<String>| {
            let devices = devices.iter().map(|device| (device.id.as_str(), device.name.as_str()));
            device_row(id, label, "System default", devices, chosen.as_deref())
        };
        rows.push(row(MICROPHONE, "Microphone", &microphones, &settings.microphone));
        rows.push(row(SPEAKER, "Speakers", &speakers, &settings.speaker));
    }
    rows.push(Row::Slider {
        slider: Slider::volume(VOLUME, "Output volume", settings.volume),
    });
    let switch = |id: &str, label: &str, detail: &str, on: bool| Row::Switch {
        id: id.into(),
        label: label.into(),
        detail: Some(detail.into()),
        on,
        enabled: true,
    };
    rows.push(switch(
        ECHO,
        "Echo cancellation",
        "Keeps others from hearing themselves through your speakers",
        settings.cancels_echo,
    ));
    rows.push(switch(
        NOISE,
        "Noise suppression",
        "Filters out steady background noise",
        settings.suppresses_noise,
    ));
    rows.push(switch(
        GAIN,
        "Automatic gain control",
        "Evens out how loud your microphone is",
        settings.evens_volume,
    ));
    Section::of(rows)
}

pub async fn act(app: &Arc<App>, act: &Act) {
    let change = |change: &dyn Fn(&mut VoiceSettings)| {
        app.report(app.core().shared.voice.change(change));
    };
    match act {
        Act::Pressed(id) if id == CAMERA => camera::set_up(app).await,
        Act::Chose(id, option) if id == MICROPHONE => {
            change(&|settings| settings.microphone = chosen_device(option.clone()));
        }
        Act::Chose(id, option) if id == SPEAKER => {
            change(&|settings| settings.speaker = chosen_device(option.clone()));
        }
        Act::Slid(id, volume) if id == VOLUME => change(&|settings| settings.volume = *volume),
        Act::Switched(id, on) => match id.as_str() {
            ECHO => change(&|settings| settings.cancels_echo = *on),
            NOISE => change(&|settings| settings.suppresses_noise = *on),
            GAIN => change(&|settings| settings.evens_volume = *on),
            _ => {}
        },
        _ => {}
    }
}
