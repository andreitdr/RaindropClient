# Identity, devices and signing in

Feature folder: [`lib/features/identity/`](../lib/features/identity/). Core:
[`core/crypto/identity_crypto.dart`](../lib/core/crypto/identity_crypto.dart),
[`core/crypto/totp.dart`](../lib/core/crypto/totp.dart),
[`core/storage/identity_store.dart`](../lib/core/storage/identity_store.dart).

**There are no passwords.** A person has one identity, held by their paired devices. Every server
account is derived from it, and a device signs in by signing a challenge with a key that identity
certified. The cryptography is the Rust core's
([RaindropCrypto: root identity](../../RaindropCrypto/docs/root-identity.md)); the server's half is in
its [Users](../../RaindropServer/docs/users.md#signing-in-with-a-device-key) and
[E2EE](../../RaindropServer/docs/e2ee.md#identity-vault-authenticator-and-pairing) docs.

## What a device holds

`IdentityStore` (the platform keystore, keys `client.*`, never touched by removing a server):

| Key | What |
|---|---|
| `client.root` | The 32-byte root secret every account is derived from |
| `client.recovery_seed` | What the device keeps of the recovery key: enough to seal the root on a server joined later, not the 24 words |
| `client.recovery_time` | When the person last made new recovery words, as `<id of the seed>:<ms>`. Written before the seed and ignored when the id is not the stored seed's, so the two cannot disagree. Absent when they never have |
| `client.recovery_recipient` | The public half of a key only the 24 words can open: enough to give a server a [recovery authority](#replacing-the-identity), not to use one. Absent in an identity made before this was kept |
| `client.identity_replacement` | A [replacement of the identity](#replacing-the-identity) in progress, until every server has been seen to |
| `client.authenticator` | The authenticator's secret, when there is one — see [Authenticator](#authenticator) |
| `client.device_sync` | This install's [device sync](device-sync.md#who-is-let-in) key, the devices the person approved to sync with it (each with the devices it came through), and unused pairing tickets (each with the time it was given out; any device removal cancels them). Tied to the root: with another root it starts again with nobody approved |
| `client.install_id` | A random id for this install, for the device list. Not secret, sent to no server |
| `client.pin_lock` | A token sealed under the app PIN, only on a device that unlocks with one |

`identityProvider` (`IdentityController`) is the identity or `null`. When the app closed between writing a
replacement down and installing the identity it brings, `build` finishes the install. `HomeShell` shows
[`WelcomeScreen`](../lib/features/identity/screens/welcome_screen.dart) while it is `null` and puts
everything else behind [`LockGate`](../lib/features/identity/widgets/lock_gate.dart).

## First run

`WelcomeScreen` offers three ways to get an identity — four, when a
[cloud backup](#cloud-backup) is there to restore, which then comes first:

- **I'm new** — `IdentityController.create()` makes a root and a recovery key and shows the 24 words
  once (`showRecoveryWordsDialog`, see [Keeping the words](#keeping-the-words)); on Apple devices and
  Android it then offers the cloud backup.
- **I use Raindrop on another device** — [pairing](#pairing-a-device).
- **Use my recovery words** — [recovery](#recovery-words).

## Unlocking

[`AppLock`](../lib/features/identity/controllers/app_lock.dart) (`appLockProvider`, a `bool`). The app
shows nothing and signs in nowhere until the device is unlocked, once per launch; `confirmUnlock` asks
again before pairing a device, showing recovery words, changing the authenticator and leaving a server.

| `UnlockMethod` | When | How |
|---|---|---|
| `system` | `local_auth` says the device is supported: iOS, Android, macOS, Windows with a screen lock | Face ID, Touch ID, fingerprint, Windows Hello, falling back to the device passcode |
| `pin` | Otherwise (Linux, or a phone with no screen lock), once a PIN is set | An app PIN, checked by opening a blob sealed with Argon2id in the Rust core |
| `none` | Otherwise, before a PIN is set | `LockGate` insists on choosing one (6+ characters) |

At least one always applies; there is no way to run with neither. Right after **I'm new** makes an
identity, a device the system unlocks counts as unlocked (`AppLock.trustNewIdentity`): the person who
just made it is the one the lock is for, and the system's prompt would only cover the new recovery
words. A device with no system unlock still has to choose a PIN. **What the PIN is:** the keystore
guards the root at rest; the PIN is the app's check that the person at the device is its owner. It does
not encrypt the root.

Android's `MainActivity` is a `FlutterFragmentActivity` for the biometric prompt; the manifest declares
`USE_BIOMETRIC` and iOS `NSFaceIDUsageDescription`.

## Signing in

[`signInWithDevice`](../lib/features/identity/device_sign_in.dart) is the one sign-in:

1. If the server's crypto store has no device yet, `createIdentityFromRoot` makes this device's key
   and certifies it with the identity derived for this server.
2. `UserService.BeginAuth` → a nonce; the device signs it together with the server's identity key.
3. `UserService.CompleteAuth` with the certificate (ignored once the device is registered), a
   username when the account is being made, and an authenticator code when the device holds the
   secret (or the person typed one).

A code this device computed can have just been spent (a code is good once per 30 seconds); that one
refusal is waited out and retried rather than shown.

Who calls it:

- **Adding a server** — [`ConnectServerFlow`](connecting-to-a-server.md).
- **Every later launch, and every lapsed session** — `ServerSessionController` (see
  [Servers & sessions](servers-and-sessions.md)): silently, whenever the stored token is missing or
  refused. A restarted server forgets every session; nobody is asked anything.
- **`SignInPane`** — the rare cases that need the person; see
  [Servers & sessions](servers-and-sessions.md#when-signing-in-needs-the-person).

## The vault

[`Vault`](../lib/features/identity/models/vault.dart): the servers the person is on (address, pinned
fingerprint and identity key, nickname), their devices (install id, name, platform), and a
fingerprint of which authenticator they have. The sealed copies also say which recovery words are the
person's, once they have made new ones: the seed, its id and the time (`Vault.recovery*`; the newest wins).
Each device's entry carries its id on each server
(`deviceIds`, by `host:port`, written once a session there has confirmed it) and whether the person
took it off their accounts (`removed`): [I lost a device](#i-lost-a-device) goes by them, since a server
lists devices with no names. Kept locally in `AppPrefs` (`identity.vault` — none of
it is secret) and, sealed under the root, on every server they are on. A build from before a field existed drops
that field when it writes the vault ([limits](device-sync.md#limits)).

`VaultController.sync(session)` runs each time a session's device setup completes:
read that server's copy, merge with the local one, **add any server this device had not heard of**
(with the pins from the vault; its session then opens by itself), and write the merged vault back if
the server's copy was behind — along with the root sealed under the current recovery seed.

**The recovery entry comes from the identity alone** (`ClientIdentity.recoverySeed` and
`recoveryUpdatedAtMs`); the local copy of the vault has none. A sync that reads a newer one hands it to
`IdentityController.takeRecoverySeed`, then seals with the identity as it is by then. Syncs run unawaited,
one per server, so `takeRecoverySeed` refuses a seed that is not newer, or that comes from a vault of
another root, and a sync stops when the identity it began with has been replaced. Every change of the
identity runs one at a time (`IdentityController._serial`).

**Times are held to the clock.** Reading a vault (a server's copy, another device's, a pairing payload, this device's own) treats any time more than 24 hours after this device's clock as 0 (`timeFrom`, `maxClockAhead`), so a thief's far-future time cannot win every merge for good; a recovery time of 0 means no recovery entry, and a setting without a time is left out. A server or device timed so stays as the oldest entry there is, so anything real takes its place, and a removal on it does not count. What is written over an entry is always timed after it (`timeAfter`), also when that is ahead of this clock. At one and the same time a removal wins, then the entry that says more, then the one written larger, so that two devices settle on the same. `sync` returns whether that server's copy is known to be sealed for the current words (written now, or already up to date).

*New recovery words* sync every reachable server first, so times already out there are known, and again after the change. If the identity then holds other words (another device changed them), the person is told the new words did not take effect and the older ones are not retired. The final "no longer work anywhere" message is only given when every server's sealed root was replaced; otherwise the dialog names the servers where the older words can still recover the account until this device next reaches them.

- It only grows: merge keeps the newer of two entries and never drops one.
- **Removing a server from a device is local.** It is recorded in `AppPrefs.hiddenServers`, which
  stops the vault putting it back; adding it again un-hides it.
- **Device names live here and nowhere else.** No server is told what a device is called.
- **The vault also carries settings** (`Vault.settings`: the chosen theme and the person's own themes, the layout, per-member
  call volumes, whether others see typing, how long messages are kept; the newest change wins, at most 64 KiB) and
  `VaultServer.removed`, set when the person removes a server from all their devices (for the entry's own account only,
  not for whatever else answers at its address); adding a server on a device writes its entry anew, not removed and
  newer (`VaultController.addedHere`, from `ConnectServerFlow.persist` and `RecoverScreen`; nothing else counts as
  adding). `VaultFollower` makes each
  device follow them, so they reach devices that never share a network. What would erase messages (a removed server, a
  shorter time to keep them) is [asked about first](device-sync.md#nothing-is-erased-without-asking) on each device. See [Device sync](device-sync.md#settings-that-follow).
- Pins ("verified" marks) of other members travel by [device sync](device-sync.md), between devices on the same
  network, not in the vault.

## Pairing a device

Neither device needs a camera: the code can be typed.

**New device** — [`PairNewDeviceScreen`](../lib/features/identity/screens/pair_new_device_screen.dart):
the person enters one server they already use; the device makes a pairing offer, leaves it there
(`DeviceService.StartPairing`, anonymous) and shows `RDP2-<pairing id>-<commitment>-<code secret>` as text and a QR
code, polling `TakePairingApproval`. The 16-byte code secret (base32) travels only in the code, never to
the server; v1 codes are refused.

**Existing device** — Settings → Identity & devices → Pair a device: the code is typed or scanned
(`scanCode`, where `canScanCodes`); the offer is looked for on each server this device is signed in to;
`readPairingOffer` checks it against the code's commitment (a relay that swapped the offer is refused
here); the person confirms the new device's name and unlocks; a `PairingPayload` — root, recovery seed,
authenticator secret, vault — is sealed to the offer and the code secret and posted (`ApprovePairing`).

The payload carries the recovery recipient and the time of the recovery words too. The approval question has a
*Copy my message history* choice, on by default: with it the payload also carries a `SyncInvitation` (a one-time
ticket, where the approving device is listening, the devices it approved; the ticket is cancelled by any removal of a device, or if the approval does not complete), and the new device then gets the whole
message history straight from the approving device over the network they share, with a progress dialog on each
([Device sync](device-sync.md)). Without it, or from a build that cannot, the new device has the identity and the
server list but no history. The new device opens it, adopts the identity, and `adoptServers` adds every server in the vault. A device that already lists a server (so may hold messages) is first asked *Is this your own
device?* (`takePairingPayload`, also when the identity is the same, as the other device may lack the history): the other device gets
all its messages and, with another identity, the account here. *Cancel* changes nothing and the screen offers to start again; a fresh
device is not asked. It
refuses (`verification`) an approval the relay sealed itself, which cannot know the code secret.

## Recovery words

[`RecoverScreen`](../lib/features/identity/screens/recover_screen.dart): one server address and the
24 words. The words give a recovery seed, the seed a lookup id for that server
(`DeviceService.GetSealedRoot`, anonymous), and the sealed root opens with the seed. The device adopts
the identity — **without** the authenticator secret, which the words must not be able to reach — and
adds that server; its vault brings the rest. The recovery recipient is made from the words typed.
Ticking *A device of mine was stolen* instead goes straight to [replacing the identity](#replacing-the-identity).
There the account is the one the server's recovery authority names (`findStolenAccount`,
[`stolen_account.dart`](../lib/features/identity/stolen_account.dart)); the sealed root and vault are only hints, since a thief
holding the words can overwrite them: junk or a vault naming another account is ignored, and the vault's or the
root's account is used only when the server has no authority for the words.
The vault's other servers are hints as well: the person is asked which are theirs (`vetStolenVault`, `stolen_servers_dialog.dart`),
all of them offered, ticked, and those the copy calls removed marked "Removed from all your devices" (a thief with the root can put
that mark on any server, and the account is still there). Only those ticked go on, a removed one written as not removed and newer
so that the replacement reaches it, and each asks its own authority for the account (pinned to the vault's fingerprint and identity key,
8 s, all at once; a server that cannot be reached or answers as another keeps the vault's id).

Settings → Identity & devices → New recovery words first asks for the current words (skippable with "I don't
have them"), shows the new ones and only then installs them. Each server's sealed root is replaced as the vault
next syncs with it, and until then the old words still open that server's copy. The words stop being able to
replace the identity on every server reachable now: `rotateRecoveryAuthority`
([`recovery_authority.dart`](../lib/features/identity/recovery_authority.dart)) has the old words sign the new
authority in place of the old one (with a code when the account has an authenticator).

A server whose authority is not the current words' is noticed when its session opens (`ensureRecoveryAuthority`,
`olderWordsProvider`) and listed under **Retire older recovery words**, which asks for the older words again:
they are deliberately never kept for later. Limits: an unreachable server keeps accepting the old words until it is
reached and they are typed; without them the authority stays, and [`reclaim`](#reclaiming-an-account) is the way.

The words are typed or pasted as they come: case, extra spaces and the "7." numbering the dialog shows
are forgiven (`normalizeRecoveryWords`, [`models/recovery_check.dart`](../lib/features/identity/models/recovery_check.dart)).

### Keeping the words

Words nobody wrote down are no way back, so the app works at making sure they were:

- **Laid out to be copied.** The words sit in as many columns as fit, never fewer than two, so a
  phone's narrow dialog does not list 24 lines.
- **Typed back before the dialog closes.** `showRecoveryWordsDialog` shows the words, then asks for
  three random positions (`confirmationPositions`); only the right words close it. There is a way back
  to the words, none out without them.
- **The emergency kit** ([`emergency_kit.dart`](../lib/features/identity/emergency_kit.dart)): a
  one-page PDF, made with the pure-Dart `pdf` package and saved where the person chooses (a save dialog
  on the desktops, the system's own on phones), holding the words, the servers in the vault and those kept on this device (`VaultController.activeAndListed`;
  recovering needs one address; blank lines for more) and what to do. The backup codes dialog offers the same kit
  with the codes. **It can only be made while they are on screen**: the device keeps the seed, never
  the words, and servers keep only hashes of the codes. The kit uses the PDF's built-in Helvetica,
  which has no Unicode — only words, codes and addresses go in it.
- **Check my recovery words** (Identity & devices): all 24 typed in, turned into a seed and compared
  with `client.recovery_seed` on the device (`recoveryWordsMatch`); nothing is sent.
- **Reminders.** `AppPrefs` records when the current words were confirmed
  (`identity.recovery_words_set_at`) and last checked (`identity.recovery_checked_at`).
  `recoveryCheckDueProvider` (`recoveryCheckDue`) puts a nudge at the top of Identity & devices a month
  after the words were made, then every half year after each check, and at once on a device that never
  saw a check.
- **The only device.** When neither the vault nor any open server's device list (`ownDevicesProvider`,
  which follows `e2ee.device.added` / `revoked` for this account) knows another device, the same place
  asks the person to pair another.

## Authenticator

Optional, and recommended: with it, the recovery words alone cannot add a device.

- **Set up** (Settings → Identity & devices → Authenticator): a new 20-byte secret is shown as an `otpauth://` QR code and
  base32 key; the person types a code to prove their app has it; the secret and ten one-time backup
  codes are enrolled on every server reachable now. The backup codes are shown once, with the
  [emergency kit](#keeping-the-words) on offer; setting up warns that an authenticator on a phone is lost
  with the phone.
- **New backup codes** (a device holding the secret): the same secret is enrolled again with ten new
  codes on every server reachable now — the device computes the code enrolling asks for. A server not
  reachable keeps the old codes.
- **A server joined or reached later** is enrolled by `DeviceSetupController` when its session opens
  (without backup codes: the device does not keep them).
- **A paired device** receives the secret in the pairing payload and computes codes itself, so adding
  a server asks nothing. **A recovered device** does not have it: adding it to an account asks for a
  code or a backup code (`ServerAuthScreen`, `SignInPane`).
- **Lost authenticator:** any device still paired sets up a new one — no old code is needed. With no
  device left and no backup code either, see [Waiting out a lost authenticator](#waiting-out-a-lost-authenticator).
- **Replaced or removed on another device:** the vault's authenticator fingerprint says so, and a
  device holding the old secret drops it instead of enrolling it again.
- **Remove:** disabled on every server reachable now. A server that was not reachable keeps asking for
  a code until an authenticator is set up again.

## Waiting out a lost authenticator

For a person with the recovery words and nothing else: every device, the authenticator and its backup
codes gone. The server can let such a device in **after a wait** (a week by default, set by its owner;
see the server's [E2EE doc](../../RaindropServer/docs/e2ee.md#recovering-without-the-authenticator)),
which the account's other devices are told about and can stop.

- **Recovering adds every server at once.** `GetSealedRoot` returns the vault beside the sealed root;
  `RecoverScreen` opens it with the root, records the server recovered from with `addedHere` (so it stays even if
  the vault calls it removed) and `VaultController.adoptServers` adds every other server in it.
- **Starting the wait.** `SignInPane`, asking for a code, offers *I lost my authenticator and codes*.
  After a confirmation that says what it is, `ServerSessionController.requestRecovery` signs a fresh
  challenge with this device's key (`requestRecoveryWithDevice`, beside `signInWithDevice`) and calls
  `UserService.RequestRecovery`. The pane then starts the wait on every other server in the list that
  also asks this device for a code, so the person waits once, not once per server.
- **While it runs** (`recovery_pending`), the pane says when it ends — kept per server in `AppPrefs`
  (`identity.recovery_waits`) — with *Check now* and *Enter a code instead*. `ServerSessionController`
  sets a timer for the end and signs in by itself then; a later launch simply signs in, which the server
  now allows with no code. Signing in clears the stored date. The device has no authenticator secret
  afterwards: Identity & devices → Authenticator sets up a new one.
- **Stopped** (`recovery_cancelled`): the pane says another device stopped it and asks for a code.
- **On the person's other devices.** [`pendingRecoveriesProvider`](../lib/features/security/controllers/recovery_watch.dart)
  reads a server's running waits (`DeviceService.GetRecoveryStatus`) and follows
  `e2ee.recovery.changed`. The main view listens to the open server's and asks at once
  ([`askAboutRecoveries`](../lib/features/security/widgets/recovery_alert.dart)): *It was me* remembers
  the answer (`identity.acknowledged_recoveries`); *Stop it* cancels on every server this device has a
  session with (`CancelRecovery`) and points to [replacing the identity](#replacing-the-identity), since the words have leaked.
  Identity & devices shows the same as a nudge with *Stop*. Only servers with a session already open
  are asked — signing in to every server just to look would show the person online everywhere — and the
  one on screen always has one.

## Cloud backup

Opt-in, and off until the person turns it on: a copy of the identity in **iCloud Keychain** (iOS,
macOS) or **Google's Block Store** (Android), both end-to-end encrypted, which a new phone or computer
signed in to the same Apple or Google account brings back — no recovery words. The trade is said
plainly wherever it is offered (`cloudBackupExplanation`): the identity becomes as safe as that
account. Windows and Linux have nowhere to keep one; Identity & devices says so.

- **What is kept** ([`IdentityBackup`](../lib/features/identity/models/identity_backup.dart)): a
  version byte and JSON holding the root, the recovery seed, and the person's servers with their pins (`VaultController.activeAndListed`:
  the vault's active ones and those listed on this device, written as not removed even when another device removed them,
  or restoring would not bring them back; the vault is not changed) —
  as many as fit Block Store's 4 KB per entry, most recently changed first (one reachable server is
  enough; its vault brings the rest). **Never the authenticator secret**: like the words, a restored
  device still needs a code, a backup code or [the wait](#waiting-out-a-lost-authenticator). The recovery
  recipient is in it, so a restored device can give servers an authority.
- **Where** ([`CloudBackupStore`](../lib/core/storage/cloud_backup_store.dart), chosen by
  `cloudBackupPlatform` in `platform_info.dart`):
  - Apple: a synchronizable keychain item (`raindrop.identity_backup`, flutter_secure_storage with
    `synchronizable: true`), kept apart from the device-only `client.*` items. Syncing needs iCloud
    Keychain on and a build signed with a team; an unsigned debug build is refused, which shows as
    *unavailable*.
  - Android: one Block Store entry (`com.raindrop.identity_backup`) through `MainActivity`'s
    `raindrop/block_store` channel (`BlockStoreChannel.kt`,
    `play-services-auth-blockstore`). **Nothing is written unless Block Store would encrypt it end to
    end** (Android 9+ with a screen lock); the channel refuses, and the controller reports
    *needs a screen lock*. Restored when a new phone is set up from the Google Account.
- **The controller** ([`cloudBackupProvider`](../lib/features/identity/controllers/cloud_backup.dart)):
  `off`, `on` (it holds this identity's root), `otherIdentity` (another root — turning it on replaces
  it, and says so), `needsScreenLock`, `unavailable`, `unsupported`. `enable` (after the explanation
  and an unlock), `disable` (deletes it, here and at the platform's next sync everywhere), and
  `refresh` — after each vault sync and new recovery words, writing only what changed; on an Android
  phone whose screen lock went, it deletes the backup rather than let it be uploaded in the clear.
- **After replacing the identity** the copy of the old root is deleted (`CloudBackupController.deleteCopyOf`,
  only when it holds that root). The new identity is not put there by itself: a stolen device may be
  signed in to the same Apple or Google account and would be handed it. Turning it on again says so,
  and asks the person to take the stolen device off that account first (`cloudBackupExplanation`,
  `afterReplacing`). Not checked against a real iCloud Keychain or Block Store.
- **Restoring** (`restorableBackupProvider`, `restoreFromBackup`): `WelcomeScreen` offers *Restore from
  iCloud Keychain* (or the Google Account) first; the identity is adopted and the listed servers added
  as a synced vault would add them.

## I lost a device

Settings → Identity & devices → *I lost a device*
([`startLostDevice`](../lib/features/identity/widgets/lost_device_flow.dart),
[`LostDeviceController`](../lib/features/identity/controllers/lost_device.dart)): for a device that is gone,
signing it out of every server and keeping it out from any device the person still has. It does not take
the identity back; for that see [Replacing the identity](#replacing-the-identity), which the last dialog
offers.

1. **Which device.** One from the vault, or every device but this one (the safe choice when unsure).
   `devicesToRemove` matches the vault's device ids to the server's list; a device the vault cannot account
   for is counted and shown, not passed over. The vault is a guide, not proof.
2. **Cut it off first.** Its device sync connections end and its key is taken off the approved list before any server
   is asked, so it stops receiving over the local network at once. The key is never approved again, on this device and
   on each that hears of it directly. One that only reads it in the vault takes the device off, without a ban, until
   they meet ([why](device-sync.md#two-ways-to-be-out)). **Every device it introduced goes with it**, since it may have planted one ([Device
   sync](device-sync.md#a-device-goes-with-the-one-that-introduced-it)); its row in the dialog names them
   before it is chosen ("… was added through it and has to be paired again"). They stay signed in to the
   servers. Then **remove it on each server** (`RevokeDevice`), and mark it removed in the vault last, since
   which device is which is read from the vault entry. The mark is newer than that entry, and than its approval to sync.
   A device removed by mistake (or one that was the person's own, introduced by a lost one) has a way back for
   direct sync: on that device, Sync… on the other's row and then *Start again on this device* gives it a new sync key,
   which the others approve by comparing the number ([why and how](device-sync.md#coming-back-after-being-banned)).
   Nothing else changes: same identity, servers and messages.
3. **A new authenticator.** The lost device still holds the old secret and could add itself back, so the
   person sets up a new one (the same dialog as [Authenticator](#authenticator)). On each server the
   device is removed first, the authenticator enrolled, then the account's devices listed again and any
   that joined in between removed.
4. **A server that did not answer** stays pending (`AppPrefs` `identity.lost_device_pending`, no secret in
   it), is finished the next time its session opens (`resume`), and shows as a nudge until then.

## Replacing the identity

For a device **stolen while unlocked**. Every paired device holds the root secret, the recovery seed and
the authenticator's secret, but not the 24 words or the backup codes, so a thief has the identity and
revoking the device does not take it back. Settings → Identity & devices → *Replace my identity*
([`ReplaceIdentityScreen`](../lib/features/identity/screens/replace_identity_screen.dart)) gives the person
a **new root on every server**, keeping each account's id, username, roles and authorship. Their devices
and sessions the thief holds are shut out.
The server's side is [Replacing the identity](../../RaindropServer/docs/e2ee.md#replacing-the-identity);
the keys and the signature are [RaindropCrypto's](../../RaindropCrypto/docs/root-identity.md#replacing-the-identity).

**The recovery authority.** Words become an X25519 recipient, of which every device keeps the public half
(`ClientIdentity.recoveryRecipient`). On each server with the `identity.replacement.v1` capability, when
a session opens, a device gives the account a random Ed25519 authority sealed to that recipient
(`ensureRecoveryAuthority`, [`recovery_authority.dart`](../lib/features/identity/recovery_authority.dart)).
A device can only put one where there is none, so a thief's device cannot overwrite it; changing it takes the
current words' signature (a rotation, above). A device that never kept the recipient (an identity made before it
was) asks the person to type their words once. So does one that took on a newer recovery seed from the vault
(`takeRecoverySeed` drops its recipient), so a stolen device cannot plant its own.
Paired devices stop sealing the root under old words once they read the newer seed; an older app build drops the
vault's recovery entry and reseals under the old seed. The preferences copy of the vault says nothing of the
recovery words.

**What the person does.**

1. The old words, and for an account with an authenticator a code (leave empty with none). A backup code is
   better than an authenticator one, which lapses while the new words are saved. Words that no server
   knows are refused up front. With no device left, *A device of mine was stolen* on the recovery screen
   gets here from the words alone.
2. New recovery words (typed back), a new authenticator, new backup codes, then one confirmation that says
   what it costs. Until then nothing has changed.
3. `IdentityReplacementController.begin`: every server's account id is written into the vault (it no longer
   follows from the root), the cloud copy of the old root is deleted, the **journal** is written
   to the keystore (`client.identity_replacement`) before the new identity is installed, and then this
   device takes it. Every other device is marked removed in the vault, and every server listed here is written into it
   as the person's again, not removed, newer and with this device's pins (`VaultController.addListedAgain`): a removal
   in there may be the thief's, and would keep the server from each device paired afterwards. For the same reason this
   device's own "Keep messages for" goes over a shorter one, and what the person
   [said no to](device-sync.md#nothing-is-erased-without-asking) is forgotten. All of it happens with
   [device sync](device-sync.md#who-is-let-in) off: the stolen device may be connected to this one, and is cut off
   before anything else.

**With no server on this device it refuses.** The identity is replaced on the servers listed here, so with none it would
be replaced nowhere, and say that it was. `ReplaceIdentityScreen` asks `VaultController.hasServersWith` before
anything else, before the person writes down new words, and `begin` throws `NoServerToReplaceOn` before it writes or
deletes anything: the identity, the cloud copy and the vault stay as they were. The person adds their servers back first.

**Each server** is seen to when its session next opens
([`replaceIdentityOnServer`](../lib/features/identity/identity_replacer.dart), called from
`ServerSessionController`):

- The authority is found by the lookup id the old words give and opened with them; a server with the
  capability but no authority gets one first, through this device's old session (or, when the old root is
  known, a staged sign-in with it).
- The new device key is *staged* beside the old (`stageIdentityFromRoot`) and signs in with the
  authority's signature over the replacement. On success the staged identity is committed: the groups are
  rejoined, and messages and pins stay.
- The new authenticator and backup codes are enrolled, and the profile is sealed again under the new
  root's key.
- **A lost reply** is settled by signing in with the staged key: if the server already has it, it is
  committed.
- **Offline servers** keep their status `pending`, and are finished when reached. A server without the
  capability is `unsupported` and keeps the old identity; the person is told to use
  [I lost a device](#i-lost-a-device) there. One whose authority belongs to other words is `refused`;
  *Other words* on its row retries with an earlier set.
- **A code** this device cannot make is asked for in `SignInPane`, once, then tried on the server.
- **Resuming.** The journal holds the secrets the pending servers still need (the old words, the old root
  when known, the old authenticator, the new backup codes); they are dropped as soon as no server is
  pending. After a crash the identity is installed from it at the next start. A server removed from this
  device is dropped from it. A server whose new-authenticator enrolment failed after the swap is kept in
  `unenrolled`: the backup codes stay for it (nothing else does), the next `_enrolAuthenticator` sends them
  while the authenticator is still the journal's, and *Done* does not clear the journal until it is empty.

**What others see.**

- **The person's other devices** sign in with the old identity, get `identity_mismatch`, and `SignInPane`
  offers *Pair again*: pairing brings the new root and the device keeps its message history
  (`signInWithDevice` stages a new device key for it).
- **Contacts** get the usual changed-key prompt. Nothing is accepted automatically. The dialog adds what
  the server says about the change and when (`IdentityEvidence.resetReason`, `resetAt`), worded as the
  server's claim, only where it is about the key on screen.
- **In a channel**, the person's old devices are still in the group until somebody commits their
  removal. `ChannelGroups._ensureJoined` joins, then removes them (`retiredMembers`, `removeMembers`)
  before anything is sent, and sends nothing while it cannot.

The screen's last step lists each server with how it ended.

## Reclaiming an account

The last way back, for someone who lost every device, the recovery words and any backup: they start a
new identity, and the server's owner — satisfied it is them — runs `reclaim <username>` in the server's
console, which prints a one-time claim code `RDC1-<account id>-<secret>`, good for a day (the server's
[E2EE doc](../../RaindropServer/docs/e2ee.md#reclaiming-an-account)).

- **Joining with it.** `ServerAuthScreen`, for a server where this identity has no account yet, offers
  *I have a claim code from the owner*. [`ClaimCode`](../lib/features/onboarding/models/claim_code.dart)
  reads it (case and spaces forgiven); `ConnectServerFlow.useClaim` makes the account it names the one
  to join (deleting any keys already made for the derived one), and `signInWithDevice` certifies the
  device for that id (`createIdentityFromRoot(userId:)`, the Rust core's
  `create_identity_from_root_for`) and sends `claim_code`. The server resets the old identity — every
  member sees the safety number change — and the account, username and roles are this identity's.
- **The account id is not derivable.** The vault carries each server's `accountId`
  (`VaultServer.accountId`, written by `VaultController` from the profile's id), and everything that
  adds a server from the vault — sync, pairing, recovery words (`RecoverScreen` takes this server's id
  from the vault that comes with the root), the cloud backup — uses it before the derivation.
  `ServerSessionController` and the recovery wait pass the profile's id too. A vault written before
  this had none, which means the derived id, as it then always did.
- Old encrypted history stays unreadable to the new identity.

## Limits

- Losing every device **and** the recovery words loses the identity. Losing every device and the
  authenticator **and** its backup codes means [a wait](#waiting-out-a-lost-authenticator) before the
  words add a device (none at all on a server whose owner switched it off). The
  [cloud backup](#cloud-backup), when on, stands in for the words; with nothing at all left, the
  server's owner can let a new identity [reclaim the account](#reclaiming-an-account), one server at a
  time, without its old history.
- A device that stops a wait only reaches the servers it has a session with; a wait on a server none of
  the person's devices has opened since runs its course unseen.
- Every paired device holds the root. Removing a device from a server stops its sessions there, but a
  device stolen while unlocked still has the identity; the remedy is [replacing the
  identity](#replacing-the-identity), which has limits of its own:
  - What the stolen device already has stays readable.
  - **The words are needed.** New words made after the old ones were lost do not change the authorities on
    servers already joined: those still answer to the words in force when they were set. *Other words*
    lets a refused server be retried. Without the words, the owner's [claim code](#reclaiming-an-account)
    is the way.
  - With no authenticator the words alone suffice; so they do for 30 days after an account first sets one
    up, since a thief may be who did it. Only the oldest five authenticator changes in 30 days are kept.
  - **New words alone do not shut out leaked ones**: somebody with the old words can still replace the identity
    on an account without an authenticator. Replacing the identity is what stops them.
  - Until an account has an authority, a thief holding the device could set one first.
  - A thief can still leave a server or erase the account before being shut out.
  - An offline server accepts the stolen device until it is reached. Servers without the capability keep
    the old identity: use *I lost a device*, or a claim code. Servers removed from this device must be
    added back before replacing; with none left here it refuses to begin.
- **Servers not on this device keep the old identity**: those hidden here and those the vault calls removed (from all
  devices, or by a thief who holds the root). The replace screen names them, by name and address when the vault knows
  a name, once each and sorted: "Not on this device: …. Your account there would keep the old identity, and whoever has
  the stolen device could still use it. If you still use one, add the server back before you go on." The stolen-device
  path offers the vault's removed servers for the same reason.
- Removing a server from a device deletes that device's keys for it, so adding it back registers a new
  device there (the old one is revoked on the way out when the server is reachable). A server allows
  ten devices per account.
- Message history follows a newly paired device only over the network the two share, and only while both apps are
  open; files are not copied (a message carries each file's key and the server still has the file); synced history
  is the other device's word, not proved again by MLS once its keys are gone. A device that was paired before device
  sync existed, or joined with the recovery words or a cloud backup, is approved by comparing a number on both screens, which is new for each connection.
  See [Device sync](device-sync.md#the-number) and [its limits](device-sync.md#limits).

## Tests

Device sync has its own: [Device sync](device-sync.md#tests).

`test/features/identity/identity_replacement_test.dart` (the journal: written, resumed after a close, its
secrets dropped once nothing is pending; the recipient carried by pairing and the backup; when a code
is asked for; the refusal with no server; the servers named as left on the old identity; what each status says), `lost_device_test.dart` (which devices are removed, the vault's device
ids and removals, what is left to do surviving a restart, the result dialog) and
`test/integration/identity_replacement_test.dart` (against a live server: the owner keeps the account and a
thief loses it, a lost reply, an account with no authority, a thief who changed the authenticator, words
alone, words that guard nothing, and the app doing it when a session opens),
`test/features/identity/identity_logic_test.dart` (authenticator codes against RFC 6238, the pairing
code, vault merging, the pairing payload), `recovery_check_test.dart` (typing the words back, the
reminder schedule, the emergency kit, the stored wait), `cloud_backup_test.dart` (what the backup
holds, including a server kept here that another device removed, and its size limit, when it is written, refreshed and taken back, the restore offer), `identity_screens_test.dart` (the sign-in pane's
waiting and stopped states) and `test/integration/identity_test.dart`, which runs the
whole flow — two devices, the vault, recovery with an authenticator and a backup code, a wait that one device
stops and another sees through, pairing through the relay — against a live server with the real Rust core (`RAINDROP_TEST_SERVER`; see
[crypto](crypto.md#tests)).
