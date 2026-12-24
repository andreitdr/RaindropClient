# End-to-end encryption (crypto core)

Raindrop's end-to-end encryption uses **MLS** (RFC 9420) through OpenMLS, in Rust. This page covers
the client side: where the Rust code is, how it gets into the app, and the Dart API the rest of the
client uses. For the Rust core itself — every module, the byte formats, what's implemented — see
[RaindropCrypto's own wiki](../../RaindropCrypto/docs/README.md).

**Status:**

| Part | State |
|---|---|
| Crypto core, bridge and Dart facade | Done |
| Device identities (sign-in, pairing, recovery, revocation, session binding) | Done and wired into the app; see [Identity](identity.md) |
| Server's MLS delivery service, and its `E2eeApi` calls | Done |
| Encrypted text messages (`ChannelGroups`, `ChatController`) | Done — see [Messages & chat](messages-chat.md#end-to-end-encryption) |
| Encrypted calls (media keys from the voice channel's group, LiveKit frame encryption) | Done — see [Voice](voice.md#end-to-end-encrypted-calls) |

## Layout

| Where | What |
|---|---|
| [`../../RaindropCrypto/crates/raindrop_crypto`](../../RaindropCrypto/crates/raindrop_crypto) | The Rust core: MLS groups, identity keys and device certificates, the recovery key, the encrypted store. No Flutter here. |
| [`../../RaindropCrypto/crates/raindrop_crypto_ffi`](../../RaindropCrypto/crates/raindrop_crypto_ffi) | The flutter_rust_bridge API (`src/api/`), plus the generated `frb_generated.rs` |
| [`native/raindrop_crypto_builder`](../native/raindrop_crypto_builder) | A plain Dart package whose build hook (`hook/build.dart`) compiles the Rust crate during `flutter build` / `run` / `test` and reports the library for Flutter to bundle. No Rust here. |
| [`lib/core/crypto/bridge/`](../lib/core/crypto/bridge) | Generated Dart bindings. Never edit by hand, and the only importers are `core/crypto/` and `core/video/camera_effects_engine.dart`. |
| [`lib/core/crypto/`](../lib/core/crypto) | The Dart facade: `CryptoEngine`, `MlsCryptoEngine` and `CryptoStores` |

The Rust code lives in its own top-level folder, `RaindropCrypto/`, kept apart from the Dart client
and the C# server.

## The Dart API

- **`CryptoEngine`** (`crypto_engine.dart`) is the interface the app codes against. Like
  `VoiceEngine`, nothing above `core/crypto/` names a Rust or MLS type. Errors arrive as
  `CryptoException` with a `CryptoErrorKind`:
  - `identityChanged` is a trust decision for the user. It carries `userId`, the `pinnedKey` this
    device trusted and the `presentedKey` they showed, and is never resolved silently. See
    [Identity and trust](#identity-and-trust).
  - `storeLocked` means a missing or wrong store key.
  - `backupLocked` means wrong recovery words or a wrong PIN (the name is older than the failure).
  - `resyncRequired` means the server delivered a commit claiming to be this device's own that it
    does not hold. Its copy of the group can no longer follow the server's: `resetGroup` and rejoin.
  - `verification` also covers a pairing approval the relay sealed itself, and a standalone
    MLS proposal (refused, not stored).
- **`MlsCryptoEngine`** (`mls_crypto_engine.dart`) implements it over the bridge and turns the
  bridge's flat structs into sealed classes (`GroupEvent` and its subclasses).
- **`CryptoStores`** (`crypto_store.dart`) opens one engine per server:
  - The encrypted store is `<app support>/crypto/raindrop-<serverId>.db`.
  - Its random 32-byte key is `server.<id>.dbkey` in [`SecureStore`](storage.md).
  - A store its key cannot open (no key stored, or `storeLocked`) is unrecoverable, so `open` deletes
    it and starts fresh instead of failing on every launch. The device then has no keys and shows
    setup (link or recovery words).
  - `CryptoStores.initialize()` loads the native library and runs in `main.dart` before `runApp`.
  - `CryptoStores.delete` wipes a server's store and key. `ServersController.remove` calls it.
- **`DeviceChannel`** (`device_channel.dart`) and **`SyncedStore`** (`synced_store.dart`) wrap the core's
  [device sync](../../RaindropCrypto/docs/device-sync.md): the Noise channel two of the person's devices talk over
  (`SyncKey`, the daily tag), and the store comparison (offer, want, records, apply). `CryptoEngine.lastReceived`
  is when the newest message this device read itself in a group was sent. See [Device sync](device-sync.md).
- **`AttachmentCipher`** (`attachment_cipher.dart`, implemented by `RustAttachmentCipher` over
  `bridge/api/attachment.dart`) encrypts and decrypts files in the core's `raindrop/attachment/v1`
  format, each under its own key, streaming from path to path. It is separate from `CryptoEngine`
  because a file's key is its own rather than the session's. `signMessageAttestationV2` on the engine
  signs a message that carries files. See [Attachments](attachments.md).
- **`groupIdForChannel(channelId, [generation])`**: every channel has one MLS group at a time, whose
  id is the channel UUID as 16 big-endian bytes, the same as the server's
  `Guid.ToByteArray(bigEndian: true)`. Generation 0 keeps that id; a replaced group (see
  [Recovering a group](#recovering-a-group)) adds the generation as 8 big-endian bytes, 24 in all.
  `channelIdForGroup` reads it back for either length.
- **`joinByExternalCommit(expectedGroupId, groupInfo)`** refuses a group info for another group and a
  group this device already holds. The join is merged when it returns (`epochAfter` is the epoch
  already reached); if a member fails validation nothing is left behind.
- **`resetGroup` and `deleteGroup`.** `resetGroup` drops the MLS state and any pending commit but keeps
  the cached and held messages, the only copy of their plaintext. It is the path for a resync, a
  rejoin and a failed join; a message id seen again after the rejoin is served from the cache.
  `deleteGroup` also deletes that history, and only a group that is gone for this device (removed from
  it, or the channel deleted) takes it.
- **`pendingIdentityChanges()`** lists each `PendingIdentityChange` (user, `pinnedKey`,
  `presentedKey`, held message count, groups held and left) from the encrypted store, so it is
  complete after a restart.

- **Searching** (`searchPending`, `indexForSearch`, `search`): see [Searching](#searching).

The engine never touches the network. It turns intentions into bytes to deliver, and delivered bytes
into plaintext or group changes.

### Commits

A change to a group (adding or removing devices, rotating keys) produces a `GroupCommit`:

1. Deliver `commit` to the group and `welcome` to the devices it adds.
2. When the server accepts it, call `mergePendingCommit`.
3. If the server answers that another commit won the epoch (or refuses it for permissions), call
   `discardPendingCommit`, process the winning commit, and retry if the change is still needed.
4. If the submit fails in a way that does not say whether the server took it (a timeout, a dropped
   connection), keep the commit pending and settle it by syncing: what the server echoes merges, and
   if it has nothing past this device's epoch the commit is discarded. An external join that fails
   this way is checked against the bytes in the server's log.

The server echoing back your own commit also merges it, so either path works. The echo is matched by
the SHA-256 of the commit's bytes (so the server must relay them unchanged): an "own" commit that is
not the one still pending throws `resyncRequired`. Standalone MLS proposals are refused, and this
device's own commits clear the proposal store first.

### Rotating a device's own keys

After a message it sent, a device moves its own keys on in that channel's group (`ChannelGroups.rotate`,
a commit with `selfUpdate`), so that somebody who once copied them stops reading new messages. The rule is
[`KeyRotation`](../lib/features/security/controllers/key_rotation.dart): rotate once **7 days** or **500
sent messages** have passed since this device's last rotation in that channel, whichever comes first, and
**never more than once a day**. The first message sent in a channel only starts the count, since joining
gave the device fresh keys. Only a device that sends rotates, so an idle device makes no commits.

- It runs in the background after the send (`ChannelGroups._countSent`): a send never waits for it, one
  rotation per channel runs at a time, and one that fails is tried again after the next message.
- The count is kept per server and channel in `AppPrefs` under `crypto.key_rotations` (a time and a
  count, nothing secret), through `PrefsKeyRotationLog`. A last rotation in the future (the clock was put
  back) starts the count again.
- The limits keep it cheap. Every rotation is a commit every member processes, and a device further
  behind than the server's commit log (1000 commits) has to rejoin and misses the messages in between.
  One rotation a day per sending device and channel stays far inside that.
- This is separate from the voice channel's rotation every 10 minutes during a call
  ([Voice](voice.md)).

### Why there is a message cache

MLS deletes each epoch's keys once the group moves on; that is what forward secrecy means. Ciphertext
fetched again from the server later can no longer be decrypted. `receiveMessage` therefore writes every
decrypted message into the encrypted store, and history is read from there (`cachedMessages`). The
cache is the only copy of the plaintext. Your own messages go in through `rememberSent`, because a
device cannot decrypt its own ciphertext; it is given that ciphertext (the exact bytes the server stores and
other devices receive), whose hash is kept like that of a message read, and the core refuses bytes that are not an
application message of the group.

A message another of the person's devices handed over is the cache too, marked as that device's word. See
[Device sync](device-sync.md); `receiveMessage` still reads it once with MLS while it can.

### Forgetting on time

A channel's messages can [disappear](messages-chat.md#disappearing-messages). `setMessageExpiry(group,
messageId, expiresAt)` records when a cached message, or an update, goes; `ChannelGroups` calls it for every
message it decrypts, sends (`rememberSent`) or reads while catching up. `forgetExpiredMessages(now)` erases every
cached message whose time has come, with its search entry, and `forgetMessagesSentBefore(cutoff)` erases every one
sent before a date, for the device's "Keep messages" setting. Both return how many went. `MessageJanitor` calls them.
`hasMessages()` says whether the store holds any message, cached or held: a device with none takes a shorter "Keep
messages" from another device without asking ([Device sync](device-sync.md#nothing-is-erased-without-asking)).

### Searching

The index is in the same SQLCipher file as the message cache (`rd_search`, with a queue and side tables;
see the core's [local store](../../RaindropCrypto/docs/local-store.md#the-search-index)). Every message
that enters the cache is queued by the core. The core cannot read payloads, so the app reads them:

- `searchPending({limit = 200})` returns queued `DecryptedMessage`s.
- `indexForSearch(entries)` takes `SearchEntry` values (`SearchEntry.message` with text and file names,
  `.edit` with the message it is for, `.nothing`) and takes those messages off the queue.
- `search(query, channelIds:, limit: 50, offset: 0)` returns `SearchHit`s (group id, message id, sender,
  time, and a snippet with matches between U+0001 and U+0002), newest first, for the channels given.

`MessageSearch.catchUp` (`features/search/controllers/message_search.dart`) drives the first two just
before each search. The user-facing side is in [Messages & chat](messages-chat.md#searching).
`forgetMessage` and `deleteGroup` take what they delete out of the index too.

### Identity and trust

- **Keys.** Each user has an Ed25519 identity key. It signs a certificate for each of their devices,
  and that certificate travels in the device's MLS credential.
- **Pinning.** Every member of every group is checked: the certificate must verify, and the identity
  key must match the one pinned for that user. A user seen for the first time is pinned there and then
  (trust on first use). A user whose key changed is refused with `identityChanged`.
- **A changed identity key.** Their messages are held (`rd_held_messages`) until the key is accepted,
  and a commit of theirs is refused, which leaves the group; the core records both persistently.
  `ChannelGroups.decryptOrHeld` tells a held message from an undecryptable one,
  `announcePendingIdentityChanges` raises the pending ones again after a restart, and
  `acceptChangedIdentity(userId, presentedKey)` pins the key, releases the held messages and rejoins
  the channels the change took this device out of. The UI is `identity_changes.dart`
  (`pendingIdentityChangesProvider`), `IdentityChangeBanner` above the chat and, for each key, the
  dialog (below).
- **Safety numbers.** `safetyNumber` gives the 60 digits two users compare.
- **Attestations.** `signMessageAttestation` and `signMessageAttestationV2` sign what this device sends.
  `verifyMessageAttestation` checks another's against `DecryptedMessage.senderCertificate`, and
  `isUnproven` (`message_proof.dart`) decides what is hidden
  ([Messages & chat](messages-chat.md#end-to-end-encryption)).
- **Replacing the identity.** `MlsCryptoEngine` (not the `CryptoEngine` interface, apart from
  `retiredMembers`) passes through the core's staged identity: `stageIdentityFromRoot` prepares a new
  device key and certificate beside the current ones, `signAuthChallengeStaged` signs in as it,
  `commitStagedIdentity` makes it the device's own (cached messages and pins stay; every group's MLS state
  goes, to be rejoined), and `retiredMembers(groupId)` lists the leaves of their old devices still in a
  group (their own user id under any identity key but this device's, so a newly paired device knows them too), which
  `ChannelGroups` removes right after joining. `IdentityCrypto` adds `recipientFromWords`,
  `authorityLookupId`, `newRecoveryAuthority` and `signReplacement` (`backupLocked` when the words
  are not the ones the authority was sealed for), and `identityKey(root, serverKey)`; `NewRecoveryKey`
  carries the `recipient`. See [Identity](identity.md#replacing-the-identity).
- **No key backup.** The device does not keep the account's identity secret, and the engine no longer
  restores from or seals a per-server backup, or links a device (`SealedKeyBackup`, `DeviceLinkCode`
  and their engine methods are gone). A new device gets the identity from the person's root secret
  (pairing or the recovery words) when it signs in; see [Identity](identity.md).
- <a id="member-profiles"></a>**Member profiles.** `IdentityCrypto.profileKey(root, serverKey)` derives the key a person seals their
  profile under (HKDF, context `raindrop/root/profile-key/v1\n`), the same on every paired device.
  `sealProfile` and `openProfile` make and read RaindropCrypto's `RDPF` blob, bound to the owner's user id;
  a wrong key, owner or a changed blob is a `CryptoException` of kind `verification`. The keys of other members
  are kept by `CryptoEngine.rememberProfileKey(userId, key)` (true when new) and read by `profileKey(userId)`.
  `ChannelGroups.decryptOrHeld` calls the first only for a text or files message whose sender MLS proves, and
  announces it on `profileKeysLearned`. See [Members & presence](members-presence.md#profiles).

## Setting a device up (`features/security/`)

There is little to set up: a session only exists because this device signed in with its key
(`signInWithDevice`, see [Identity](identity.md)), which made the keys, certified them with the identity
derived from the person's root and registered the device. `deviceSetupProvider(serverId)`
(`DeviceSetupController`) runs whenever a session exists, and rebuilds with it. It confirms the server
agrees, and brings the person's vault on this server up to date. The server side is
[`../../RaindropServer/docs/e2ee.md`](../../RaindropServer/docs/e2ee.md).

| State | Meaning | UI |
|---|---|---|
| `DeviceSetupUnsupported` | the server lacks `e2ee.devices.v1` | nothing |
| `DeviceSetupReady` | keys present, device registered, session bound | normal shell |
| `DeviceSetupReplaced` | this device was revoked, its identity no longer belongs to the account, or the store was lost under a stored session | "Set up again", which wipes the local store and signs in again |

- **Activating** (`registerDevice`, then bind with a signed challenge) runs **one at a time per session
  token** (`_activations`). The server keeps one outstanding challenge per session, so two
  activations interleaving would replace each other's nonce and both binds would fail
  (`invalid_signature`, then `no_challenge`). `registerDevice` only re-confirms this session's own device
  (the server refuses any other certificate, `certificate_mismatch`) and answers `device_exists` for a
  revoked one, which is how a removed device finds out. A new device is never added this way: it signs in.
- **After activating**, in the background: the vault is synced, then the authenticator this device holds
  is enrolled on a server that does not have it yet.
- **Server settings → Encryption** (`EncryptionSettingsSection`, for that server — see [Settings](settings.md#serversettingsscreen)):
  - this device and the identity fingerprint
  - the account's devices, each removable
  - the changed keys waiting for a decision, each a `PendingIdentityChangeTile` that opens the dialog
- **The identity-change dialog** (`identity_change_dialog.dart`) shows the safety number for the key
  trusted until now beside the one for the new key, and flags the key the server lists for the user
  when it disagrees with the one presented. "Accept new key" calls `acceptChangedIdentity`;
  "Not now" leaves the change pending.
- **Forgetting a server** closes its engine (`cryptoEngineProvider`) before deleting the store, because
  Windows will not delete an open file. `MlsCryptoEngine.dispose` is idempotent for that reason.

`E2eeApi` (`core/network/e2ee_api.dart`) is the typed wrapper over `raindrop.v1.DeviceService` and
`DeliveryService` (every key, certificate and MLS message as protobuf `bytes`), reached as
`ServerSession.e2eeApi`. Besides identities it covers the delivery service:
- groups: `createGroup`, `groupState`, `submitCommit` (throws `epoch_conflict` when another commit won),
  `putGroupInfo`, `syncGroup(..., generation:)`, `roster`
- generations: `groupGeneration`, `resetGroup`, `groupResets` and, for channel managers,
  `banFromGroup` / `unbanFromGroup` / `groupBans`. The event `e2ee.group.reset` and the capability
  `e2ee.group-reset.v1` go with them.
- key packages: `uploadKeyPackages`, `keyPackageCount`, `claimKeyPackages`
- Welcomes: `welcomes`, `ackWelcomes`

The engine's key packages are `MLSMessage`-wrapped, which the server requires.

### Groups run from the start

`channelGroupsProvider(serverId)` is watched for every server by `notifications_binding.dart`, so a server's
`ChannelGroups` runs once the app does, not only after a chat is opened. It uploads this device's key packages
and takes its Welcomes. A member who had opened nothing used to have neither: they could not be added to a new
group, and could not read the first message sent to them. A first direct message showed it most.
[Direct channels](channels.md#direct-messages) are also not opened by themselves, for a related reason: one
that has just appeared is still being set up by its opener.

### Recovering a group

The server cannot read a commit, so it can hold one no member can process. `ChannelGroups` handles
that in steps: a device that cannot process a logged commit or a group info resets its copy
(keeping its cache) and tries once to rejoin from the published group info; if that fails too it
reports the commit or group info (`resetGroup`), and the server starts a new **generation** of the
channel's group, with a new group id, that the reporter creates and the others follow (Welcome or
external commit, every member validated as usual). Generations are only followed forwards, the server
resets once per generation, and `delete_channels` acts as channel manager. `_catchUp` throws
`group_stalled` for a pass that moves nothing. Servers without `e2ee.group-reset.v1` stay in
generation 0. See [Messages & chat](messages-chat.md#end-to-end-encryption).

## Building

Needed on the machine:

- `rustup`, on `PATH`. Homebrew's `rustup` is keg-only:
  `export PATH=/opt/homebrew/opt/rustup/bin:$PATH`.
- The pinned Rust toolchain. `RaindropCrypto/crates/raindrop_crypto_ffi/rust-toolchain.toml` pins an
  exact channel (1.99.1, which `native_toolchain_rust` requires) and every target the client ships
  (Apple silicon macOS, iOS device and simulator, the three Android ABIs, x86_64 and aarch64 Linux and
  Windows msvc). Run `rustup toolchain install` inside that folder once; it installs the toolchain and
  all the targets, so Android needs no `rustup target add`. Only builds started inside that folder see
  the pin: RaindropCrypto's own CI and workspace-root `cargo` still use stable.

There is no CocoaPods and no cargokit (archived, and without Swift Package Manager support); every
iOS and macOS plugin is Swift Package Manager.

With those in place, `flutter build` / `flutter run` / `flutter test` compiles the Rust crate on its
own, for every target including Android, through the build hook in
`native/raindrop_crypto_builder/hook/build.dart` (`flutter_rust_bridge_hooks` 2.13.0 over
`native_toolchain_rust`; build hooks are stable since Flutter 3.38). Flutter bundles the library the
hook reports, and flutter_rust_bridge's loader opens it by name: `raindrop_crypto_ffi.framework` on
iOS and macOS, `libraindrop_crypto_ffi.so` on Android and Linux, `raindrop_crypto_ffi.dll` on Windows.
The first build takes a few minutes, mostly SQLCipher and OpenMLS.

Hooks run with a filtered environment (`PATH`, `HOME`, `LOCALAPPDATA`, `TEMP`, `ANDROID_HOME`,
`LIBCLANG_PATH` and a few more), so the hook sets what the build needs itself:

- **Windows:** `CARGO_TARGET_DIR=%LOCALAPPDATA%\rdcargo`, to keep OpenSSL's build tree under the
  260-character path limit, and on ARM64 `OPENSSL_RUST_USE_NASM=0`. Strawberry Perl, NASM and, on
  ARM64, clang reach the build only through `PATH`; `OPENSSL_SRC_PERL` does not.
- **iOS and macOS:** the app's deployment target (`IPHONEOS_DEPLOYMENT_TARGET` /
  `MACOSX_DEPLOYMENT_TARGET`, from Flutter's build config), since Rust would otherwise link for iOS 10,
  leave SQLCipher's `___chkstk_darwin` undefined and make `ld` warn; and
  `CARGO_PROFILE_RELEASE_DEBUG=line-tables-only`, since without line tables `dsymutil` warns "no debug
  symbols". The hook refuses an x86_64 macOS build: the Mac app is Apple silicon only.

**The same library also carries the camera effects.** `raindrop_crypto_ffi` depends on
`raindrop_video`, so one build hook, one codegen and one library serve both; the two share
nothing else, and `raindrop_video` holds no key material. That is why
`core/video/camera_effects_engine.dart` imports the bridge, and why it is the only file outside
`core/crypto/` allowed to. See [Voice → Camera effects](voice.md#camera-effects) and
[RaindropCrypto's camera-effects doc](../../RaindropCrypto/docs/video-effects.md).

After changing anything under `raindrop_crypto_ffi/src/api/`, regenerate the bindings from
`RaindropClient/`:

```bash
flutter_rust_bridge_codegen generate
```

The version of the `flutter_rust_bridge` Dart package, the Rust crate's `flutter_rust_bridge`
dependency and the installed codegen must all be exactly **2.13.0**. The generated Dart avoids
`freezed`, which is why the bridge types are flat structs with a `kind` enum rather than
data-carrying enums, so there is still no `build_runner` step.

## Tests

- **Rust** (`cd ../RaindropCrypto && cargo test`):
  - the encrypted store (wrong key refused, no plaintext on disk)
  - the search index (queueing, matching, edits, and that a deleted or edited-away word is not found)
  - certificates and safety numbers
  - recovery-key words
  - the recovery authority (sealing, opening, the signature) and the staged identity: committing it keeps
    the history and leaves the groups, and a join lets only this person's own old devices pass, also on a device that never knew their key
  - profile sealing (the key per server, the owner and key binding) and the profile keys of other members
  - device sync: the log, the comparing steps, deletions, the Noise channel, and a paired device reading history with real MLS (`tests/device_sync.rs`)
  - multi-device scenarios: add, external join, removal, commit races, restart, a store that still holds
    the old identity and link secrets cleaned on opening, an impostor refused, a changed key held, a commit from one refused, a standalone proposal refused
- **Dart** (`test/core/crypto/mls_crypto_engine_test.dart`): runs the facade against the real library
  (including `resetGroup` versus `deleteGroup`, `joinByExternalCommit`'s
  checks and pending identity changes). Build it first with `cargo build -p raindrop_crypto_ffi` in
  `RaindropCrypto/`; without it, the test skips itself, as do the others that need the library (file
  encryption, device sync, erasing a server, the camera effects). CI builds it: see
  [CI & releases](ci-and-releases.md#the-rust-library-for-the-tests).
- **`ChannelGroups`** (`test/features/security/channel_groups_test.dart`,
  `channel_group_generations_test.dart`, and `channel_messages_test.dart` for reading messages in order,
  from their real author, and not once deleted, edits and reactions included, and that a profile key is kept
  only from a text or files message its proven sender wrote) and the dialog
  (`identity_change_dialog_test.dart`): recovery, settling, generations, the safety-number dialog, the
  server's stated reason for a changed key, and removing this person's retired devices before anything is
  sent (and sending nothing while they cannot be removed), against fakes.
- **Dart, the camera effects' C ABI** (`test/core/video/camera_effects_test.dart`): the same library,
  but it calls the per-frame function *by address*, with padded strides in real native memory, the
  way a capture pipeline does. It is the one place the C signature the platform code copies is
  checked against the one Rust exports — nothing in either language's type system can do it. It
  opens a real effects handle, waits for the first mask and asserts the frame really changed, then
  that a destroyed handle leaves it alone. Skips itself the same way.
- **Against a live server** (`test/integration/e2ee_devices_test.dart`): the real Rust core against a
  real RaindropServer. It covers:
  - the first device establishing the identity
  - session binding, and a signature from the wrong key
  - an impostor certificate
  - a second device of the same person signing in for itself, and a certificate for another device
    refused when sent through the first device's session
  - revocation ending the device's session

  Every integration test signs its people up the way the app does, through
  `test/integration/support/sign_up.dart` (`signUp`, `signUpIn`, `newPerson`, `loadCrypto`, and
  `integrationSkip`; its `encryptSigned` attests a message as the app does, or readers would hide it), so
  **all of them need the Rust library built** (`cargo build -p raindrop_crypto_ffi` in `RaindropCrypto/`) as
  well as a server: they skip themselves unless `RAINDROP_TEST_SERVER=host:port` names a server and the
  library exists. `roles_test.dart`, `e2ee_reports_test.dart`, `e2ee_attachments_test.dart` and
  `pins_layout_test.dart` still need a fresh database each, since they rely on the first account to register
  owning the server. The
  recovery-wait case also needs `RAINDROP_TEST_SHORT_RECOVERY=1` and a server whose `raindrop.json`
  sets `users.recoveryWaitDays` to seconds' worth (`0.0002` is about 17 s).
  `test/integration/identity_replacement_test.dart` replaces an owner's identity with a thief sharing the
  root, a contact and the owner's other device on the server (see [Identity](identity.md#tests)).
  `test/integration/reclaim_test.dart` takes an account back with a claim code typed into the
  server's console, so it needs the server started as `tail -f <commands> | dotnet ServerCli.dll >
  <log>` and `RAINDROP_TEST_CONSOLE=<commands>`, `RAINDROP_TEST_CONSOLE_LOG=<log>`.
  All the integration tests run in parallel against that one server, where by default everybody can
  see every channel, so they only assert about their own channels. Run them together:

  ```bash
  RAINDROP_TEST_SERVER=localhost:5097 flutter test test/integration
  ```
- **Group reset against a live server** (`test/integration/e2ee_group_reset_test.dart`): a group
  nobody can follow replaced by a new generation, and the others following it.
- **Delivery against a live server** (`test/integration/e2ee_delivery_test.dart`). It covers:
  - group creation, and a duplicate refused
  - roster, key packages uploaded and claimed
  - an add with its Welcome delivered and acknowledged
  - an external join, and every member syncing to the same epoch and key
  - a fork race, where the losing commit gets `epoch_conflict`
  - a stale group info, a commit for the wrong group, and garbage input
  - a revoked device leaving the roster and becoming unclaimable
- **Encrypted messages against a live server** (`test/integration/e2ee_messages_test.dart`): the app's
  own `ChannelGroups` and message API. It covers:
  - plaintext refused
  - the first message creating the group and adding members through key packages and Welcomes
  - everyone decrypting it, and the sender reading its own from the cache
  - a late joiner seeing placeholders for earlier messages
  - a revoked device reconciled out of the group
  - a ciphertext from too old an epoch refused
  - deletion leaving a tombstone without the ciphertext

  After running it, grep the server's database files for the test's secret: it must not appear.
- **Missed messages against a live server** (`test/integration/e2ee_missed_messages_test.dart`): more
  than a page of unread messages, and messages sent across several group changes, all read by a device
  that was away.
- **Edits and reactions against a live server** (`test/integration/e2ee_updates_test.dart`): updates
  sent through the app's own `ChannelGroups` and message API, read by the other members and by a device
  that was away, and mentions surviving the round trip. It also checks search: what was read is found,
  and an edited-away or deleted word is not.
- **Reports against a live server** (`test/integration/e2ee_reports_test.dart`). It checks that the
  Dart attestation and the C# verification agree byte for byte, with non-ASCII text, that altered text
  is refused, that unsigned and badly signed messages are hidden from the reader, and that only the server's
  administrators can list reports.
- **Disappearing messages against a live server** (`test/integration/disappearing_test.dart`): the channel's timer,
  a message sent under it carries its time, and the device that read it forgets it then.
- **Call keys against a live server** (`test/integration/e2ee_voice_test.dart`). It covers:
  - every member of a voice channel's group deriving the same media key and slot
  - a different exporter label giving a different key
  - a rotation moving everyone to a new key, with `epochChanges` firing
  - a revoked device reconciled out, and the key moving on without it
