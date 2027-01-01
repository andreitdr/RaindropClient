//! What follows a person from device to device: the servers they are on, the devices they have paired and their
//! settings. Every server they are on holds a copy sealed under their root, so a device that reaches any one of them
//! learns of all the others.
//!
//! It only grows: merging keeps the newer of two entries and never drops one, because two devices that change it
//! apart must not lose each other's additions.
//!
//! Two devices compare what they would write byte for byte to tell whether there is news. So the order of the fields
//! below, and how every tie is settled, are part of the format.

use std::{
    cmp::{Ordering, Reverse},
    collections::BTreeMap,
};

use base64::{Engine, prelude::BASE64_STANDARD};
use serde::{Deserialize, Deserializer, Serialize, Serializer};
use serde_json::{Map, Value};
use zeroize::Zeroizing;

use super::{Secret, recovery_id};

/// How far ahead of this device's clock a time may be, as other devices' clocks can be wrong.
const MAX_AHEAD_MS: i64 = 24 * 60 * 60 * 1000;

/// The most the settings may come to: a server keeps 256 KiB for a vault, and the servers and devices come first.
const MAX_SETTINGS_BYTES: usize = 64 * 1024;

/// The time of a setting from before settings were carried: later than never, and earlier than any real change.
pub const UNKNOWN_TIME: i64 = 1;

/// `written` as a time another device wrote, or 0 when it cannot be one. Later than a day ahead it is nobody's: a
/// thief could write one, and it would win every merge, with no later change ever newer.
pub fn time_from(written: i64, now_ms: i64) -> i64 {
    let latest = now_ms.saturating_add(MAX_AHEAD_MS);
    if (1..=latest).contains(&written) { written } else { 0 }
}

/// Now, or just after `earlier` when the device that wrote it had a clock ahead of this one's. Other devices take it
/// too: what [`time_from`] lets through moves on with the clock, by more than the millisecond added here.
pub fn time_after(earlier: i64, now_ms: i64) -> i64 {
    now_ms.max(earlier.saturating_add(1))
}

/// One server the person is on, as each of their devices needs to know it.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct VaultServer {
    pub host: String,
    pub port: u16,
    pub name: String,
    /// The pins the person's first device made. A device that learns of a server here trusts these rather than
    /// whatever answers at the address.
    pub fingerprint: String,
    #[serde(with = "base64_bytes")]
    pub identity_key: Vec<u8>,
    #[serde(deserialize_with = "any_time")]
    pub updated_at: i64,
    /// `None` in a vault from before this was carried: what the root derives. It is another one after a claim code or
    /// a replaced identity.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub account_id: Option<String>,
    /// The person took this server off all their devices. The entry stays, so that each of them learns of it and
    /// asks; adding the server again clears it.
    #[serde(default, skip_serializing_if = "is_false")]
    pub removed: bool,
}

impl VaultServer {
    /// `host:port`, which names it in the vault.
    pub fn key(&self) -> String {
        format!("{}:{}", self.host, self.port)
    }
}

/// One of the person's paired devices. Its name lives here and nowhere else: no server is told what a device is called.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct VaultDevice {
    #[serde(rename = "id")]
    pub install_id: String,
    pub name: String,
    pub platform: String,
    #[serde(deserialize_with = "any_time")]
    pub updated_at: i64,
    /// This device's id on each server it has signed in to, by `host:port`: all that links its name here to the
    /// nameless device a server lists, and so what removing a lost device goes by.
    #[serde(default, skip_serializing_if = "BTreeMap::is_empty")]
    pub device_ids: BTreeMap<String, String>,
    /// The person took this device off their accounts. It is only no longer shown.
    #[serde(default, skip_serializing_if = "is_false")]
    pub removed: bool,
}

/// A setting that is the same on all the person's devices. Its value is plain JSON, `null` when nothing is chosen.
#[derive(Clone, Debug, PartialEq)]
pub struct VaultSetting {
    pub value: Value,
    pub updated_at: i64,
}

#[derive(Clone, Default, PartialEq)]
pub struct Vault {
    /// By `host:port`.
    pub servers: BTreeMap<String, VaultServer>,
    /// By install id.
    pub devices: BTreeMap<String, VaultDevice>,
    /// By name. Ones this version does not know are kept for the devices that do.
    settings: BTreeMap<String, VaultSetting>,
    /// Which authenticator the person has: a short fingerprint of its secret, never the secret, which must not be
    /// anywhere the recovery words reach. Empty when they have none. It tells a device that the secret it holds is no
    /// longer the one.
    pub authenticator_id: String,
    pub authenticator_updated_at: i64,
    /// The seed of the person's recovery words and when they were made, when they ever made new ones, so that their
    /// other devices stop sealing the root for the old. Only in the sealed copies. Whoever opens a vault holds the
    /// root already, which is all the seed leads to.
    recovery: Option<(Secret, i64)>,
}

impl Vault {
    pub fn with_server(mut self, server: VaultServer) -> Self {
        self.servers.insert(server.key(), server);
        self
    }

    pub fn with_device(mut self, device: VaultDevice) -> Self {
        self.devices.insert(device.install_id.clone(), device);
        self
    }

    pub fn with_setting(mut self, name: impl Into<String>, setting: VaultSetting) -> Self {
        self.settings.insert(name.into(), setting);
        self.settings = within_limit(self.settings);
        self
    }

    pub fn with_authenticator(mut self, id: impl Into<String>, updated_at: i64) -> Self {
        self.authenticator_id = id.into();
        self.authenticator_updated_at = updated_at;
        self
    }

    /// `None` says nothing about the words; so does a time of 0, for words that were never changed.
    pub fn with_recovery(mut self, recovery: Option<(Secret, i64)>) -> Self {
        self.recovery = recovery.filter(|(_, updated_at)| *updated_at > 0);
        self
    }

    pub fn settings(&self) -> &BTreeMap<String, VaultSetting> {
        &self.settings
    }

    pub fn recovery(&self) -> Option<&(Secret, i64)> {
        self.recovery.as_ref()
    }

    /// The servers the person is on.
    pub fn active_servers(&self) -> impl Iterator<Item = &VaultServer> {
        self.servers.values().filter(|server| !server.removed)
    }

    /// The devices the person still has, by name.
    pub fn active_devices(&self) -> Vec<&VaultDevice> {
        let mut devices: Vec<_> = self.devices.values().filter(|device| !device.removed).collect();
        devices.sort_by_key(|device| device.name.to_lowercase());
        devices
    }

    pub fn merge(mut self, other: Self) -> Self {
        merge_entries(&mut self.servers, other.servers, |theirs, ours| {
            is_newer(
                (theirs, theirs.updated_at, theirs.removed),
                (ours, ours.updated_at, ours.removed),
            )
        });
        merge_entries(&mut self.devices, other.devices, |theirs, ours| {
            is_newer(
                (theirs, theirs.updated_at, theirs.removed),
                (ours, ours.updated_at, ours.removed),
            )
        });
        merge_entries(&mut self.settings, other.settings, |theirs, ours| {
            let by_text = || compare(&canonical_json(&theirs.value), &canonical_json(&ours.value));
            theirs.updated_at.cmp(&ours.updated_at).then_with(by_text).is_gt()
        });
        self.settings = within_limit(self.settings);
        if other.authenticator_updated_at > self.authenticator_updated_at {
            self.authenticator_id = other.authenticator_id;
            self.authenticator_updated_at = other.authenticator_updated_at;
        }
        let time = |recovery: &Option<(Secret, i64)>| recovery.as_ref().map_or(0, |(_, updated_at)| *updated_at);
        if time(&other.recovery) > time(&self.recovery) {
            self.recovery = other.recovery;
        }
        self
    }

    /// Without the recovery seed, for this device's own unsealed copy and for telling two apart.
    pub fn to_json(&self) -> String {
        self.write(false)
    }

    /// What is sealed, the recovery seed included.
    pub fn to_bytes(&self) -> Zeroizing<Vec<u8>> {
        Zeroizing::new(self.write(true).into_bytes())
    }

    fn write(&self, with_seed: bool) -> String {
        let written = Written {
            v: 1,
            servers: self.servers.values().collect(),
            devices: self.devices.values().collect(),
            authenticator: WrittenAuthenticator {
                id: &self.authenticator_id,
                updated_at: self.authenticator_updated_at,
            },
            recovery: self.recovery.as_ref().map(|(seed, updated_at)| WrittenRecovery {
                id: recovery_id(seed),
                updated_at: *updated_at,
                seed: with_seed.then(|| Zeroizing::new(BASE64_STANDARD.encode(seed))),
            }),
            settings: self
                .settings
                .iter()
                .map(|(name, setting)| {
                    let setting = WrittenSetting {
                        value: ordered(&setting.value),
                        updated_at: setting.updated_at,
                    };
                    (name.as_str(), setting)
                })
                .collect(),
        };
        serde_json::to_string(&written).unwrap_or_default()
    }

    /// `None` for bytes that are not a vault this version understands. Every time in it is held to the clock.
    pub fn from_bytes(bytes: &[u8], now_ms: i64) -> Option<Self> {
        let read: Read = serde_json::from_slice(bytes).ok()?;
        if read.v != 1 {
            return None;
        }
        // An entry whose time is nobody's counts as the oldest, so that anything real takes its place, and its removal
        // does not count.
        let servers = read.servers.into_iter().map(|mut server| {
            server.updated_at = time_from(server.updated_at, now_ms);
            server.removed &= server.updated_at > 0;
            (server.key(), server)
        });
        let devices = read.devices.into_iter().map(|mut device| {
            device.updated_at = time_from(device.updated_at, now_ms);
            device.removed &= device.updated_at > 0;
            (device.install_id.clone(), device)
        });
        let settings = read.settings.into_iter().filter_map(|(name, setting)| {
            let updated_at = time_from(setting.get("updatedAt")?.as_i64()?, now_ms);
            let value = setting.get("value").cloned().unwrap_or_default();
            (updated_at > 0).then_some((name, VaultSetting { value, updated_at }))
        });
        Some(
            Self {
                servers: servers.collect(),
                devices: devices.collect(),
                settings: within_limit(settings.collect()),
                authenticator_id: read.authenticator.id,
                authenticator_updated_at: time_from(read.authenticator.updated_at, now_ms),
                recovery: None,
            }
            .with_recovery(read.recovery.seed(now_ms)),
        )
    }
}

fn merge_entries<T>(ours: &mut BTreeMap<String, T>, theirs: BTreeMap<String, T>, newer: impl Fn(&T, &T) -> bool) {
    for (key, entry) in theirs {
        if ours.get(&key).is_none_or(|mine| newer(&entry, mine)) {
            ours.insert(key, entry);
        }
    }
}

/// Whether one entry stands over another. At the same time, a removal does (an older version passes one on without
/// saying it is one), then the one that says more (it leaves out other things too), then whichever is written larger,
/// so that every device settles on the same.
fn is_newer<T: Serialize>(one: (&T, i64, bool), other: (&T, i64, bool)) -> bool {
    let text = |entry: &T| canonical_json(&serde_json::to_value(entry).unwrap_or_default());
    let by_text = || {
        let (one, other) = (text(one.0), text(other.0));
        let length = |text: &str| text.encode_utf16().count();
        length(&one).cmp(&length(&other)).then_with(|| compare(&one, &other))
    };
    one.1.cmp(&other.1).then(one.2.cmp(&other.2)).then_with(by_text).is_gt()
}

/// As Dart compares text, which the first version of this app was written in.
fn compare(one: &str, other: &str) -> Ordering {
    one.encode_utf16().cmp(other.encode_utf16())
}

/// JSON with the keys of every object in order, so that the same thing is always written the same.
fn canonical_json(value: &Value) -> String {
    ordered(value).to_string()
}

fn ordered(value: &Value) -> Value {
    match value {
        Value::Object(object) => {
            let mut entries: Vec<_> = object.iter().collect();
            entries.sort_by(|one, other| compare(one.0, other.0));
            let entries = entries.into_iter().map(|(key, value)| (key.clone(), ordered(value)));
            Value::Object(entries.collect::<Map<_, _>>())
        }
        Value::Array(items) => Value::Array(items.iter().map(ordered).collect()),
        value => value.clone(),
    }
}

/// `settings` without those changed longest ago, as many as it takes for the rest to fit. Every device leaves out the
/// same, so none brings them back.
fn within_limit(settings: BTreeMap<String, VaultSetting>) -> BTreeMap<String, VaultSetting> {
    let mut entries: Vec<_> = settings.into_iter().collect();
    entries.sort_by(|(one, first), (other, second)| {
        let by_time = Reverse(first.updated_at).cmp(&Reverse(second.updated_at));
        by_time.then_with(|| compare(one, other))
    });
    let mut total = 0;
    entries.retain(|(name, setting)| {
        total += Value::from(name.as_str()).to_string().len() + canonical_json(&setting.value).len() + 32;
        total <= MAX_SETTINGS_BYTES
    });
    entries.into_iter().collect()
}

#[derive(Serialize)]
struct Written<'a> {
    v: u8,
    servers: Vec<&'a VaultServer>,
    devices: Vec<&'a VaultDevice>,
    authenticator: WrittenAuthenticator<'a>,
    #[serde(skip_serializing_if = "Option::is_none")]
    recovery: Option<WrittenRecovery>,
    #[serde(skip_serializing_if = "BTreeMap::is_empty")]
    settings: BTreeMap<&'a str, WrittenSetting>,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct WrittenAuthenticator<'a> {
    id: &'a str,
    updated_at: i64,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct WrittenRecovery {
    id: String,
    updated_at: i64,
    #[serde(skip_serializing_if = "Option::is_none")]
    seed: Option<Zeroizing<String>>,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct WrittenSetting {
    value: Value,
    updated_at: i64,
}

#[derive(Deserialize)]
struct Read {
    v: i64,
    #[serde(default)]
    servers: Vec<VaultServer>,
    #[serde(default)]
    devices: Vec<VaultDevice>,
    #[serde(default)]
    authenticator: ReadAuthenticator,
    #[serde(default)]
    recovery: ReadRecovery,
    #[serde(default)]
    settings: BTreeMap<String, Value>,
}

#[derive(Default, Deserialize)]
#[serde(rename_all = "camelCase", default)]
struct ReadAuthenticator {
    id: String,
    #[serde(deserialize_with = "any_time")]
    updated_at: i64,
}

#[derive(Default, Deserialize)]
#[serde(rename_all = "camelCase", default)]
struct ReadRecovery {
    id: String,
    #[serde(deserialize_with = "any_time")]
    updated_at: i64,
    seed: Zeroizing<String>,
}

impl ReadRecovery {
    /// What it says about the words is of use only with the seed it names, and at a time that can be.
    fn seed(self, now_ms: i64) -> Option<(Secret, i64)> {
        let updated_at = time_from(self.updated_at, now_ms);
        let bytes = Zeroizing::new(BASE64_STANDARD.decode(self.seed.as_bytes()).ok()?);
        let seed = Zeroizing::new(<[u8; 32]>::try_from(bytes.as_slice()).ok()?);
        (updated_at > 0 && recovery_id(&seed) == self.id).then_some((seed, updated_at))
    }
}

/// 0 for what is no whole number.
fn any_time<'de, D: Deserializer<'de>>(deserializer: D) -> Result<i64, D::Error> {
    Ok(Value::deserialize(deserializer)?.as_i64().unwrap_or(0))
}

fn is_false(value: &bool) -> bool {
    !value
}

mod base64_bytes {
    use super::{BASE64_STANDARD, Deserialize, Deserializer, Engine, Serializer};

    pub fn serialize<S: Serializer>(bytes: &[u8], serializer: S) -> Result<S::Ok, S::Error> {
        serializer.serialize_str(&BASE64_STANDARD.encode(bytes))
    }

    pub fn deserialize<'de, D: Deserializer<'de>>(deserializer: D) -> Result<Vec<u8>, D::Error> {
        let text = String::deserialize(deserializer)?;
        BASE64_STANDARD.decode(text).map_err(serde::de::Error::custom)
    }
}

#[cfg(test)]
#[path = "vault_tests.rs"]
mod tests;
