# Identity, devices and signing in

There are no passwords. A person has one identity, held by their paired devices. Every server account is derived from
it, and a device signs in by signing a challenge with a key that the identity certified.

The feature is in [`lib/features/identity/`](../lib/features/identity/), on top of
[`core/crypto/identity_crypto.dart`](../lib/core/crypto/identity_crypto.dart),
[`core/crypto/totp.dart`](../lib/core/crypto/totp.dart) and
[`core/storage/identity_store.dart`](../lib/core/storage/identity_store.dart). The cryptography is the Rust core's
([RaindropCrypto: root identity](../../RaindropCrypto/docs/root-identity.md)). The server's half is in its
[Users](../../RaindropServer/docs/users.md#signing-in-with-a-device-key) and
[E2EE](../../RaindropServer/docs/e2ee.md#identity-vault-authenticator-and-pairing) docs.

## Contents

- [What a device holds](#what-a-device-holds)
  - [The login keychain on released Macs](#the-login-keychain-on-released-macs)
- [First run](#first-run)
- [Unlocking](#unlocking)
- [Signing in](#signing-in)
- [The vault](#the-vault)
  - [What it carries](#what-it-carries)
  - [Syncing with a server](#syncing-with-a-server)
  - [Removing and adding servers](#removing-and-adding-servers)
  - [The recovery entry](#the-recovery-entry)
  - [Times and ties](#times-and-ties)
- [Pairing a device](#pairing-a-device)
  - [On the new device](#on-the-new-device)
  - [On the existing device](#on-the-existing-device)
  - [Copying the message history](#copying-the-message-history)
  - [Taking the payload on](#taking-the-payload-on)
- [Recovery words](#recovery-words)
  - [Recovering](#recovering)
  - [Recovering after a theft](#recovering-after-a-theft)
  - [New recovery words](#new-recovery-words)
  - [Older words](#older-words)
  - [Keeping the words](#keeping-the-words)
- [Authenticator](#authenticator)
- [Waiting out a lost authenticator](#waiting-out-a-lost-authenticator)
  - [On the waiting device](#on-the-waiting-device)
  - [On the person's other devices](#on-the-persons-other-devices)
- [Cloud backup](#cloud-backup)
  - [What is kept, and where](#what-is-kept-and-where)
  - [Turning it on and off](#turning-it-on-and-off)
  - [Restoring](#restoring)
- [I lost a device](#i-lost-a-device)
- [Replacing the identity](#replacing-the-identity)
  - [The recovery authority](#the-recovery-authority)
  - [What the person does](#what-the-person-does)
  - [On each server](#on-each-server)
  - [The journal](#the-journal)
  - [What others see](#what-others-see)
- [Reclaiming an account](#reclaiming-an-account)
- [Limits](#limits)
  - [Losing everything](#losing-everything)
  - [A stolen device](#a-stolen-device)
  - [Devices and history](#devices-and-history)
- [Tests](#tests)

## What a device holds

`IdentityStore` keeps these in the platform keystore. Removing a server never touches them.

| Key | What |
|---|---|
| `client.root` | The 32-byte root secret every account is derived from |
| `client.recovery_seed` | What the device keeps of the recovery key: enough to seal the root on a server joined later, not the 24 words |
| `client.recovery_time` | When the person last made new recovery words, as `<id of the seed>:<ms>`. Absent when they never have |
| `client.recovery_recipient` | The public half of a key only the 24 words can open: enough to give a server a [recovery authority](#the-recovery-authority), not to use one. Absent in an identity made before this was kept |
| `client.identity_replacement` | A [replacement of the identity](#replacing-the-identity) in progress, until every server has been seen to |
| `client.authenticator` | The [authenticator](#authenticator)'s secret, when there is one |
| `client.device_sync` | This install's [device sync](device-sync.md#who-is-let-in) key, the approved devices and the unused pairing tickets |
| `client.install_id` | A random id for this install, for the device list. Not secret, sent to no server |
| `client.pin_lock` | A token sealed under the app PIN, only on a device that unlocks with one |

`client.recovery_time` is written before the seed and ignored when its id is not the stored seed's, so the two cannot
disagree.

`client.device_sync` keeps, with each approved device, the devices it came through, and with each ticket, when it was
given out. Removing any device cancels the tickets. All of it is tied to the root: with another root it starts again
with nobody approved.

`identityProvider` (`IdentityController`) is the identity, or `null`. If the app closed between writing a replacement
down and installing the identity it brings, `build` finishes the install. While the identity is `null`, `HomeShell`
shows [`WelcomeScreen`](../lib/features/identity/screens/welcome_screen.dart). It puts everything else behind
[`LockGate`](../lib/features/identity/widgets/lock_gate.dart).

### The login keychain on released Macs

macOS opens its data protection keychain, where these items normally live, only to an app signed by a team. Released
Mac builds are [signed ad hoc](ci-and-releases.md#workarounds-in-the-build), so they are refused with error -34018. As a
stopgap they are built with `--dart-define=RAINDROP_LOGIN_KEYCHAIN=true` (`usesLoginKeychain` in `platform_info.dart`),
and [`LoginKeychain`](../lib/core/storage/login_keychain.dart) keeps every secret of the app, those of
[`SecureStore`](storage.md) included, in one item of the login keychain, `raindrop.keystore`.

- macOS takes each ad-hoc signed version for a different app, so after an update it asks for the Mac's password before
  handing the item over. That is why there is one item and not one per secret.
- A refused read is an error, never an empty keystore, and nothing is written over an item that could not be read.
  `HomeShell` then shows
  [`IdentityUnreadableScreen`](../lib/features/identity/screens/identity_unreadable_screen.dart), which offers to try
  again, instead of `WelcomeScreen`, where a new identity would replace the stored one.
- There is no [cloud backup](#cloud-backup): iCloud does not sync the login keychain.
- The two keychains do not share anything. A Mac that moves between a build signed by a team and a released one does
  not find its identity again, and has to be paired or recovered.

## First run

`WelcomeScreen` offers three ways to get an identity. When there is a [cloud backup](#cloud-backup) to restore, that is
a fourth and comes first.

- **I'm new**: `IdentityController.create()` makes a root and a recovery key and shows the 24 words once
  (`showRecoveryWordsDialog`; see [Keeping the words](#keeping-the-words)). On Apple devices and Android it then offers
  the cloud backup.
- **I use Raindrop on another device**: [pairing](#pairing-a-device).
- **Use my recovery words**: [recovery](#recovery-words).

## Unlocking

The app shows nothing and signs in nowhere until the device is unlocked, once per launch
([`AppLock`](../lib/features/identity/controllers/app_lock.dart), `appLockProvider`, a `bool`). `confirmUnlock` asks
again before:

- pairing a device, or approving one to [sync](device-sync.md#who-is-let-in),
- showing new recovery words,
- setting up or removing the authenticator, or making new backup codes,
- removing a lost device, or replacing the identity,
- turning the cloud backup on in Settings,
- changing the PIN,
- leaving a server.

| `UnlockMethod` | When | How |
|---|---|---|
| `system` | `local_auth` says the device is supported: iOS, Android, macOS, Windows with a screen lock | Face ID, Touch ID, fingerprint or Windows Hello, falling back to the device passcode |
| `pin` | Otherwise (Linux, or a phone with no screen lock), once a PIN is set | An app PIN, checked by opening a blob sealed with Argon2id in the Rust core |
| `none` | Otherwise, before a PIN is set | `LockGate` insists on choosing one |

There is no way to run the app with neither. A PIN has at least 6 characters and is not one digit repeated.

Right after **I'm new** makes an identity, a device the system unlocks counts as unlocked
(`AppLock.trustNewIdentity`). The person who just made it is the one the lock is for, and the system's prompt would only
cover the new recovery words. A device with no system unlock still has to choose a PIN.

The keystore guards the root at rest. The PIN is the app's own check that the person at the device is its owner, and
does not encrypt the root.

Android's `MainActivity` is a `FlutterFragmentActivity` for the biometric prompt. Its manifest declares
`USE_BIOMETRIC`, and iOS declares `NSFaceIDUsageDescription`.

## Signing in

[`signInWithDevice`](../lib/features/identity/device_sign_in.dart) is the only sign-in:

1. If the server's crypto store has no device yet, `createIdentityFromRoot` makes this device's key and certifies it
   with the identity derived for this server.
2. `UserService.BeginAuth` returns a nonce. The device signs it together with the server's identity key, the one
   [pinned](network-layer.md#servertrust-following-a-certificate-change) for it. A server that an older build left
   without that pin gets it first, over a connection the system trusts.
3. `UserService.CompleteAuth` sends the signature and the certificate, which is ignored once the device is registered.
   It carries a username when the account is being made, and an authenticator code when the device holds the secret or
   the person typed one.

A code is good once per 30 seconds, so one this device computed may just have been spent. That refusal is waited out and
retried, not shown.

It is called:

- when adding a server, by [`ConnectServerFlow`](connecting-to-a-server.md),
- on every later launch and after every lapsed session, by `ServerSessionController`
  ([Servers & sessions](servers-and-sessions.md)). It runs whenever the stored token is missing or refused. A restarted
  server forgets every session, and nobody is asked anything,
- from `SignInPane`, for the rare cases that
  [need the person](servers-and-sessions.md#when-signing-in-needs-the-person).

## The vault

A [`Vault`](../lib/features/identity/models/vault.dart) is what follows a person from device to device. Each device
keeps a copy in `AppPrefs` (`identity.vault`), where none of it is secret, and every server they are on holds a copy
sealed under the root.

### What it carries

- **Servers**: address, pinned fingerprint and identity key, nickname, account id, and whether the person removed the
  server from all their devices (`VaultServer.removed`). A server is only in the vault once this device holds both pins
  for it. That is so from the moment it is added, whether or not the system trusts its certificate. One added by an
  older build, which did not pin a certificate the system trusted, is
  [pinned](network-layer.md#servertrust-following-a-certificate-change) and goes in when its session next opens.
- **Devices**: install id, name, platform, whether the person took the device off their accounts (`removed`), and its id
  on each server (`deviceIds`, by `host:port`, written once a session there has confirmed it). A server lists devices
  without names, so [I lost a device](#i-lost-a-device) goes by these ids. Device names are kept here and nowhere else:
  no server is told what a device is called.
- **Settings** (`Vault.settings`): the chosen theme and the person's own themes, the layout, how each member sounds and
  looks in calls, whether others see typing, and how long messages are kept. The newest change wins. They may take 64
  KiB at most, since a server keeps 256 KiB for a vault. `VaultFollower` makes each device follow them, so they reach
  devices that never share a network. See [Settings that follow](device-sync.md#settings-that-follow).
- **Which authenticator the person has**, as a fingerprint of its secret.
- **Which recovery words are theirs**, only in the sealed copies and once they have made new ones: the seed, its id and
  the time (`Vault.recovery*`; the newest wins).

The "verified" pins of other members are not in the vault. They travel by [device sync](device-sync.md), between devices
on the same network.

A build from before a field existed drops that field when it writes the vault ([limits](device-sync.md#limits)).

### Syncing with a server

`VaultController.sync(session)` runs each time a session's device setup completes. It reads that server's copy, merges
it with the local one and adds any server this device had not heard of, with the pins from the vault. That server's
session then opens by itself. If the server's copy was behind, the merged vault is written back, together with the root
sealed under the current recovery seed.

`sync` returns whether that server's copy is known to be sealed for the current words, because it was written now or was
already up to date.

A merge keeps the newer of two entries and never drops one, so the vault only grows.

### Removing and adding servers

- **Removing a server from one device is local.** It is recorded in `AppPrefs.hiddenServers`, which stops the vault
  putting it back. Adding the server again un-hides it.
- **Removing it from all devices** sets `VaultServer.removed`, for the entry's own account only and not for whatever
  else answers at its address.
- **Adding a server** writes its entry anew, not removed and newer (`VaultController.addedHere`, from
  `ConnectServerFlow.persist` and `RecoverScreen`). Nothing else the vault brings counts as adding.
- **What would erase messages**, a removed server or a shorter time to keep them, is
  [asked about first](device-sync.md#nothing-is-erased-without-asking) on each device.

### The recovery entry

What a sealed vault says of the recovery words comes only from the identity (`ClientIdentity.recoverySeed` and
`recoveryUpdatedAtMs`). The local copy of the vault has no such entry.

A sync that reads a newer entry hands it to `IdentityController.takeRecoverySeed`, then seals with the identity as it is
by then. Syncs run unawaited, one per server. So `takeRecoverySeed` refuses a seed that is not newer or that comes from
a vault of another root, and a sync stops when the identity it began with has been replaced. Every change of the
identity runs one at a time (`IdentityController._serial`).

### Times and ties

A thief could write a time far in the future, which would then win every merge for good. So whoever reads a vault (a
server's copy, another device's, a pairing payload or this device's own) treats any time more than 24 hours ahead of its
own clock as 0 (`timeFrom`, `maxClockAhead`):

- a server or device timed so stays as the oldest entry there is, so anything real takes its place, and a removal on it
  does not count,
- a recovery time of 0 means there is no recovery entry,
- a setting without a time is left out.

What is written over an entry is always timed after it (`timeAfter`), even when that is ahead of this clock. When two
entries have the same time, a removal wins, then the entry that says more, then the one written larger, so that two
devices settle on the same one.

## Pairing a device

Neither device needs a camera, because the code can be typed. It lasts five minutes.

### On the new device

The person enters one server they already use
([`PairNewDeviceScreen`](../lib/features/identity/screens/pair_new_device_screen.dart)). The device makes a pairing
offer and leaves it on that server (`DeviceService.StartPairing`, anonymous). It shows
`RDP2-<pairing id>-<commitment>-<code secret>` as text and as a QR code, and polls `TakePairingApproval`. The 16-byte
code secret (base32) travels only in the code and never to the server. Codes of version 1 are refused.

### On the existing device

Settings → Identity & devices → Pair a device:

1. The code is typed, or scanned where `canScanCodes` (`scanCode`).
2. The offer is looked for on each server this device is signed in to.
3. `readPairingOffer` checks it against the code's commitment, which catches a relay that swapped the offer.
4. The person confirms the new device's name and unlocks.
5. A `PairingPayload` is sealed to the offer and the code secret, and posted (`ApprovePairing`). It holds the root, the
   recovery seed, its time and the recovery recipient, the authenticator secret, and the vault.

### Copying the message history

The approval question has a *Copy my message history* choice, on by default. With it, the payload also carries a
`SyncInvitation`: a one-time ticket, where the approving device is listening, and the devices it approved. The ticket is
cancelled by any removal of a device, or if the approval does not complete. The new device then gets the whole message
history straight from the approving one over the network they share, with a progress dialog on each
([Device sync](device-sync.md#pairing)).

Without the choice, or from a build that cannot do this, the new device has the identity and the server list but no
history.

### Taking the payload on

The new device opens the payload, adopts the identity, and `adoptServers` adds every server in the vault. It refuses
(`verification`) an approval that the relay sealed itself, because the relay cannot know the code secret.

A device that already lists a server may hold messages, so it is first asked *Is this your own device?*
(`takePairingPayload`). The other device gets all its messages and, with another identity, the account here. It is asked
also when the identity is the same, because the other device may lack the history. *Cancel* changes nothing, and the
screen offers to start again. A device with no server is not asked.

## Recovery words

### Recovering

[`RecoverScreen`](../lib/features/identity/screens/recover_screen.dart) asks for one server address and the 24 words.
The words give a recovery seed, and the seed a lookup id for that server (`DeviceService.GetSealedRoot`, anonymous). The
sealed root opens with the seed.

The device adopts the identity without the authenticator secret, which the words must not be able to reach. The recovery
recipient is made from the words typed.

The server's certificate and identity key are pinned as when [adding a server](connecting-to-a-server.md#saving-the-server),
after the same check of what it says about itself (`ServerTrust.checkFirstContact`).

`GetSealedRoot` returns the vault beside the sealed root. `RecoverScreen` opens it with the root and records the server
recovered from with `addedHere`, so that server stays even if the vault calls it removed. `VaultController.adoptServers`
then adds every other server in it.

### Recovering after a theft

Ticking *A device of mine was stolen* goes straight to [replacing the identity](#replacing-the-identity).

The account is the one that the server's recovery authority names (`findStolenAccount`,
[`stolen_account.dart`](../lib/features/identity/stolen_account.dart)). The sealed root and the vault are only hints,
because a thief holding the words can overwrite them. Junk, or a vault naming another account, is ignored. The vault's
or the root's account is used only when the server has no authority for the words.

The vault's other servers are hints as well, so the person is asked which are theirs (`vetStolenVault`,
`stolen_servers_dialog.dart`):

- All of them are offered, ticked. Those the copy calls removed are marked "Removed from all your devices": a thief with
  the root can put that mark on any server, and the account is still there.
- Only those left ticked go on. A removed one is written as not removed and newer, so that the replacement reaches it.
- Each of them is asked for the account its own authority names, all at once, pinned to the vault's fingerprint and
  identity key, for 8 s at most. A server that cannot be reached or answers as another one keeps the vault's id.

### New recovery words

Settings → Identity & devices → New recovery words:

1. Asks for the current words. "I don't have them" skips this.
2. Syncs every reachable server, so that times already out there are known.
3. Shows the new words and has some of them typed back. Only then are they installed.
4. Syncs every reachable server again. Each server's sealed root is replaced as the vault syncs with it, and until then
   the old words still open that server's copy.
5. On every server reachable now, takes away the old words' power to replace the identity. `rotateRecoveryAuthority`
   ([`recovery_authority.dart`](../lib/features/identity/recovery_authority.dart)) has the old words sign the new
   authority in place of the old one, with a code when the account has an authenticator.

If the identity holds other words after the second sync, another device changed them later. The person is then told that
the new words did not take effect, and the older ones are not retired.

"Your older recovery words no longer work anywhere" is only said when every server's sealed root and authority were
replaced. Otherwise a dialog names the servers where older words can still recover the account or replace the identity.

### Older words

`ensureRecoveryAuthority` notices a server whose authority is not the current words' when its session opens
(`olderWordsProvider`). *Retire older recovery words* then lists that server and asks for the older words again, because
they are deliberately never kept for later. An unreachable server accepts the old words until it is reached and they are
typed. Without them the authority stays, and [`reclaim`](#reclaiming-an-account) is the way.

### Keeping the words

The words are typed or pasted as they come. Case, extra spaces and the "7." numbering the dialog shows are forgiven
(`normalizeRecoveryWords`, [`models/recovery_check.dart`](../lib/features/identity/models/recovery_check.dart)).

Words nobody wrote down are no way back, so the app helps make sure that they were:

- **They are laid out to be copied**, in as many columns as fit and never fewer than two, so that a phone's narrow
  dialog does not list 24 lines.
- **They are typed back.** `showRecoveryWordsDialog` shows the words and then asks for three random positions
  (`confirmationPositions`). Only the right words close it. There is a way back to the words, but no way out without
  them.
- **There is an emergency kit** ([`emergency_kit.dart`](../lib/features/identity/emergency_kit.dart)), a one-page PDF
  saved where the person chooses: a save dialog on the desktops, the system's own on phones. It holds the words, what to
  do, and the servers in the vault and those kept on this device (`VaultController.activeAndListed`). Recovering needs
  one address, and there are blank lines for more. The backup codes dialog offers the same kit with the codes. The kit
  can only be made while the words or codes are on screen: the device keeps the seed and never the words, and servers
  keep only hashes of the codes. It is made with the pure-Dart `pdf` package and the PDF's built-in Helvetica, which has
  no Unicode, so only words, codes and addresses go in it.
- **They can be checked.** *Check my recovery words* takes all 24, turns them into a seed and compares it with
  `client.recovery_seed` on the device (`recoveryWordsMatch`). Nothing is sent.
- **There are reminders.** `AppPrefs` records when the current words were confirmed (`identity.recovery_words_set_at`)
  and last checked (`identity.recovery_checked_at`). `recoveryCheckDueProvider` (`recoveryCheckDue`) puts a nudge at the
  top of Identity & devices a month after the words were made, half a year after each later check, and at once on a
  device that never saw a check.
- **A person with one device is asked to pair another**, in the same place. That is when neither the vault nor any open
  server's device list (`ownDevicesProvider`, which follows `e2ee.device.added` / `revoked` for this account) knows
  another one.

## Authenticator

The authenticator is optional and recommended. With it, the recovery words alone cannot add a device.

- **Setting it up** (Settings → Identity & devices → Authenticator): a new 20-byte secret is shown as an `otpauth://` QR
  code and a base32 key, and the person types a code to prove that their app has it. The secret and ten one-time backup
  codes are enrolled on every server reachable now. The backup codes are shown once, with the
  [emergency kit](#keeping-the-words) on offer. Setting up warns that an authenticator on a phone is lost with the
  phone.
- **New backup codes**, on a device that holds the secret: the same secret is enrolled again with ten new codes on every
  server reachable now. The device computes the code that enrolling asks for. A server that is not reachable keeps the
  old codes.
- **A server joined or reached later** is enrolled by `DeviceSetupController` when its session opens, without backup
  codes, since the device does not keep them.
- **A paired device** receives the secret in the pairing payload and computes codes itself, so adding a server asks
  nothing.
- **A recovered device** does not have the secret. Adding it to an account asks for a code or a backup code
  (`ServerAuthScreen`, `SignInPane`).
- **When it is lost**, any device still paired sets up a new one, and needs no old code. With no device and no backup
  code left, see [Waiting out a lost authenticator](#waiting-out-a-lost-authenticator).
- **When it was replaced or removed on another device**, the vault's authenticator fingerprint says so, and a device
  holding the old secret drops it and does not enrol it again.
- **Removing it** disables it on every server reachable now. A server that was not reachable keeps asking for a code
  until an authenticator is set up again.

## Waiting out a lost authenticator

This is for a person who has the recovery words and nothing else: every device, the authenticator and its backup codes
are gone. The server can let such a device in after a wait, a week by default and set by its owner (see the server's
[E2EE doc](../../RaindropServer/docs/e2ee.md#recovering-without-the-authenticator)). The account's other devices are
told about it and can stop it.

### On the waiting device

- **Starting.** `SignInPane`, asking for a code, offers *I lost my authenticator and codes*. After a confirmation that
  explains it, `ServerSessionController.requestRecovery` signs a fresh challenge with this device's key
  (`requestRecoveryWithDevice`, beside `signInWithDevice`) and calls `UserService.RequestRecovery`.
- **All servers at once.** [Recovering](#recovering) added every server in the vault. The pane now also starts the wait
  on every other server in the list that asks this device for a code, so the person waits once and not once per server.
- **While it runs** (`recovery_pending`), the pane says when it ends, with *Check now* and *Enter a code instead*. The
  date is kept for each server in `AppPrefs` (`identity.recovery_waits`). `ServerSessionController` sets a timer for the
  end and signs in by itself then. A later launch simply signs in, which the server now allows with no code. Signing in
  clears the stored date.
- **Afterwards** the device has no authenticator secret. Identity & devices → Authenticator sets up a new one.
- **Stopped** (`recovery_cancelled`): the pane says that another device stopped it and asks for a code.

### On the person's other devices

[`pendingRecoveriesProvider`](../lib/features/security/controllers/recovery_watch.dart) reads a server's running waits
(`DeviceService.GetRecoveryStatus`) and follows `e2ee.recovery.changed`. The main view listens to the open server's and
asks at once ([`askAboutRecoveries`](../lib/features/security/widgets/recovery_alert.dart)):

- *It was me* remembers the answer (`identity.acknowledged_recoveries`).
- *Stop it* cancels on every server this device has a session with (`CancelRecovery`) and points to
  [replacing the identity](#replacing-the-identity), since the words have leaked.

Identity & devices shows the same as a nudge with *Stop*. Only servers with a session already open are asked, because
signing in to every server just to look would show the person online everywhere. The server on screen always has one.

## Cloud backup

A copy of the identity in iCloud Keychain (iOS, macOS) or Google's Block Store (Android), both end-to-end encrypted. A
new phone or computer signed in to the same Apple or Google account gets it back without the recovery words. It is off
until the person turns it on, and everywhere it is offered the app says what it costs (`cloudBackupExplanation`): the
identity becomes as safe as that account. Windows and Linux have nowhere to keep one, and Identity & devices says so.

### What is kept, and where

An [`IdentityBackup`](../lib/features/identity/models/identity_backup.dart) is a version byte and JSON with:

- the root, the recovery seed with its time, and the recovery recipient, so that a restored device can give servers an
  authority,
- the person's servers with their pins (`VaultController.activeAndListed`): the vault's active ones and those listed on
  this device. A server that another device removed but this one keeps is written as not removed, or restoring would not
  bring it back. The vault itself is not changed.

Block Store takes 4 KB per entry, so as many servers go in as fit, most recently changed first. One reachable server is
enough, since its vault brings the rest.

The authenticator secret is never in it. As with the words, a restored device still needs a code, a backup code or
[the wait](#waiting-out-a-lost-authenticator).

[`CloudBackupStore`](../lib/core/storage/cloud_backup_store.dart), chosen by `cloudBackupPlatform` in
`platform_info.dart`, writes it:

- **Apple**: a synchronizable keychain item (`raindrop.identity_backup`, flutter_secure_storage with
  `synchronizable: true`), kept apart from the device-only `client.*` items. Syncing needs iCloud Keychain on and a
  build signed with a team. An unsigned debug build is refused, which shows as *unavailable*.
  Released Mac builds [use the login keychain](#the-login-keychain-on-released-macs) and offer no backup.
- **Android**: one Block Store entry (`com.raindrop.identity_backup`) through `MainActivity`'s `raindrop/block_store`
  channel (`BlockStoreChannel.kt`, `play-services-auth-blockstore`). Nothing is written unless Block Store would encrypt
  it end to end, which takes Android 9+ with a screen lock. The channel refuses, and the controller reports
  *needs a screen lock*. It is restored when a new phone is set up from the Google Account.

### Turning it on and off

[`cloudBackupProvider`](../lib/features/identity/controllers/cloud_backup.dart) is one of:

| State | Meaning |
|---|---|
| `off` | None is kept |
| `on` | It holds this identity's root |
| `otherIdentity` | It holds another root. Turning it on replaces that, and says so |
| `needsScreenLock` | Android with no screen lock |
| `unavailable` | The platform refused |
| `unsupported` | Windows and Linux |

- `enable` runs after the explanation and an unlock.
- `disable` deletes the backup here and, at the platform's next sync, everywhere.
- `refresh` runs after each vault sync and after new recovery words, and writes only what changed. On an Android phone
  whose screen lock is gone it deletes the backup, so that it is not uploaded in the clear.

**After replacing the identity** the copy of the old root is deleted (`CloudBackupController.deleteCopyOf`, only when it
holds that root). The new identity is not put there by itself: a stolen device may be signed in to the same Apple or
Google account and would be handed it. Turning the backup on again says so, and asks the person to take the stolen
device off that account first (`cloudBackupExplanation`, `afterReplacing`).

This has not been checked against a real iCloud Keychain or Block Store.

### Restoring

`WelcomeScreen` offers *Restore from iCloud Keychain* (or the Google Account) first (`restorableBackupProvider`,
`restoreFromBackup`). The identity is adopted and the listed servers are added as a synced vault would add them.

## I lost a device

Settings → Identity & devices → *I lost a device*
([`startLostDevice`](../lib/features/identity/widgets/lost_device_flow.dart),
[`LostDeviceController`](../lib/features/identity/controllers/lost_device.dart)) is for a device that is gone. From any
device the person still has, it signs the lost one out of every server and keeps it out. It does not take the identity
back: for that see [Replacing the identity](#replacing-the-identity), which the last dialog offers.

1. **Which device.** The person picks one from the vault, or every device but this one, which is the safe choice when
   unsure. `devicesToRemove` matches the vault's device ids to the server's list. The vault is a guide and not proof, so
   a device it cannot account for is counted and shown.
2. **Cut it off.** Its device sync connections end and its key leaves the approved list before any server is asked, so
   it stops receiving over the local network at once. Then it is removed on each server (`RevokeDevice`). It is marked
   removed in the vault last, because which device is which is read from the vault entry. The mark is newer than that
   entry and than its approval to sync.
3. **A new authenticator.** The lost device still holds the old secret and could add itself back, so the person sets up
   a new one, in the same dialog as [Authenticator](#authenticator). On each server the device is removed first, the
   authenticator is enrolled, and then the account's devices are listed again and any that joined in between are
   removed.
4. **A server that did not answer** stays pending (`AppPrefs` `identity.lost_device_pending`, with no secret in it). It
   is finished the next time its session opens (`resume`) and shows as a nudge until then.

Nothing else changes: the identity, the servers and the messages stay the same.

What this means for device sync:

- The lost device's key is never approved again, on this device and on each that hears of it directly. A device that
  only reads the removal in the vault takes the lost one off, without a ban, until the two meet
  ([why](device-sync.md#two-ways-to-be-out)).
- Every device it introduced goes with it, since it may have planted one
  ([Device sync](device-sync.md#a-device-goes-with-the-one-that-introduced-it)). Its row in the dialog names them before
  it is chosen ("… was added through it and has to be paired again"). They stay signed in to the servers.
- A device removed by mistake, or one of the person's own that a lost one introduced, has a way back to direct sync. On
  that device, *Sync…* on the other's row and then *Start again on this device* gives it a new sync key, which the
  others approve by comparing the number ([why and how](device-sync.md#coming-back-after-being-banned)).

## Replacing the identity

This is for a device stolen while unlocked. Every paired device holds the root secret, the recovery seed and the
authenticator's secret, but not the 24 words or the backup codes. A thief therefore has the identity, and revoking the
device does not take it back.

Settings → Identity & devices → *Replace my identity*
([`ReplaceIdentityScreen`](../lib/features/identity/screens/replace_identity_screen.dart)) gives the person a new root on
every server. Each account keeps its id, username, roles and authorship. The person's devices and the sessions the thief
holds are shut out.

The server's side is [Replacing the identity](../../RaindropServer/docs/e2ee.md#replacing-the-identity). The keys and
the signature are [RaindropCrypto's](../../RaindropCrypto/docs/root-identity.md#replacing-the-identity).

### The recovery authority

The words become an X25519 recipient, and every device keeps the public half (`ClientIdentity.recoveryRecipient`). On
each server with the `identity.replacement.v1` capability, when a session opens, a device gives the account a random
Ed25519 authority sealed to that recipient (`ensureRecoveryAuthority`,
[`recovery_authority.dart`](../lib/features/identity/recovery_authority.dart)). A device can only put one where there is
none, so a thief's device cannot overwrite it. Changing it takes the current words' signature
([a rotation](#new-recovery-words)).

A device asks the person to type their words once when it has no recipient:

- because the identity was made before it was kept, or
- because the device took on a newer recovery seed from the vault. `takeRecoverySeed` drops the recipient then, so that a
  stolen device cannot plant its own.

Paired devices stop sealing the root under old words once they read the newer seed. An older app build drops the vault's
recovery entry and reseals under the old seed. The preferences copy of the vault says nothing of the recovery words.

### What the person does

1. They give the old words and, for an account with an authenticator, a code (left empty with none). A backup code is
   better than an authenticator one, which lapses while the new words are saved. Words that no server knows are refused
   up front. With no device left, *A device of mine was stolen* on the recovery screen gets here from the words alone.
2. They get new recovery words (typed back), a new authenticator and new backup codes, and then one confirmation that
   says what it costs. Until then nothing has changed.
3. `IdentityReplacementController.begin` runs with [device sync](device-sync.md#one-conversation) off, because the
   stolen device may be connected to this one. That cuts it off before anything else. Then:
   - every server's account id is written into the vault, since it no longer follows from the root,
   - the cloud copy of the old root is deleted,
   - the [journal](#the-journal) is written to the keystore, and only then does this device take the new identity,
   - every other device is marked removed in the vault,
   - every server listed here is written into the vault as the person's again, not removed, newer and with this device's
     pins (`VaultController.addListedAgain`). A removal in there may be the thief's, and would keep the server from each
     device paired afterwards,
   - for the same reason, this device's own "Keep messages for" goes over a shorter one, and what the person
     [said no to](device-sync.md#nothing-is-erased-without-asking) is forgotten.

The screen's last step lists each server with how it ended.

**With no server on this device it refuses.** The identity is replaced on the servers listed here, so with none it would
be replaced nowhere while saying that it was. `ReplaceIdentityScreen` asks `VaultController.hasServersWith` before the
person writes down new words. `begin` throws `NoServerToReplaceOn` before it writes or deletes anything, so the
identity, the cloud copy and the vault stay as they were. The person adds their servers back first.

**Servers not on this device keep the old identity**: those hidden here, and those the vault calls removed, whether from
all devices or by a thief who holds the root. The screen names them, by name and address when the vault knows a name,
once each and sorted: "Not on this device: …. Your account there would keep the old identity, and whoever has the stolen
device could still use it. If you still use one, add the server back before you go on." The
[stolen-device path](#recovering-after-a-theft) offers the vault's removed servers for the same reason.

### On each server

A server is seen to when its session next opens
([`replaceIdentityOnServer`](../lib/features/identity/identity_replacer.dart), called from `ServerSessionController`):

1. The authority is found by the lookup id the old words give, and opened with them. A server with the capability but no
   authority gets one first, through this device's old session or, when the old root is known, a staged sign-in with it.
2. The new device key is *staged* beside the old one (`stageIdentityFromRoot`) and signs in with the authority's
   signature over the replacement. On success the staged identity is committed. The groups are rejoined, and messages and
   pins stay.
3. The new authenticator and backup codes are enrolled, and the profile is sealed again under the new root's key.

If the reply was lost, signing in with the staged key settles it: when the server already has that key, it is committed.
A code this device cannot make is asked for in `SignInPane`, once, and then tried on the server.

| Status | Meaning |
|---|---|
| `pending` | Not reached yet, or waiting for a code. It is finished when the server is reached |
| `done` | The account has the new identity |
| `unsupported` | The server lacks the capability and keeps the old identity. The person is told to use [I lost a device](#i-lost-a-device) there |
| `refused` | Its authority belongs to other words. *Other words* on its row retries with an earlier set |

### The journal

`client.identity_replacement` holds the new identity and the secrets the pending servers still need: the old words, the
old root when known, the old authenticator and the new backup codes. The old secrets are dropped as soon as no server is
pending. After a crash, the identity is installed from the journal at the next start. A server removed from this device
is dropped from it.

A server whose enrolment of the new authenticator failed after the swap is kept in `unenrolled`. Only the backup codes
stay for it. The next `_enrolAuthenticator` sends them while the authenticator is still the journal's, and *Done* does
not clear the journal until `unenrolled` is empty.

### What others see

- **The person's other devices** sign in with the old identity and get `identity_mismatch`. `SignInPane` offers *Pair
  again*. Pairing brings the new root, and the device keeps its message history (`signInWithDevice` stages a new device
  key for it).
- **Contacts** get the usual changed-key prompt, and nothing is accepted automatically. The dialog adds what the server
  says about the change and when (`IdentityEvidence.resetReason`, `resetAt`). That is worded as the server's claim, and
  only shown where it is about the key on screen.
- **In a channel**, the person's old devices are in the group until somebody commits their removal.
  `ChannelGroups._ensureJoined` joins, then removes them (`retiredMembers`, `removeMembers`) before anything is sent,
  and sends nothing while it cannot.

## Reclaiming an account

This is the last way back, for someone who lost every device, the recovery words and any backup. They start a new
identity. Once the server's owner is satisfied that it is them, the owner runs `reclaim <username>` in the server's
console. That prints a one-time claim code, `RDC1-<account id>-<secret>`, good for a day (the server's
[E2EE doc](../../RaindropServer/docs/e2ee.md#reclaiming-an-account)).

**Joining with it.** `ServerAuthScreen`, for a server where this identity has no account yet, offers *I have a claim code
from the owner*:

1. [`ClaimCode`](../lib/features/onboarding/models/claim_code.dart) reads the code, forgiving case and spaces.
2. `ConnectServerFlow.useClaim` makes the account it names the one to join, and deletes any keys already made for the
   derived one.
3. `signInWithDevice` certifies the device for that id (`createIdentityFromRoot(userId:)`, the Rust core's
   `create_identity_from_root_for`) and sends `claim_code`.
4. The server resets the old identity, and every member sees the safety number change. The account, username and roles
   are now this identity's.

Old encrypted history stays unreadable to the new identity.

**The account id cannot be derived after this.** The vault therefore carries each server's `accountId`
(`VaultServer.accountId`, written by `VaultController` from the profile's id). Whatever adds a server from the vault uses
it before the derivation: sync, pairing, the recovery words (`RecoverScreen` takes this server's id from the vault that
comes with the root), the cloud backup, and [adding a server by its address](connecting-to-a-server.md#step-1-the-address).
`ServerSessionController` and the recovery wait pass the profile's id too. A vault written before this had none, which
means the derived id, as it always was then.

## Limits

### Losing everything

- Losing every device and the recovery words loses the identity. The [cloud backup](#cloud-backup), when on, stands in
  for the words. With nothing left at all, a server's owner can let a new identity
  [reclaim the account](#reclaiming-an-account), one server at a time and without its old history.
- Losing every device, the authenticator and its backup codes means [a wait](#waiting-out-a-lost-authenticator) before
  the words add a device. On a server whose owner switched the wait off, they cannot.
- A device that stops a wait only reaches the servers it has a session with. A wait on a server that none of the
  person's devices has opened since runs its course unseen.

### A stolen device

Every paired device holds the root. Removing one from a server stops its sessions there, but a device stolen while
unlocked still has the identity. The remedy is [replacing the identity](#replacing-the-identity), which has limits too:

- What the stolen device already has stays readable.
- **The words are needed.** New words made after the old ones were lost do not change the authorities on servers already
  joined: those answer to the words in force when they were set. *Other words* lets a refused server be retried. Without
  the words, the owner's [claim code](#reclaiming-an-account) is the way.
- With no authenticator, the words alone suffice. They also do for 30 days after an account first sets one up, since a
  thief may be who did it. Only the oldest five authenticator changes in 30 days are kept.
- New words alone do not shut out leaked ones. Somebody with the old words can still replace the identity on an account
  without an authenticator. Replacing the identity is what stops them.
- Until an account has an authority, a thief holding the device could set one first.
- A thief can still leave a server or erase the account before being shut out.
- An offline server accepts the stolen device until it is reached. Servers without the capability keep the old identity:
  use *I lost a device* there, or a claim code. Servers removed from this device
  [must be added back](#what-the-person-does) before replacing, and with none left here it refuses to begin.

### Devices and history

- Removing a server from a device deletes that device's keys for it, so adding it back registers a new device there. The
  old one is revoked on the way out when the server is reachable. A server allows ten devices per account.
- Message history follows a newly paired device only over the network the two share, and only while both apps are open.
  Files are not copied: a message carries each file's key and the server still has the file. Synced history is the other
  device's word, not proved again by MLS once its keys are gone.
- A device that was paired before device sync existed, or that joined with the recovery words or a cloud backup, is
  approved by [comparing a number](device-sync.md#the-number) on both screens, which is new for each connection. See
  also [device sync's limits](device-sync.md#limits).

## Tests

Device sync has [its own](device-sync.md#tests). In `test/features/identity/`:

- `identity_logic_test.dart`: authenticator codes against RFC 6238, the pairing code, vault merging, the pairing
  payload.
- `identity_replacement_test.dart`: the journal (written, resumed after a close, its secrets dropped once nothing is
  pending), the recipient carried by pairing and the backup, when a code is asked for, the refusal with no server, the
  servers named as left on the old identity, and what each status says.
- `lost_device_test.dart`: which devices are removed, the vault's device ids and removals, what is left to do surviving a
  restart, the result dialog.
- `stolen_account_test.dart`: finding the account from the words alone, and which of the vault's servers go on.
- `recovery_check_test.dart`: typing the words back, the reminder schedule, the emergency kit, the stored wait.
- `recovery_seed_test.dart`: the recovery time and its seed, and which seeds from a vault are taken.
- `old_words_dialog_test.dart`: asking for the older words.
- `cloud_backup_test.dart`: what the backup holds, including a server kept here that another device removed, and its size
  limit; when it is written, refreshed and taken back; the restore offer.
- `identity_screens_test.dart`: the sign-in pane's waiting and stopped states.
- `recover_screen_test.dart`: recovering over a real connection, from a server with a certificate the system trusts and
  one with its own; both end up pinned.

In `test/integration/`, against a live server with the real Rust core (`RAINDROP_TEST_SERVER`; see
[crypto](crypto.md#tests)):

- `identity_test.dart` runs the whole flow: two devices, the vault, recovery with an authenticator and a backup code, a
  wait that one device stops and another sees through, and pairing through the relay.
- `identity_replacement_test.dart`: the owner keeps the account and a thief loses it, a lost reply, an account with no
  authority, a thief who changed the authenticator, words alone, words that guard nothing, and the app doing it when a
  session opens.
- `reclaim_test.dart`: a new identity takes the account back with a claim code.
