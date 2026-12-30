# End-to-end encryption (crypto core)

Raindrop encrypts messages and calls with **MLS** (RFC 9420), using OpenMLS in Rust. This page covers the
client side: where the Rust code is, how it gets into the app, and the Dart API the rest of the client uses.
The Rust core itself, with every module and byte format, is described in
[RaindropCrypto's docs](../../RaindropCrypto/docs/README.md).

## Contents

- [Status](#status)
- [Layout](#layout)
- [The Dart API](#the-dart-api)
  - [`CryptoEngine` and `MlsCryptoEngine`](#cryptoengine-and-mlscryptoengine)
  - [Errors](#errors)
  - [`CryptoStores`](#cryptostores)
  - [Files and device sync](#files-and-device-sync)
  - [`E2eeApi`](#e2eeapi)
- [Groups](#groups)
  - [Group ids](#group-ids)
  - [Commits](#commits)
  - [Joining, resetting and deleting](#joining-resetting-and-deleting)
  - [Rotating a device's own keys](#rotating-a-devices-own-keys)
  - [Groups run from the start](#groups-run-from-the-start)
  - [Recovering a group](#recovering-a-group)
- [Messages on the device](#messages-on-the-device)
  - [Why there is a message cache](#why-there-is-a-message-cache)
  - [Forgetting on time](#forgetting-on-time)
  - [Searching](#searching)
- [Identity and trust](#identity-and-trust)
  - [Keys and pinning](#keys-and-pinning)
  - [A changed identity key](#a-changed-identity-key)
  - [Attestations](#attestations)
  - [Replacing the identity](#replacing-the-identity)
  - [No key backup](#no-key-backup)
  - [Member profiles](#member-profiles)
- [Setting a device up](#setting-a-device-up)
  - [Activating](#activating)
  - [Where it shows in the app](#where-it-shows-in-the-app)
- [Building](#building)
  - [What the machine needs](#what-the-machine-needs)
  - [The build hook](#the-build-hook)
  - [The camera effects share the library](#the-camera-effects-share-the-library)
  - [Regenerating the bindings](#regenerating-the-bindings)
- [Tests](#tests)
  - [Rust](#rust)
  - [Dart, without a server](#dart-without-a-server)
  - [Running the integration tests](#running-the-integration-tests)
  - [What the integration tests cover](#what-the-integration-tests-cover)

## Status

| Part | State |
|---|---|
| Crypto core, bridge and Dart facade | Done |
| Device identities (sign-in, pairing, recovery, revocation, session binding) | Done and used by the app; see [Identity](identity.md) |
| The server's MLS delivery service and its `E2eeApi` calls | Done |
| Encrypted text messages (`ChannelGroups`, `ChatController`) | Done; see [Messages & chat](messages-chat.md#end-to-end-encryption) |
| Encrypted calls (media keys from the voice channel's group, LiveKit frame encryption) | Done; see [Voice](voice.md#end-to-end-encrypted-calls) |

## Layout

The Rust code has its own top-level folder, `RaindropCrypto/`, apart from the Dart client and the C# server.

| Where | What |
|---|---|
| [`../../RaindropCrypto/crates/raindrop_crypto`](../../RaindropCrypto/crates/raindrop_crypto) | The Rust core: MLS groups, identity keys and device certificates, the recovery key, the encrypted store. No Flutter here. |
| [`../../RaindropCrypto/crates/raindrop_crypto_ffi`](../../RaindropCrypto/crates/raindrop_crypto_ffi) | The flutter_rust_bridge API (`src/api/`) and the generated `frb_generated.rs` |
| [`native/raindrop_crypto_builder`](../native/raindrop_crypto_builder) | A plain Dart package with no Rust in it. Its build hook (`hook/build.dart`) compiles the Rust crate and reports the library for Flutter to bundle. |
| [`lib/core/crypto/bridge/`](../lib/core/crypto/bridge) | Generated Dart bindings, never edited by hand. Only `core/crypto/` and `core/video/camera_effects_engine.dart` import them. |
| [`lib/core/crypto/`](../lib/core/crypto) | The Dart facade: `CryptoEngine`, `MlsCryptoEngine`, `CryptoStores` and the other classes below |

## The Dart API

### `CryptoEngine` and `MlsCryptoEngine`

`CryptoEngine` (`crypto_engine.dart`) is the interface the app codes against. As with `VoiceEngine`, nothing
above `core/crypto/` names a Rust or MLS type. `MlsCryptoEngine` (`mls_crypto_engine.dart`) implements it over
the bridge and turns the bridge's flat structs into sealed classes (`GroupEvent` and its subclasses).

The engine never touches the network. It turns intentions into bytes to deliver, and delivered bytes into
plaintext or group changes.

### Errors

Errors arrive as a `CryptoException` with a `CryptoErrorKind`:

| Kind | Meaning |
|---|---|
| `identityChanged` | A member's identity key changed. The user decides, and it is never resolved silently. The exception carries `userId`, the `pinnedKey` this device trusted and the `presentedKey` they showed. See [A changed identity key](#a-changed-identity-key). |
| `storeLocked` | The store's key is missing or wrong. |
| `backupLocked` | Wrong recovery words or a wrong PIN. The name is older than the failure. |
| `resyncRequired` | The server delivered a commit that claims to be this device's own, and this device does not hold it. Its copy of the group can no longer follow the server's: `resetGroup` and rejoin. |
| `verification` | A signature, certificate or credential did not verify. This also covers a pairing approval the relay sealed itself, and a standalone MLS proposal (refused, not stored). |
| `notFound`, `malformed`, `other` | Everything else |

### `CryptoStores`

`CryptoStores` (`crypto_store.dart`) opens one engine per server.

- The encrypted store is `<app support>/crypto/raindrop-<serverId>.db`.
- Its random 32-byte key is `server.<id>.dbkey` in [`SecureStore`](storage.md).
- A store its key cannot open (no key stored, or `storeLocked`) is unrecoverable, so `open` deletes it and
  starts fresh, because otherwise every launch would fail. The device then has no keys and has to be set up
  again, which makes new ones when it signs in.
- `CryptoStores.initialize()` loads the native library. `main.dart` runs it before `runApp`.
- `CryptoStores.delete` wipes a server's store and key, and `deleteKey` only the key, which leaves the store
  unreadable. `ServersController.remove` uses both, the key first, and tries again at the next start if a step
  failed.

### Files and device sync

- **`AttachmentCipher`** (`attachment_cipher.dart`, implemented by `RustAttachmentCipher` over
  `bridge/api/attachment.dart`) encrypts and decrypts files in the core's `raindrop/attachment/v1` format, each
  under its own key, streaming from path to path. It is separate from `CryptoEngine` because the key belongs to
  the file and not to the session. See [Attachments](attachments.md).
- **`DeviceChannel`** (`device_channel.dart`) and **`SyncedStore`** (`synced_store.dart`) wrap the core's
  [device sync](../../RaindropCrypto/docs/device-sync.md). The first is the Noise channel two of the person's
  devices talk over (`SyncKey`, the daily tag); the second is the store comparison (offer, want, records,
  apply). See [Device sync](device-sync.md).

### `E2eeApi`

`E2eeApi` (`core/network/e2ee_api.dart`) is the typed wrapper over `raindrop.v1.DeviceService` and
`DeliveryService`, reached as `ServerSession.e2eeApi`. Every key, certificate and MLS message is protobuf
`bytes`. It covers:

- **devices**: `registerDevice`, `listDevices`, `revokeDevice`, `sessionChallenge`, `bindSession`
- **the identity**: the vault, the sealed root and recovery authority, waiting recoveries, the authenticator and
  the pairing relay ([Identity](identity.md))
- **groups**: `createGroup`, `groupState`, `submitCommit` (throws `epoch_conflict` when another commit won),
  `putGroupInfo`, `syncGroup(..., generation:)`, `roster`
- **generations**: `groupGeneration`, `resetGroup`, `groupResets` and, for channel managers, `banFromGroup`,
  `unbanFromGroup` and `groupBans`. The event `e2ee.group.reset` and the capability `e2ee.group-reset.v1` go
  with them.
- **key packages**: `uploadKeyPackages`, `keyPackageCount`, `claimKeyPackages`. The engine's key packages are
  `MLSMessage`-wrapped, which the server requires.
- **Welcomes**: `welcomes`, `ackWelcomes`

## Groups

### Group ids

Every channel has one MLS group at a time. `groupIdForChannel(channelId, [generation])` gives its id: the
channel UUID as 16 big-endian bytes, the same as the server's `Guid.ToByteArray(bigEndian: true)`. Generation 0
keeps that id. A replaced group (see [Recovering a group](#recovering-a-group)) adds the generation as 8
big-endian bytes, 24 in all. `channelIdForGroup` reads the channel back from either length.

### Commits

A change to a group (adding or removing devices, rotating keys) produces a `GroupCommit`:

1. Deliver `commit` to the group and `welcome` to the devices it adds.
2. When the server accepts it, call `mergePendingCommit`.
3. If the server answers that another commit won the epoch, or refuses it for permissions, call
   `discardPendingCommit`, process the winning commit, and retry if the change is still needed.
4. If the submit fails in a way that does not say whether the server took it (a timeout, a dropped connection),
   keep the commit pending and settle it by syncing. What the server echoes is merged. If the server has nothing
   past this device's epoch, the commit is discarded. An external join that fails this way is checked against
   the bytes in the server's log.

The server echoing back your own commit also merges it, so either path works. The echo is matched by the
SHA-256 of the commit's bytes, so the server must relay them unchanged. An "own" commit that is not the one
still pending throws `resyncRequired`. Standalone MLS proposals are refused, and this device's own commits clear
the proposal store first.

### Joining, resetting and deleting

- **`joinByExternalCommit(expectedGroupId, groupInfo)`** refuses a group info for another group, and a group
  this device already holds. The join is merged when it returns (`epochAfter` is the epoch already reached). If
  a member fails validation, nothing is left behind.
- **`resetGroup`** drops the MLS state and any pending commit but keeps the cached and held messages, which are
  the only copy of their plaintext. It is used for a resync, a rejoin and a failed join. A message id seen again
  after the rejoin is served from the cache.
- **`deleteGroup`** also deletes that history. It is only for a group that is gone for this device: the device
  was removed from it, or the channel was deleted.

### Rotating a device's own keys

After a message it sent, a device moves its own keys on in that channel's group (`ChannelGroups.rotate`, a
commit with `selfUpdate`), so that somebody who once copied them stops reading new messages. The rule is
[`KeyRotation`](../lib/features/security/controllers/key_rotation.dart): rotate once **7 days** or **500 sent
messages** have passed since this device's last rotation in that channel, whichever comes first, and never more
than once a day. The first message sent in a channel only starts the count, since joining gave the device fresh
keys. Only a device that sends rotates, so an idle device makes no commits.

- It runs in the background after the send (`ChannelGroups._countSent`), so a send never waits for it. One
  rotation per channel runs at a time, and one that fails is tried again after the next message.
- The count is kept per server and channel in `AppPrefs` under `crypto.key_rotations` (a time and a count,
  nothing secret), through `PrefsKeyRotationLog`. If the last rotation is in the future because the clock was put
  back, the count starts again.
- The limits keep it cheap. Every member processes every rotation, and a device further behind than the server's
  commit log (1000 commits) has to rejoin and misses the messages in between. One rotation a day per sending
  device and channel stays far inside that.
- A call rotates the voice channel's keys separately, every 10 minutes ([Voice](voice.md)).

### Groups run from the start

`notifications_binding.dart` watches `channelGroupsProvider(serverId)` for every server, so a server's
`ChannelGroups` runs as soon as the app does and does not wait for a chat to be opened. It uploads this device's
key packages and takes its Welcomes. Before this, a member who had opened nothing had neither: they could not be
added to a new group, and could not read the first message sent to them. It was most visible with a first direct
message.

[Direct channels](channels.md#direct-messages) are not opened by themselves, for a related reason: one that has
just appeared is still being set up by its opener.

### Recovering a group

The server cannot read a commit, so it can hold one that no member can process. `ChannelGroups` handles that in
steps:

1. A device that cannot process a logged commit or a group info resets its copy, keeping its cache, and tries
   once to rejoin from the published group info.
2. If that fails too, it reports the commit or group info (`resetGroup`).
3. The server starts a new **generation** of the channel's group, with a new group id. The reporter creates it
   and the others follow by Welcome or external commit, with every member validated as usual.

Generations are only followed forwards, the server resets once per generation, and `delete_channels` acts as
channel manager. `_catchUp` throws `group_stalled` for a pass that moves nothing. Servers without
`e2ee.group-reset.v1` stay in generation 0. See [Messages & chat](messages-chat.md#end-to-end-encryption).

## Messages on the device

### Why there is a message cache

MLS deletes each epoch's keys once the group moves on, which is what gives it forward secrecy. Ciphertext
fetched again later can no longer be decrypted. So `receiveMessage` writes every decrypted message into the
encrypted store, and history is read from there (`cachedMessages`). The cache is the only copy of the plaintext.

A device cannot decrypt its own ciphertext, so its own messages go in through `rememberSent`. That call is given
the exact bytes the server stores and other devices receive. Their hash is kept like that of a message read, and
the core refuses bytes that are not an application message of the group.

A message handed over by another of the person's devices goes into the same cache, marked as that device's word.
`receiveMessage` still reads it once with MLS while it can. `CryptoEngine.lastReceived` says when the newest
message this device read or sent itself in a group was sent, and does not count the ones handed over. See
[Device sync](device-sync.md).

### Forgetting on time

A channel's messages can [disappear](messages-chat.md#disappearing-messages). The engine has these methods for it:

- `setMessageExpiry(group, messageId, expiresAt)` records when a cached message, or an update, goes.
  `ChannelGroups` calls it for every message it decrypts, sends (`rememberSent`) or reads while catching up.
- `forgetExpiredMessages(now)` erases every cached message whose time has come, with its search entry.
- `forgetMessagesSentBefore(cutoff)` erases every one sent before a date, for the "Keep messages" setting.
- `hasMessages()` says whether the store holds any message, cached or held. A device with none takes a shorter
  "Keep messages" from another device without asking
  ([Device sync](device-sync.md#nothing-is-erased-without-asking)).

Both erasing calls return how many went. `MessageJanitor` runs them.

### Searching

The index is in the same SQLCipher file as the message cache (`rd_search`, with a queue and side tables; see the
core's [local store](../../RaindropCrypto/docs/local-store.md#the-search-index)). The core queues every message
that enters the cache. It cannot read payloads, so the app reads them for it:

- `searchPending({limit = 200})` returns queued `DecryptedMessage`s.
- `indexForSearch(entries)` takes `SearchEntry` values and removes those messages from the queue. An entry is
  `SearchEntry.message` (text and file names), `.edit` (with the message it is for) or `.nothing`.
- `search(query, channelIds:, limit: 50, offset: 0)` returns `SearchHit`s for the channels given, newest first.
  Each has the channel id, message id, author, time, and a snippet with matches between U+0001 and U+0002.

`MessageSearch.catchUp` (`features/search/controllers/message_search.dart`) drives the first two just before each
search. It first forgets expired messages, and it indexes nothing for a message the chat hides as
[unproven](#attestations). `forgetMessage` and `deleteGroup` also take what they delete out of the index. The
user-facing side is in [Messages & chat](messages-chat.md#searching).

## Identity and trust

### Keys and pinning

Each user has an Ed25519 identity key. It signs a certificate for each of their devices, and that certificate
travels in the device's MLS credential.

Every member of every group is checked: the certificate must verify, and the identity key must match the one
pinned for that user. A user seen for the first time is pinned there and then (trust on first use). A user whose
key changed is refused with `identityChanged`. `safetyNumber` gives the 60 digits two users compare.

### A changed identity key

The member's messages are held (`rd_held_messages`) until the key is accepted. A commit of theirs is refused,
which leaves the group. The core records both persistently.

- `pendingIdentityChanges()` lists each `PendingIdentityChange` (user, `pinnedKey`, `presentedKey`, held message
  count, groups held and left) from the encrypted store, so it is complete after a restart.
- `ChannelGroups.decryptOrHeld` tells a held message from an undecryptable one.
- `announcePendingIdentityChanges` raises the pending ones again after a restart.
- `acceptChangedIdentity(userId, presentedKey)` pins the key, releases the held messages and rejoins the channels
  the change took this device out of.

The UI is `identity_changes.dart` (`pendingIdentityChangesProvider`), `IdentityChangeBanner` above the chat and,
for each key, [the dialog](#where-it-shows-in-the-app).

### Attestations

`signMessageAttestation` signs what this device sends, and `signMessageAttestationV2` signs a message that
carries files. `verifyMessageAttestation` checks another device's signature against
`DecryptedMessage.senderCertificate`. `isUnproven` (`message_proof.dart`) uses it to decide which messages are
hidden because they could not be reported ([Messages & chat](messages-chat.md#end-to-end-encryption)).

### Replacing the identity

`MlsCryptoEngine` passes through the core's staged identity. Only `retiredMembers` is also on the `CryptoEngine`
interface.

- `stageIdentityFromRoot` prepares a new device key and certificate beside the current ones.
- `signAuthChallengeStaged` signs in as the staged identity.
- `commitStagedIdentity` makes it the device's own. Cached messages and pins stay; every group's MLS state goes,
  to be rejoined.
- `retiredMembers(groupId)` lists the leaves of the person's old devices still in a group: their own user id
  under any identity key but this device's, so a newly paired device knows them too. `ChannelGroups` removes them
  right after joining.

`IdentityCrypto` adds `recipientFromWords`, `authorityLookupId`, `newRecoveryAuthority`, `signReplacement`
(`backupLocked` when the words are not the ones the authority was sealed for) and `identityKey(root, serverKey)`.
`NewRecoveryKey` carries the `recipient`. See [Identity](identity.md#replacing-the-identity).

### No key backup

The device does not keep the account's identity secret. The engine no longer seals or restores a per-server
backup, or links a device: `SealedKeyBackup`, `DeviceLinkCode` and their engine methods are gone. A new device
gets the identity from the person's root secret, by pairing or the recovery words, when it signs in. See
[Identity](identity.md).

### Member profiles

`IdentityCrypto.profileKey(root, serverKey)` derives the key a person seals their profile under (HKDF, context
`raindrop/root/profile-key/v1\n`). It is the same on every paired device. `sealProfile` and `openProfile` make
and read RaindropCrypto's `RDPF` blob, bound to the owner's user id. A wrong key, a wrong owner or a changed blob
is a `CryptoException` of kind `verification`.

`CryptoEngine.rememberProfileKey(userId, key)` keeps another member's key and returns true when it is new;
`profileKey(userId)` reads it. `ChannelGroups.decryptOrHeld` calls the first only for a text or files message
whose sender MLS proves, and announces it on `profileKeysLearned`. See
[Members & presence](members-presence.md#profiles).

## Setting a device up

The code is in `features/security/`. There is little to set up, because a session only exists once this device
has signed in with its key (`signInWithDevice`, see [Identity](identity.md)). Signing in made the keys, certified
them with the identity derived from the person's root, and registered the device.

`deviceSetupProvider(serverId)` (`DeviceSetupController`) runs whenever a session exists, and rebuilds with it.
It confirms that the server agrees, and brings the person's vault on this server up to date. The server side is
[`../../RaindropServer/docs/e2ee.md`](../../RaindropServer/docs/e2ee.md).

| State | Meaning | UI |
|---|---|---|
| `DeviceSetupUnsupported` | The server lacks `e2ee.devices.v1` (or there is no session) | nothing |
| `DeviceSetupReady` | Keys present, device registered, session bound | normal shell |
| `DeviceSetupReplaced` | This device was revoked, its identity no longer belongs to the account, or the store was lost under a stored session | "Set up again", which wipes the local store and signs in again |

### Activating

Activating is `registerDevice`, then binding with a signed challenge. It runs **one at a time per session token**
(`_activations`). The server keeps one outstanding challenge per session, so two interleaved activations would
replace each other's nonce and both binds would fail (`invalid_signature`, then `no_challenge`).

`registerDevice` only re-confirms this session's own device. The server refuses any other certificate
(`certificate_mismatch`) and answers `device_exists` for a revoked one, which is how a removed device finds out.
`identity_mismatch` means the account has another identity now. A new device is never added this way: it signs in.

Once the device is ready, the rest runs in the background, in this order:

1. The vault is synced.
2. The authenticator this device holds is enrolled on a server that does not have it yet.
3. The account's recovery authority is set up, so that the identity can be replaced there one day.
4. A lost device still to be cut off on this server is removed.

### Where it shows in the app

**Server settings > Encryption** (`EncryptionSettingsSection`, for that server; see
[Settings](settings.md#serversettingsscreen)) shows:

- this device and the identity fingerprint
- the account's devices, each other one removable
- the changed keys waiting for a decision, each a `PendingIdentityChangeTile` that opens the dialog

**The identity-change dialog** (`identity_change_dialog.dart`) shows the safety number for the key trusted until
now beside the one for the new key. It flags the key the server lists for the user when that disagrees with the
one presented. "Accept new key" calls `acceptChangedIdentity`; "Not now" leaves the change pending.

**Forgetting a server** closes its engine (`cryptoEngineProvider`) before deleting the store, because Windows
will not delete an open file. `MlsCryptoEngine.dispose` is idempotent for that reason.

## Building

### What the machine needs

- `rustup`, on `PATH`. Homebrew's `rustup` is keg-only:
  `export PATH=/opt/homebrew/opt/rustup/bin:$PATH`.
- The pinned Rust toolchain. `RaindropCrypto/crates/raindrop_crypto_ffi/rust-toolchain.toml` pins an exact
  channel (1.99.1, which `native_toolchain_rust` requires) and every target the client ships: Apple silicon
  macOS, iOS device and simulator, the three Android ABIs, and x86_64 and aarch64 for both Linux and Windows
  msvc. Run `rustup toolchain install` inside that folder once. It installs the toolchain and all the targets, so
  Android needs no `rustup target add`. Only builds started inside that folder see the pin: RaindropCrypto's own
  CI and `cargo` at its workspace root still use stable.

There is no CocoaPods and no cargokit (archived, and without Swift Package Manager support). Every iOS and macOS
plugin is Swift Package Manager.

### The build hook

`flutter build`, `flutter run` and `flutter test` compile the Rust crate on their own, for every target including
Android, through `native/raindrop_crypto_builder/hook/build.dart` (`flutter_rust_bridge_hooks` 2.13.0 over
`native_toolchain_rust`; build hooks are stable since Flutter 3.38). The first build takes a few minutes, mostly
SQLCipher and OpenMLS.

Flutter bundles the library the hook reports, and flutter_rust_bridge's loader opens it by name:

| Platform | Library |
|---|---|
| iOS, macOS | `raindrop_crypto_ffi.framework` |
| Android, Linux | `libraindrop_crypto_ffi.so` |
| Windows | `raindrop_crypto_ffi.dll` |

Hooks run with a filtered environment (`PATH`, `HOME`, `LOCALAPPDATA`, `TEMP`, `ANDROID_HOME`, `LIBCLANG_PATH`
and a few more), so the hook sets what the build needs itself.

**Windows**

- `CARGO_TARGET_DIR=%LOCALAPPDATA%\rdcargo`, to keep OpenSSL's build tree under the 260-character path limit.
- `OPENSSL_RUST_USE_NASM=0` on ARM64.
- Strawberry Perl, NASM and, on ARM64, clang reach the build only through `PATH`. `OPENSSL_SRC_PERL` does not.

**iOS and macOS**

- The app's deployment target (`IPHONEOS_DEPLOYMENT_TARGET` / `MACOSX_DEPLOYMENT_TARGET`, from Flutter's build
  config). Without it Rust links for iOS 10, which leaves SQLCipher's `___chkstk_darwin` undefined and makes `ld`
  warn.
- `CARGO_PROFILE_RELEASE_DEBUG=line-tables-only`, since without line tables `dsymutil` warns "no debug symbols".
- The hook refuses an x86_64 macOS build: the Mac app is Apple silicon only.

### The camera effects share the library

`raindrop_crypto_ffi` depends on `raindrop_video`, so one build hook, one codegen and one library serve both. The
two share nothing else, and `raindrop_video` holds no key material. That is why
`core/video/camera_effects_engine.dart` is the only file outside `core/crypto/` allowed to import the bridge. See
[Voice](voice.md#camera-effects) and
[RaindropCrypto's camera-effects doc](../../RaindropCrypto/docs/video-effects.md).

### Regenerating the bindings

After changing anything under `raindrop_crypto_ffi/src/api/`, regenerate the bindings from `RaindropClient/`:

```bash
flutter_rust_bridge_codegen generate
```

The `flutter_rust_bridge` Dart package, the Rust crate's `flutter_rust_bridge` dependency and the installed
codegen must all be exactly **2.13.0**. The generated Dart avoids `freezed`, which is why the bridge types are
flat structs with a `kind` enum and not data-carrying enums. So there is still no `build_runner` step.

## Tests

### Rust

`cd ../RaindropCrypto && cargo test` covers:

- the encrypted store (wrong key refused, no plaintext on disk)
- the search index (queueing, matching, edits, and that a deleted or edited-away word is not found)
- certificates and safety numbers
- recovery-key words
- the recovery authority (sealing, opening, the signature) and the staged identity: committing it keeps the
  history and leaves the groups, and a join lets only this person's own old devices pass, also on a device that
  never knew their key
- profile sealing (the key per server, the owner and key binding) and the profile keys of other members
- device sync: the log, the comparing steps, deletions, the Noise channel, and a paired device reading history
  with real MLS (`tests/device_sync.rs`)
- multi-device scenarios: add, external join, removal, commit races, restart, a store that still holds the old
  identity and link secrets cleaned on opening, an impostor refused, a changed key held, a commit from one
  refused, a standalone proposal refused

### Dart, without a server

Tests that need the real library skip themselves until it is built with `cargo build -p raindrop_crypto_ffi` in
`RaindropCrypto/`: the facade, file encryption, device sync, erasing a server and the camera effects. CI builds
it; see [CI & releases](ci-and-releases.md#the-rust-library-for-the-tests).

- **The facade** (`test/core/crypto/mls_crypto_engine_test.dart`) runs against the real library, including
  `resetGroup` versus `deleteGroup`, `joinByExternalCommit`'s checks and pending identity changes.
- **`ChannelGroups`**, against fakes:
  - `test/features/security/channel_groups_test.dart` and `channel_group_generations_test.dart` cover recovery,
    settling and generations. They also check that this person's retired devices are removed before anything is
    sent, and that nothing is sent while they cannot be removed.
  - `channel_messages_test.dart` covers reading messages in order, from their real author, and not once deleted,
    edits and reactions included. It also checks that a profile key is kept only from a text or files message its
    proven sender wrote.
- **When to rotate keys** (`test/features/security/key_rotation_test.dart`).
- **The safety-number dialog** (`identity_change_dialog_test.dart`), with the server's stated reason for a changed
  key.
- **The camera effects' C ABI** (`test/core/video/camera_effects_test.dart`) calls the per-frame function *by
  address*, with padded strides in real native memory, the way a capture pipeline does. No type system checks the
  C signature the platform code copies against the one Rust exports, and this is the one place it is checked. It
  opens a real effects handle, waits for the first mask, asserts the frame really changed, and then that a
  destroyed handle leaves it alone.

### Running the integration tests

`test/integration/` runs the real Rust core against a real RaindropServer:

```bash
RAINDROP_TEST_SERVER=localhost:5097 flutter test test/integration
```

- `tool/integration_test.sh` runs them against a throwaway server on the test server (`TEST_HOST` in
  `../RaindropServer/deploy.local.env`, or `--host` and `--user`): it builds `ServerCli` from
  `../RaindropServer` as it is on disk, starts it there on port 5097 behind an SSH tunnel, with a new SQLite
  database for every test file, and removes it afterwards. It needs a key login but no `sudo`, and leaves the
  server installed there alone. Name test files to run only those.
- They skip themselves unless `RAINDROP_TEST_SERVER=host:port` names a server and the Rust library is built
  (`cargo build -p raindrop_crypto_ffi` in `RaindropCrypto/`). The helper looks for the macOS library
  (`libraindrop_crypto_ffi.dylib`), so today they run on a Mac only.
- Every test signs its people up the way the app does, through `test/integration/support/sign_up.dart` (`signUp`,
  `signUpIn`, `newPerson`, `loadCrypto`, `integrationSkip`). Its `encryptSigned` attests a message as the app
  does, or readers would hide it.
- `roles_test.dart`, `e2ee_reports_test.dart`, `e2ee_attachments_test.dart`, `pins_layout_test.dart` and
  `direct_messages_test.dart` each need a fresh database, since they rely on the first account to register owning
  the server.
- All of them run in parallel against that one server, where by default everybody can see every channel, so they
  only assert about their own channels.
- The recovery-wait case also needs `RAINDROP_TEST_SHORT_RECOVERY=1` and a server whose `raindrop.json` sets
  `users.recoveryWaitDays` to seconds' worth (`0.0002` is about 17 s).
- `reclaim_test.dart` takes an account back with a claim code typed into the server's console. It needs the server
  started as `tail -f <commands> | dotnet ServerCli.dll > <log>`, and `RAINDROP_TEST_CONSOLE=<commands>` and
  `RAINDROP_TEST_CONSOLE_LOG=<log>`.

### What the integration tests cover

**Devices** (`e2ee_devices_test.dart`)

- the first device establishing the identity
- session binding, and a signature from the wrong key
- an impostor certificate
- a second device of the same person signing in for itself, and a certificate for another device refused when sent
  through the first device's session
- revocation ending the device's session

**Delivery** (`e2ee_delivery_test.dart`)

- group creation, and a duplicate refused
- the roster, key packages uploaded and claimed
- an add with its Welcome delivered and acknowledged
- an external join, and every member syncing to the same epoch and key
- a fork race, where the losing commit gets `epoch_conflict`
- a stale group info, a commit for the wrong group, and garbage input
- a revoked device leaving the roster and becoming unclaimable

**Encrypted messages** (`e2ee_messages_test.dart`), with the app's own `ChannelGroups` and message API

- plaintext refused
- the first message creating the group and adding members through key packages and Welcomes
- everyone decrypting it, and the sender reading its own from the cache
- a late joiner seeing placeholders for earlier messages
- a revoked device reconciled out of the group
- a ciphertext from too old an epoch refused
- deletion leaving a tombstone without the ciphertext

After running it, grep the server's database files for the test's secret: it must not appear.

**Call keys** (`e2ee_voice_test.dart`)

- every member of a voice channel's group deriving the same media key and slot
- a different exporter label giving a different key
- a rotation moving everyone to a new key, with `epochChanges` firing
- a revoked device reconciled out, and the key moving on without it

**The others**

| Test | Covers |
|---|---|
| `e2ee_group_reset_test.dart` | A group nobody can follow replaced by a new generation, and the others following it |
| `e2ee_missed_messages_test.dart` | More than a page of unread messages, and messages sent across several group changes, all read by a device that was away |
| `e2ee_updates_test.dart` | Edits and reactions read by the other members and by a device that was away, mentions surviving the round trip, and search finding what was read but not an edited-away or deleted word |
| `e2ee_reports_test.dart` | The Dart attestation and the C# verification agreeing byte for byte with non-ASCII text, altered text refused, unsigned and badly signed messages hidden from the reader, and only the server's administrators able to list reports |
| `e2ee_attachments_test.dart` | Files encrypted end to end, uploaded in chunks, sent in a `files` message, downloaded and reported ([Attachments](attachments.md)) |
| `disappearing_test.dart` | A channel's timer, a message sent under it carrying its time, and the device that read it forgetting it then |
| `identity_replacement_test.dart` | An owner's identity replaced, with a thief sharing the root, a contact and the owner's other device on the server ([Identity](identity.md#tests)) |
