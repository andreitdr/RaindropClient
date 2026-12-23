# Storage

Folder: [`lib/core/storage/`](../lib/core/storage/). Two stores, split strictly by sensitivity — this
is the one rule to keep straight when adding any new piece of persisted state.

## `AppPrefs` — plain, non-sensitive settings

[`app_prefs.dart`](../lib/core/storage/app_prefs.dart) wraps `SharedPreferences`. Holds:

| Key | Holds |
|---|---|
| `settings.active_theme_id` | The selected theme id (`activeThemeId`) — `"system"` (`kSystemThemeId`), a built-in id, or a custom theme's generated id |
| `themes.custom` | User-created themes, as a raw JSON array (`customThemesJson`) |
| `settings.last_server_id` | Which server was last active (`lastServerId`), restored on cold start |
| `servers.list` | The connected-servers list, as a raw JSON array (`serverProfilesJson`) |
| `servers.to_erase` | Account ids taken off the device whose store and keys are not yet all erased (`serversToErase`); written before the server leaves the list, cleared when done (or once a new store is open), and finished at the next start or when the store is next opened |
| `voice.settings` | Voice preferences as a raw JSON map (`voiceSettingsJson`): output volume, devices, audio processing, and whether this client is muted/deafened — see [Voice](voice.md) |
| `voice.member_audio` | Per-member volume, local mute, hidden camera and share volume (`screenVolume`; absent in what older builds wrote, which reads as 1.0), as a raw JSON map keyed `serverId/userId` (`memberAudioJson`); members left at the default are not stored. The key kept its name when per-member *audio* became per-member *media* — renaming it would silently throw away every volume anybody had set |
| `settings.background` | What Raindrop does when it is not in front, as a raw JSON map (`backgroundSettingsJson`): `keepRunningWhenClosed` (desktop) and `showCallOutsideApp` (phones), both true by default; a missing or mistyped value reads as the default, so a setting added later starts on — see [Settings](settings.md#background) |
| `chat.send_typing` | Whether others are told when this person is writing (`sendTyping`), true by default — see [Settings](settings.md#chat) |
| `crypto.key_rotations` | When this device last rotated its keys in each channel's group and how many messages it sent there since, as raw JSON keyed `serverId/channelId` (`keyRotations`, `setKeyRotation`) — see [Crypto](crypto.md#rotating-a-devices-own-keys) |

Deliberately format-agnostic: `customThemesJson` and `serverProfilesJson` return raw
`List<Map<String, dynamic>>` rather than `AppThemeDefinition`/`ServerProfile`, so this storage layer
never has to import a domain model from a feature. Callers ([`ThemeCatalogController`](theming.md),
[`ServersController`](servers-and-sessions.md)) do the `fromJson`/`toJson` conversion themselves.

Loaded once in `main.dart` before `runApp` and handed to the widget tree via `appPrefsProvider` — see
[Architecture overview](architecture-overview.md#load-before-runapp-pattern).

## `SecureStore` — everything that must never leak

[`secure_store.dart`](../lib/core/storage/secure_store.dart) wraps `flutter_secure_storage`, backed by
Keychain (macOS/iOS), Credential Manager (Windows), libsecret (Linux), and Keystore (Android). Holds,
per server id:

- `server.<id>.fingerprint` — the pinned TLS fingerprint (see [Network layer](network-layer.md#certificatepinner-trust-on-first-use)).
- `server.<id>.identity` — the pinned server identity key, base64 (see [Network layer](network-layer.md#servertrust-following-a-certificate-change)).
- `server.<id>.token` — the session bearer token.
- `server.<id>.dbkey` — the random 32-byte key for that server's encrypted crypto store
  (`<app support>/crypto/raindrop-<id>.db`, SQLCipher). The store holds the device's private keys, MLS
  state and decrypted messages; see [End-to-end encryption](crypto.md). If the key is lost while the
  file survives (an Android backup restored onto a new install, a keychain reset), the file can never
  be opened again, so `CryptoStores.open` discards it and starts a fresh store; the device then signs
  in as a new device of the same account. Android excludes `files/crypto/` from backups and device transfers
  (`res/xml/backup_rules.xml`, `data_extraction_rules.xml`) so a restore does not bring one back.

`.forgetServer(serverId)` removes them all at once (and `ServersController.remove` also deletes the
crypto store itself through `CryptoStores.delete`) — called whenever a server is removed from
`ServersController` (see [Servers & sessions](servers-and-sessions.md)) or when
[settings](settings.md#servers-on-this-device) drops a connected server.

## `IdentityStore` — the person's identity

[`identity_store.dart`](../lib/core/storage/identity_store.dart), the same keystore under `client.*`
keys: the root secret, the recovery seed and the time it dates from, the recovery recipient, the authenticator secret, this install's
id, the app-PIN lock and, while one is under way, the journal of an
[identity replacement](identity.md#replacing-the-identity) (`client.identity_replacement`, in the keystore
because it holds the old recovery words until every server has been seen to, and the new backup codes while a server still lacks the new authenticator). They belong to the person, not to a server, so `forgetServer` never touches them. See
[Identity](identity.md#what-a-device-holds).

`client.device_sync` is this install's [device sync](device-sync.md#who-is-let-in) key and the devices the person
approved to sync with it, tied to the root (with another root it starts again). JSON: `peers` (with `at`, when each was
approved), `removed` (keys never let in again), `removedAt` (install id to when it was last removed), `dropped`
([taken off by the vault's word](device-sync.md#two-ways-to-be-out)), `issued` (tickets given out) and `tickets` (held).
`removedAt` and `dropped` are read as empty from a list stored before they were kept.

`AppPrefs` holds the related, non-secret keys: `identity.vault` (the merged vault — addresses,
public keys, device names), `identity.hidden_servers` (servers removed from this device, so the vault
does not restore them), `identity.declined_removals` and `identity.declined_keep_days_at` (what the person said no to
when the vault [would have erased messages here](device-sync.md#nothing-is-erased-without-asking), by when it was said),
`identity.device_name`, `identity.device_sync_times` (when each other device was last the same as this one), and for recovery `identity.recovery_words_set_at`,
`identity.recovery_checked_at`, `identity.recovery_waits` and `identity.acknowledged_recoveries`, and
`identity.lost_device_pending` (what is left of [cutting off a lost device](identity.md#i-lost-a-device); no
secret) and `identity.replacedAt` (when this device last replaced the identity, so that turning the cloud
backup on can say so).

## `CloudBackupStore` — the opt-in copy that leaves the device

[`cloud_backup_store.dart`](../lib/core/storage/cloud_backup_store.dart): the one thing written to
storage that syncs off the device on purpose — a synchronizable keychain item on Apple devices
(iCloud Keychain), a Block Store entry on Android, nothing on Windows and Linux. Only when the person
turns the [cloud backup](identity.md#cloud-backup) on, and only end-to-end encrypted.

## What's *not* in `SecureStore`

A server's account **id is not a secret** — the server hands out `PublicUserProfile.userId` to
any authenticated caller who asks (see the server's
[Users doc](../../RaindropServer/docs/users.md#user-api)). So it lives as `ServerProfile.id` in plain
`AppPrefs`, and doubles as that server's storage namespace key for both `AppPrefs` and `SecureStore` —
there's no second synthetic id anywhere that needs to be kept in sync with it.

## The search index

The index of messages for [search](messages-chat.md#searching) is not a store of its own. It is in the
crypto store, the SQLCipher file `<app support>/crypto/raindrop-<serverId>.db` beside the decrypted message
cache, under the same key, and it goes when that store is deleted. See [End-to-end
encryption](crypto.md#searching).

## Attachment files

The main view's **layout** is a file too: `<app support>/layout.json`, owned by
[`LayoutStore`](../lib/core/layout/layout_store.dart) in `core/layout/`. It is UI state, which would
normally mean `AppPrefs`, but it is kept as a file because it is meant to be the user's own —
exported, copied to another machine, imported back. No file means the default layout; a corrupt one is
moved to `layout.json.bad`. It also follows the person's other devices through the vault
([Device sync](device-sync.md#settings-that-follow)). See [Layout](layout.md#the-file).

Not preferences and not secrets, so neither of the above: [`AttachmentCache`](../lib/core/storage/attachment_cache.dart)
keeps encrypted attachments in the app's cache folder (at most 512 MB, least recently used first out),
decrypts only what the member opens into a temporary folder that is emptied at startup and on exit, and
deletes outgoing ciphertext once it is sent. See [Attachments](attachments.md#on-disk-attachmentcache).

## Rule of thumb for new state

| If it's... | It goes in... |
|---|---|
| A GUID, a pinned fingerprint, a session token — anything that authenticates or identifies a device to a server | `SecureStore` |
| UI preference, theme data, "which server was open last", the server list itself | `AppPrefs` |

## Related

- [Theming](theming.md) — the active theme id and custom themes, both in `AppPrefs`.
- [Servers & sessions](servers-and-sessions.md) — the server list in `AppPrefs`, the live session built
  from `SecureStore`'s token.
- [Connecting to a server](connecting-to-a-server.md) — where the fingerprint and token are first written.
