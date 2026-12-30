# Storage

Where the app keeps what it has to remember between launches, and how to choose a place for something new. The code is
in [`lib/core/storage/`](../lib/core/storage/).

## Contents

- [Where new state goes](#where-new-state-goes)
- [`AppPrefs`: plain settings](#appprefs-plain-settings)
  - [Settings and servers](#settings-and-servers)
  - [Identity](#identity)
  - [Raw JSON, loaded before the app starts](#raw-json-loaded-before-the-app-starts)
- [`SecureStore`: everything that must never leak](#securestore-everything-that-must-never-leak)
  - [The crypto store's key](#the-crypto-stores-key)
  - [Forgetting a server](#forgetting-a-server)
  - [What is not in it](#what-is-not-in-it)
- [`IdentityStore`: the person's identity](#identitystore-the-persons-identity)
- [`CloudBackupStore`: the copy that leaves the device](#cloudbackupstore-the-copy-that-leaves-the-device)
- [Files](#files)
  - [The search index](#the-search-index)
  - [The layout](#the-layout)
  - [Attachment files](#attachment-files)
- [Related](#related)

## Where new state goes

State is split by how sensitive it is:

| If it is... | It goes in... |
|---|---|
| Something that authenticates this device to a server or protects its data: a session token, a pinned fingerprint, a key | `SecureStore`, per server |
| A secret of the person's that belongs to no single server | `IdentityStore` |
| A UI preference, theme data, which server was open last, the server list itself | `AppPrefs` |

## `AppPrefs`: plain settings

[`app_prefs.dart`](../lib/core/storage/app_prefs.dart) wraps `SharedPreferences`. Nothing in it is secret.

### Settings and servers

| Key | Holds |
|---|---|
| `settings.active_theme_id` | The selected theme (`activeThemeId`): `"system"` (`kSystemThemeId`), a built-in id or a custom theme's generated id |
| `themes.custom` | The person's own themes, as a raw JSON array (`customThemesJson`) |
| `settings.last_server_id` | The server that was last active (`lastServerId`), restored on a cold start |
| `settings.background` | What Raindrop does when it is not in front (`backgroundSettingsJson`); see [Settings](settings.md#background) |
| `servers.list` | The list of servers, as a raw JSON array (`serverProfilesJson`) |
| `servers.to_erase` | Account ids whose store and keys are not all erased yet (`serversToErase`); see [Erasing a removed server](servers-and-sessions.md#erasing-a-removed-server) |
| `voice.settings` | Voice preferences, as a raw JSON map (`voiceSettingsJson`): output volume, devices, audio processing, and whether this client is muted or deafened; see [Voice](voice.md) |
| `voice.member_audio` | Volume, local mute, hidden camera and share volume per member (`memberAudioJson`), as a raw JSON map keyed `serverId/userId` |
| `chat.send_typing` | Whether others are told when this person is writing (`sendTyping`), true by default; see [Settings](settings.md#chat) |
| `chat.keep_messages_days` | How many days this device keeps messages (`keepMessagesDays`), absent for as long as they last; see [Settings](settings.md#chat) |
| `crypto.key_rotations` | When this device last rotated its keys in each channel's group, and how many messages it sent there since (`keyRotations`, `setKeyRotation`), as raw JSON keyed `serverId/channelId`; see [Crypto](crypto.md#rotating-a-devices-own-keys) |

Some of these need more explanation:

- `servers.to_erase` is written before the server leaves the list. It is cleared when the erasing is done or once a new
  store is open, and what is left of it is finished at the next start or when the store is next opened.
- `settings.background` is a raw JSON map with `keepRunningWhenClosed` (desktop) and `showCallOutsideApp` (phones), both
  true by default. A missing or mistyped value reads as the default, so a setting added later starts on.
- In `voice.member_audio`, members left at the default are not stored. `screenVolume` is absent in what older builds
  wrote and reads as 1.0. The key kept its name when per-member *audio* became per-member *media*, because renaming it
  would silently throw away every volume anybody had set.
- `chat.keep_messages_days` counts only between 30 (`kMinKeepDays`) and 36500 (`kMaxKeepDays`). A stored value outside
  that range can only have come from an earlier build's vault. It reads as "for ever", which erases nothing, and stays
  stored until the person chooses.

### Identity

These belong to the features in [Identity](identity.md) and [Device sync](device-sync.md). None is secret.

| Key | Holds |
|---|---|
| `identity.vault` | The merged [vault](identity.md#the-vault): addresses, public keys, device names, settings |
| `identity.hidden_servers` | Servers removed from this device, as `host:port`, so the vault does not restore them |
| `identity.declined_removals`, `identity.declined_keep_days_at` | What the person said no to when the vault [would have erased messages here](device-sync.md#nothing-is-erased-without-asking), with the time of what was declined |
| `identity.device_name` | What this device is called |
| `identity.device_sync_times` | When each other device was last the same as this one |
| `identity.recovery_words_set_at`, `identity.recovery_checked_at` | When the recovery words were confirmed and last checked ([Keeping the words](identity.md#keeping-the-words)) |
| `identity.recovery_waits`, `identity.acknowledged_recoveries` | This device's [waits](identity.md#waiting-out-a-lost-authenticator) for each server, and other devices' waits the person said were theirs |
| `identity.lost_device_pending` | What is left of [cutting off a lost device](identity.md#i-lost-a-device) |
| `identity.replacedAt` | When this device last replaced the identity, so that turning the cloud backup on can say so |

### Raw JSON, loaded before the app starts

`customThemesJson` and `serverProfilesJson` return raw `List<Map<String, dynamic>>`, not
`AppThemeDefinition` or `ServerProfile`, so that this layer never imports a domain model from a feature. Their callers,
[`ThemeCatalogController`](theming.md) and [`ServersController`](servers-and-sessions.md), do the `fromJson` and
`toJson`.

`AppPrefs` is loaded once in `main.dart`, before `runApp`, and handed to the widget tree through `appPrefsProvider`. See
[Architecture overview](architecture-overview.md#load-before-runapp-pattern).

## `SecureStore`: everything that must never leak

[`secure_store.dart`](../lib/core/storage/secure_store.dart) wraps `flutter_secure_storage`, which uses the Keychain on
macOS and iOS, Credential Manager on Windows, libsecret on Linux and the Keystore on Android. Released Mac builds keep
everything in [one login keychain item](identity.md#the-login-keychain-on-released-macs). For each server id:

| Key | Holds |
|---|---|
| `server.<id>.fingerprint` | The pinned TLS fingerprint ([Network layer](network-layer.md#certificatepinner-trust-on-first-use)) |
| `server.<id>.identity` | The pinned server identity key, base64 ([Network layer](network-layer.md#servertrust-following-a-certificate-change)) |
| `server.<id>.token` | The session's bearer token |
| `server.<id>.dbkey` | The key of that server's encrypted crypto store |
| `server.<id>.pushkey` | The key this device's pushes from the server are encrypted with, base64, once it registered for pushes ([Notifications](notifications.md)) |
| `server.<id>.pushtoken` | The push gateway token those pushes are addressed to, as registered on the server |

### The crypto store's key

`dbkey` is 32 random bytes and opens `<app support>/crypto/raindrop-<id>.db`, a SQLCipher file with the device's private
keys, MLS state and decrypted messages. See [End-to-end encryption](crypto.md).

The key can be lost while the file survives, for instance when an Android backup is restored onto a new install or the
keychain is reset. The file can then never be opened again, so `CryptoStores.open` discards it and starts a new store,
and the device signs in as a new device of the same account. Android leaves `files/crypto/` out of backups and device
transfers (`res/xml/backup_rules.xml`, `data_extraction_rules.xml`), so a restore does not bring one back.

### Forgetting a server

`.forgetServer(serverId)` removes all of a server's keys at once. `ServersController.remove` calls it whenever a server
is taken off this device, from [the rail or a pane](servers-and-sessions.md#leaving-or-removing-a-server) or from
[Settings](settings.md#servers-on-this-device), and deletes the crypto store through `CryptoStores.delete`.

### What is not in it

A server's account id is not a secret. The server hands out `PublicUserProfile.userId` to any authenticated caller who
asks (see its [Users doc](../../RaindropServer/docs/users.md#user-api)). It is kept as `ServerProfile.id` in plain
`AppPrefs`, and is also that server's key in both `AppPrefs` and `SecureStore`, so there is no second id to keep in
step with it.

## `IdentityStore`: the person's identity

[`identity_store.dart`](../lib/core/storage/identity_store.dart) uses the same keystore, under `client.*` keys. They
belong to the person and not to a server, so `forgetServer` never touches them. It holds:

- the root secret, the recovery seed and the time it dates from, and the recovery recipient,
- the authenticator secret,
- this install's id and the app PIN lock,
- `client.device_sync`, below,
- while an [identity replacement](identity.md#replacing-the-identity) is under way, its journal
  (`client.identity_replacement`). It is in the keystore because it holds the old recovery words until every server has
  been seen to, and the new backup codes while a server still lacks the new authenticator.

[Identity](identity.md#what-a-device-holds) lists each key.

`client.device_sync` is this install's [device sync](device-sync.md#who-is-let-in) key and the devices the person
approved to sync with it. It is tied to the root: with another root it starts again. It is JSON with these fields:

| Field | Holds |
|---|---|
| `peers` | The approved devices, with `at`, when each was approved |
| `removed` | Keys that are never let in again |
| `removedAt` | Install id to when that device was last removed |
| `dropped` | Devices [taken off by the vault's word](device-sync.md#two-ways-to-be-out) |
| `issued` | Tickets given out |
| `tickets` | Tickets held |

`removedAt` and `dropped` read as empty from a list stored before they were kept.

## `CloudBackupStore`: the copy that leaves the device

[`cloud_backup_store.dart`](../lib/core/storage/cloud_backup_store.dart) is the one store that syncs off the device on
purpose: a synchronizable keychain item on Apple devices (iCloud Keychain), a Block Store entry on Android, and nothing
on Windows and Linux. It is written only when the person turns the [cloud backup](identity.md#cloud-backup) on, and only
end-to-end encrypted.

## Files

### The search index

The index of messages for [search](messages-chat.md#searching) is not a store of its own. It is in the crypto store,
`<app support>/crypto/raindrop-<serverId>.db`, beside the decrypted message cache and under the same key, and it goes
when that store is deleted. See [End-to-end encryption](crypto.md#searching).

### The layout

The main view's layout is `<app support>/layout.json`, owned by
[`LayoutStore`](../lib/core/layout/layout_store.dart) in `core/layout/`. UI state would normally go in `AppPrefs`. This
is a file because it is meant to be the person's own, to export, copy to another machine and import back. No file means
the default layout, and a corrupt one is moved to `layout.json.bad`. The layout also follows the person's other devices
through the vault ([Device sync](device-sync.md#settings-that-follow)). See [Layout](layout.md#the-file).

### Attachment files

[`AttachmentCache`](../lib/core/storage/attachment_cache.dart) keeps encrypted attachments in the app's cache folder, at
most 512 MB, and removes the least recently used first. It decrypts only what the member opens, into a temporary folder
that is emptied at startup and on exit, and deletes outgoing ciphertext once it is sent. See
[Attachments](attachments.md#on-disk-attachmentcache).

## Related

- [Theming](theming.md): the active theme id and custom themes, both in `AppPrefs`.
- [Servers & sessions](servers-and-sessions.md): the server list in `AppPrefs`, and the live session built from
  `SecureStore`'s token.
- [Connecting to a server](connecting-to-a-server.md): where the fingerprint and token are first written.
