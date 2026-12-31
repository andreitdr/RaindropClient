//! Makes this device what the person's vault says it is, and the vault what they do here: the settings that are the
//! same on all their devices, and the servers' names.
//!
//! It erases nothing by itself. Every device can write the vault, a stolen one too, so what would erase messages, a
//! server removed elsewhere or messages kept for less long, waits for the person's answer here ([`Question`]).
//!
//! | Setting | What |
//! |---|---|
//! | `theme.active` | The chosen theme's id |
//! | `theme.custom.<id>` | One of the person's own themes, `null` once deleted |
//! | `layout` | The main view's layout, `null` for the usual one |
//! | `member.<server>/<user>` | How a member sounds and looks in calls |
//! | `chat.typing` | Whether others see that they are writing |
//! | `chat.keep_days` | How long messages are kept, `null` for ever |

use std::{
    collections::{BTreeMap, BTreeSet},
    future::pending,
    sync::Arc,
    time::Duration,
};

use parking_lot::Mutex;
use raindrop_crypto::CryptoError;
use serde::Deserialize;
use serde_json::{Value, json};
use tokio::{
    sync::Notify,
    time::{Instant, sleep_until},
};

use super::{ServerList, ServerProfile, VaultKeeper, sign_in::SignInError};
use crate::{
    identity::{IdentityKeeper, vault::UNKNOWN_TIME},
    layout::{Layout, Layouts},
    look::{self, SYSTEM, Theme, Themes},
    settings::{KeepDays, Settings},
    storage::{Key, Preferences, StoreError, blocking},
    voice::members::{MemberMedia, Members},
};

const ACTIVE_THEME: &str = "theme.active";
const CUSTOM_THEME: &str = "theme.custom.";
const LAYOUT: &str = "layout";
const MEMBER: &str = "member.";
const TYPING: &str = "chat.typing";
const KEEP_DAYS: &str = "chat.keep_days";

/// A slider is dragged through many values: only where it stops is worth telling the other devices.
const SETTLED: Duration = Duration::from_secs(1);
/// How long changes are gathered before the servers' copies are written.
const PUSH_AFTER: Duration = Duration::from_secs(5);

/// The servers the person removed on another device and chose to keep here, by account id, with the time of the removal
/// they said no to: a later one is asked about again.
const DECLINED_REMOVALS: Key<BTreeMap<String, i64>> = Key::new("vault.declined_removals");
/// The same for keeping messages for less long.
const DECLINED_KEEP_DAYS: Key<i64> = Key::new("vault.declined_keep_days_at");

type Result<T> = std::result::Result<T, SignInError>;

/// Something the vault says that would erase messages here.
#[derive(Clone, Debug, PartialEq)]
pub enum Question {
    /// This server was removed on another of the person's devices.
    RemoveHereToo(ServerProfile),
    /// Messages are kept for this long on another of the person's devices, which is less than here.
    KeepLessHereToo(KeepDays),
}

pub struct Follower {
    vault: Arc<VaultKeeper>,
    identity: Arc<IdentityKeeper>,
    list: Arc<ServerList>,
    preferences: Arc<Preferences>,
    themes: Arc<Themes>,
    settings: Settings,
    layouts: Arc<Layouts>,
    members: Members,
    /// What this device had when it was last level with the vault: whatever differs from it was changed here since.
    /// `None` before the first time. Held while anything here or in the vault is compared or changed.
    level: Mutex<Option<BTreeMap<String, Value>>>,
    push: Notify,
}

/// Those of its calls that are not `async` wait for the disk, so they are not for a thread that draws.
impl Follower {
    pub fn new(
        vault: Arc<VaultKeeper>,
        identity: Arc<IdentityKeeper>,
        list: Arc<ServerList>,
        preferences: Arc<Preferences>,
        themes: Arc<Themes>,
        layouts: Arc<Layouts>,
    ) -> Self {
        Self {
            settings: Settings::new(preferences.clone()),
            members: Members::new(preferences.clone()),
            vault,
            identity,
            list,
            preferences,
            themes,
            layouts,
            level: Mutex::default(),
            push: Notify::new(),
        }
    }

    /// Follows for as long as the app runs. `push` is called when the servers' copies of the vault should be written,
    /// and must not wait for them.
    pub async fn run(self: Arc<Self>, push: impl Fn()) {
        let (mut vault, mut identity) = (self.vault.watch(), self.identity.watch());
        let (mut here, mut layout) = (self.preferences.watch(), self.layouts.watch());
        let (mut settled, mut pushing) = (None, None);
        self.follow_and_log().await;
        loop {
            tokio::select! {
                changed = async { tokio::select! { done = vault.changed() => done, done = identity.changed() => done } } => {
                    if changed.is_err() {
                        return;
                    }
                    self.follow_and_log().await;
                }
                Ok(()) = here.changed() => settled = Some(Instant::now() + SETTLED),
                Ok(()) = layout.changed() => settled = Some(Instant::now() + SETTLED),
                () = self.push.notified() => pushing = Some(Instant::now() + PUSH_AFTER),
                () = at(settled) => {
                    settled = None;
                    let follower = self.clone();
                    if let Err(error) = blocking(move || follower.record()).await {
                        log::error!("vault: could not record what changed here: {error}");
                    }
                }
                () = at(pushing) => {
                    pushing = None;
                    push();
                }
            }
        }
    }

    /// Writes the vault to the servers there is a session with, in a while.
    pub fn push_soon(&self) {
        self.push.notify_one();
    }

    async fn follow_and_log(self: &Arc<Self>) {
        if let Err(error) = self.follow().await {
            log::error!("vault: could not follow it: {error}");
        }
    }

    /// Every setting as it is on this device, without what nobody chose.
    fn here(&self) -> BTreeMap<String, Value> {
        let members = self.members.all().into_iter();
        let mut here: BTreeMap<_, _> = members
            .map(|(member, media)| (format!("{MEMBER}{member}"), json!(media)))
            .collect();
        let layout = self.layouts.current();
        if layout != Layout::default() {
            here.insert(LAYOUT.into(), layout.to_value());
        }
        let active = self.themes.active_id();
        if active != SYSTEM {
            here.insert(ACTIVE_THEME.into(), active.into());
        }
        for theme in self.themes.custom() {
            here.insert(format!("{CUSTOM_THEME}{}", theme.id), json!(theme));
        }
        if !self.settings.sends_typing() {
            here.insert(TYPING.into(), false.into());
        }
        if let Some(days) = self.settings.keep_days() {
            here.insert(KEEP_DAYS.into(), days.get().into());
        }
        here
    }

    /// Tells the vault what the person changed here.
    fn record(&self) -> Result<()> {
        let mut level = self.level.lock();
        let Some(before) = &*level else {
            return Ok(());
        };
        let here = self.here();
        let names: BTreeSet<_> = before.keys().chain(here.keys()).collect();
        let changed: Vec<_> = names
            .into_iter()
            .filter(|name| before.get(*name) != here.get(*name))
            .map(|name| (name.clone(), here.get(name).cloned().unwrap_or_default()))
            .collect();
        if !changed.is_empty() {
            self.vault.record_settings(changed)?;
            *level = Some(here);
            self.push_soon();
        }
        Ok(())
    }

    /// Makes this device as the vault says. [`run`](Self::run) does so whenever something changes. A device being paired
    /// also waits for it before it takes any messages, while it still has none to lose.
    pub async fn follow(self: &Arc<Self>) -> Result<()> {
        // Before there is an identity there is no vault to speak of.
        if self.identity.current().is_none() {
            return Ok(());
        }
        let harmless = match self.shorter_time() {
            Some((days, _)) if !self.holds_messages().await => Some(days),
            _ => None,
        };
        let follower = self.clone();
        blocking(move || follower.follow_vault(harmless)).await
    }

    /// `harmless` is the shorter time for keeping messages that was found to erase nothing here. Another one may have
    /// come since, and waits.
    fn follow_vault(&self, harmless: Option<KeepDays>) -> Result<()> {
        let mut held = self.level.lock();
        let vault = self.vault.current();
        let now = self.here();
        let level = match &mut *held {
            Some(level) => level,
            None => {
                // The first time since the app started: whatever the vault has no word of is from before this was
                // recorded. Not how long messages are kept, though: that erases, so only a choice travels.
                let unrecorded = now
                    .iter()
                    .filter(|(name, _)| *name != KEEP_DAYS && !vault.settings().contains_key(*name));
                let unrecorded: Vec<_> = unrecorded.map(|(name, value)| (name.clone(), value.clone())).collect();
                self.vault.record_unknown(unrecorded)?;
                held.insert(now.clone())
            }
        };
        for (name, setting) in vault.settings() {
            let there = Some(&setting.value).filter(|value| !value.is_null());
            let changed_here = now.get(name) != level.get(name);
            if changed_here || now.get(name) == there {
                continue;
            }
            if name == KEEP_DAYS {
                // Written by an older version or by a device that never chose it, or it is the person's to answer.
                let shorter = self.shorter_time().map(|(days, _)| days);
                if setting.updated_at <= UNKNOWN_TIME || shorter.is_some() && shorter != harmless {
                    continue;
                }
            }
            self.take(level, name, &setting.value);
        }
        drop(held);
        self.follow_names()
    }

    /// Makes the setting `name` here what it is `there`. As it is here afterwards is no change of the person's.
    fn take(&self, level: &mut BTreeMap<String, Value>, name: &str, there: &Value) {
        if let Err(error) = self.apply(name, there) {
            // From a newer version, most likely.
            log::warn!("vault: setting {name}: {error}");
        }
        match self.here().remove(name) {
            Some(applied) => level.insert(name.to_owned(), applied),
            None => level.remove(name),
        };
    }

    fn apply(&self, name: &str, value: &Value) -> Result<()> {
        let not_one = || CryptoError::Malformed("not a value this version knows".into());
        let applied = match name {
            ACTIVE_THEME if value.is_null() => self.themes.select(SYSTEM),
            ACTIVE_THEME => self.themes.select(value.as_str().ok_or_else(not_one)?),
            TYPING if value.is_null() => self.settings.set_sends_typing(true),
            TYPING => self.settings.set_sends_typing(value.as_bool().ok_or_else(not_one)?),
            KEEP_DAYS if value.is_null() => self.settings.set_keep_days(None),
            // One out of range is not this device's to take: it keeps its own.
            KEEP_DAYS => {
                let days = value.as_i64().and_then(KeepDays::new);
                self.settings.set_keep_days(Some(days.ok_or_else(not_one)?))
            }
            LAYOUT if value.is_null() => self.layouts.save(Layout::default()),
            LAYOUT => self.layouts.save(Layout::from_value(value).map_err(|_| not_one())?),
            _ => {
                if let Some(theme) = name.strip_prefix(CUSTOM_THEME) {
                    self.take_theme(theme, value)?
                } else if let Some(member) = name.strip_prefix(MEMBER) {
                    let media = Option::<MemberMedia>::deserialize(value).map_err(|_| not_one())?;
                    self.members.replace(member, media.unwrap_or_default())
                } else {
                    // Of a newer version.
                    return Ok(());
                }
            }
        };
        Ok(applied.map_err(StoreError::from)?)
    }

    /// Only the person's own themes: a shipped one's id is never taken from the vault, nor a theme that says it is
    /// another than its name.
    fn take_theme(&self, id: &str, value: &Value) -> Result<std::io::Result<()>> {
        if value.is_null() {
            return Ok(self.themes.remove(id));
        }
        let theme = serde_json::from_value::<Theme>(value.clone())
            .ok()
            .filter(|theme| theme.id == id && !look::is_built_in(id));
        let theme = theme.ok_or_else(|| CryptoError::Malformed("not a theme this version knows".into()))?;
        Ok(self.themes.save(theme))
    }

    fn follow_names(&self) -> Result<()> {
        let vault = self.vault.current();
        for server in self.list.all() {
            // One removed elsewhere is asked about, and what its entry says is not followed while it stays here.
            let there = vault.servers.get(&server.address()).filter(|there| !there.removed);
            let Some(there) = there.filter(|there| !there.name.is_empty() && there.name != server.name) else {
                continue;
            };
            if self.vault.is_of(there, &server.id)? {
                self.list.rename(&server.id, &there.name).map_err(StoreError::from)?;
            }
        }
        Ok(())
    }

    // How long messages are kept.

    /// The person chooses, and their other devices hear of it. Recorded in the same step: a longer time chosen here
    /// would otherwise look, for a moment, like one that the vault is about to shorten.
    pub fn choose_keep_days(&self, days: Option<KeepDays>) -> Result<()> {
        let mut level = self.level.lock();
        self.settings.set_keep_days(days).map_err(StoreError::from)?;
        let value = days.map(|days| Value::from(days.get()));
        self.vault
            .record_settings([(KEEP_DAYS.into(), value.clone().unwrap_or_default())])?;
        if let Some(level) = &mut *level {
            match value {
                Some(value) => level.insert(KEEP_DAYS.into(), value),
                None => level.remove(KEEP_DAYS),
            };
        }
        self.push_soon();
        Ok(())
    }

    /// The vault's time for keeping messages and when it was chosen, when it would have this device keep them for less
    /// long, and so erase some.
    fn shorter_time(&self) -> Option<(KeepDays, i64)> {
        let vault = self.vault.current();
        let there = vault.settings().get(KEEP_DAYS)?;
        let days = there.value.as_i64().and_then(KeepDays::new)?;
        let shorter = self.settings.keep_days().is_none_or(|here| days < here);
        (shorter && there.updated_at > UNKNOWN_TIME).then_some((days, there.updated_at))
    }

    /// Whether this device holds any message, on any server. One with none, just paired or just recovered, has nothing
    /// to lose. A store that cannot be opened counts as holding some, so that the person is asked.
    async fn holds_messages(&self) -> bool {
        for server in self.list.all() {
            let holds = async {
                let store = self.list.open_store(&server.id).await?;
                Ok::<_, StoreError>(store.run(|store| store.store().has_messages()).await?)
            };
            if holds.await.unwrap_or(true) {
                return true;
            }
        }
        false
    }

    // Questions.

    /// Everything that waits for the person's answer, in the order it is asked. It follows from the vault and what is
    /// here, so it is still there after a restart, and gone once it no longer applies.
    pub async fn questions(self: &Arc<Self>) -> Result<Vec<Question>> {
        let follower = self.clone();
        let mut questions = blocking(move || follower.removals()).await?;
        // Held, as the person's own choice changes both sides it compares.
        let shorter = {
            let _level = self.level.lock();
            self.shorter_time()
        };
        let declined = self.preferences.get(&DECLINED_KEEP_DAYS).unwrap_or(0);
        if let Some((days, at)) = shorter
            && at > declined
            && self.holds_messages().await
        {
            questions.push((Question::KeepLessHereToo(days), at));
        }
        Ok(questions.into_iter().map(|(question, _)| question).collect())
    }

    fn removals(&self) -> Result<Vec<(Question, i64)>> {
        let vault = self.vault.current();
        let declined = self.preferences.get(&DECLINED_REMOVALS).unwrap_or_default();
        let mut removals = Vec::new();
        for server in self.list.all() {
            let there = vault.servers.get(&server.address()).filter(|there| there.removed);
            let Some(there) = there else { continue };
            let new = there.updated_at > declined.get(&server.id).copied().unwrap_or(0);
            // Not while the person is removing it right here. And the address may be another account by now, as after a
            // reinstall: what the vault says of that one is not for this one.
            if new && !self.list.is_being_removed(&server.id) && self.vault.is_of(there, &server.id)? {
                removals.push((Question::RemoveHereToo(server), there.updated_at));
            }
        }
        Ok(removals)
    }

    /// The person said no: this device stays as it is, and so does the vault, so a device they did remove a server
    /// from does not get it back. What is said later is asked about again.
    pub fn decline(&self, question: &Question) -> Result<()> {
        let done = match question {
            Question::RemoveHereToo(server) => {
                let vault = self.vault.current();
                match vault.servers.get(&server.address()).filter(|there| there.removed) {
                    Some(there) => self.preferences.update(&DECLINED_REMOVALS, |declined| {
                        declined.insert(server.id.clone(), there.updated_at);
                    }),
                    None => Ok(()),
                }
            }
            Question::KeepLessHereToo(days) => match self.shorter_time() {
                Some((there, at)) if there == *days => self.preferences.set(&DECLINED_KEEP_DAYS, &at),
                _ => Ok(()),
            },
        };
        Ok(done.map_err(StoreError::from)?)
    }

    /// The person said yes to keeping messages for `days` only. Not recorded as a choice made here: its newer time
    /// would have the devices that said no ask again. Nothing happens when the vault says something else by now.
    pub fn keep_less(&self, days: KeepDays) -> Result<()> {
        let mut level = self.level.lock();
        if self.shorter_time().is_some_and(|(there, _)| there == days) {
            let mut none = BTreeMap::new();
            self.take(level.as_mut().unwrap_or(&mut none), KEEP_DAYS, &days.get().into());
        }
        Ok(())
    }

    /// The person's identity is a new one. What the vault said until now may have been a thief's, so they go by what is
    /// on this device, and so do the devices they pair after this.
    pub(crate) fn start_anew(&self) -> Result<()> {
        self.preferences.remove(&DECLINED_REMOVALS).map_err(StoreError::from)?;
        self.preferences.remove(&DECLINED_KEEP_DAYS).map_err(StoreError::from)?;
        if self.shorter_time().is_some() {
            self.choose_keep_days(self.settings.keep_days())?;
        }
        Ok(())
    }

    /// The server was removed here, or added again: there is nothing to have said no to any more.
    pub fn forget_answer(&self, server: &str) -> Result<()> {
        let done = self.preferences.update(&DECLINED_REMOVALS, |declined| {
            declined.remove(server);
        });
        Ok(done.map_err(StoreError::from)?)
    }
}

async fn at(time: Option<Instant>) {
    match time {
        Some(time) => sleep_until(time).await,
        None => pending().await,
    }
}

#[cfg(test)]
#[path = "follower_tests.rs"]
mod tests;
