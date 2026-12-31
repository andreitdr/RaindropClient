# Identity, devices and signing in

There are no passwords. A person has one identity, held by their paired devices. Every server account is derived from it,
and a device signs in by signing a challenge with a key that the identity certified.

| Where | What |
|---|---|
| [`core/identity`](../crates/raindrop_core/src/identity) | The identity and its keystore entries, the lock, the vault, pairing, the authenticator, the journal of a replacement |
| [`core/person`](../crates/raindrop_core/src/person) | What a person changes about themselves on every server: words, authenticator, a lost device, the replacement, the copy in the cloud |
| [`core/servers`](../crates/raindrop_core/src/servers) | One server's part in it: `sign_in`, `device`, `pairing`, `recover`, `replacer`, `lost_device`, `vault_keeper` |
| [`app/screens`](../crates/raindrop_app/src/screens) | The screens: `welcome`, `lock`, `pair`, `recover`, `replace_identity`, and `settings/` |

The cryptography is [RaindropCrypto's](../../RaindropCrypto/docs/root-identity.md). The server's half is in its
[users](../../RaindropServer/docs/users.md#signing-in-with-a-device-key) and
[E2EE](../../RaindropServer/docs/e2ee.md#identity-vault-authenticator-and-pairing) docs.

## What a device holds

All of it is in the system's keystore ([storage](storage.md#the-keystore)). Removing a server never touches it.

| Key | What |
|---|---|
| `client.root` | The 32-byte root secret that every account is derived from |
| `client.recovery_seed` | Enough of the recovery key to seal the root on a server that is joined later. Not the 24 words |
| `client.recovery_time` | When the person last made new words, with the id of the seed it is about |
| `client.recovery_recipient` | The public half of a key that only the 24 words open: enough to give a server a [recovery authority](#the-recovery-authority), not to use one |
| `client.authenticator` | The [authenticator](#authenticator)'s secret, where there is one |
| `client.device_sync` | This install's sync key, and the devices it is approved with ([device sync](device-sync.md#who-is-let-in)) |
| `client.identity_replacement` | A [replacement](#replacing-the-identity) that is under way |
| `client.install_id` | A random id of this install, for the list of devices. No server is told |
| `client.pin_lock` | A token sealed under the app's PIN, only where the device unlocks with one |

`IdentityKeeper` is the only way to change the identity, one change at a time.

A keystore that cannot be read is an error and never an empty one. The app says so and offers to try again, as a new
identity would take the place of the stored one.

## First start

A fresh install offers three ways to an identity, and a fourth first where there is a [copy in the cloud](#cloud-backup):

- **I'm new to Raindrop** makes one and shows its 24 words once ([keeping the words](#keeping-the-words)).
- **I use Raindrop on another device** is [pairing](#pairing-a-device).
- **Use my recovery words** is [recovering](#recovery-words).

## Unlocking

Nothing is shown and nobody is signed in before the device is unlocked, once for each start. It is asked again before
what cannot be taken back: pairing or approving a device, new recovery words, the authenticator and its codes, a lost
device, replacing the identity, the copy in the cloud, changing the PIN, and leaving a server.

| How | Where |
|---|---|
| The system: Face ID, Touch ID, a fingerprint, Windows Hello, or the device's passcode | Wherever the system can |
| The app's own PIN | Elsewhere: Linux, or a phone without a screen lock |

There is no way without either. A PIN has at least six characters that are not all the same digit. It is checked by
opening something sealed with it (Argon2id), and does not encrypt the root: the keystore guards that.

Whoever has just made a new identity counts as unlocked, being the one it is locked for.

## Signing in

1. Without keys for this server yet, the device makes one and certifies it with the identity derived for the server.
2. The server gives a challenge. The device signs it together with the server's identity key.
3. The server gets the signature, and what the case takes: a username for a new account, an authenticator code, an invite
   code or a claim code.

An authenticator code is good once in 30 seconds, so one that this device computed may just have been used. That refusal
is waited out and not shown.

## The vault

What follows a person from device to device ([`vault.rs`](../crates/raindrop_core/src/identity/vault.rs)). Each device has
a copy, and every server holds one sealed under the root.

- **Servers**: address, pins, nickname, account id, and whether it was removed from all devices.
- **Devices**: install id, name, platform, whether it was taken off, and its id on each server. No server is told what a
  device is called.
- **Settings** that follow the person ([device sync](device-sync.md#settings-that-follow)), 64 KiB at most.
- **Which authenticator** they have, as a fingerprint of its secret.
- **Which recovery words** are theirs, only in the sealed copies and once they made new ones.

**With each server** it is read, merged and written back whenever a session opens
([`vault_keeper.rs`](../crates/raindrop_core/src/servers/vault_keeper.rs)). A server that this device had not heard of is
added, with the pins from the vault. Merging keeps the newer of two entries and drops none.

**Two devices compare it byte for byte**, so the order of its fields belongs to the format.
`crates/raindrop_core/tests/samples/vaults.jsonl` was written by the client before this one and must stay reproducible.

**Times.** A thief could write one far in the future, which would win every merge for good. So a time more than 24 hours
ahead of this clock counts as 0: such an entry is the oldest there is, a removal on it does not count, and a setting with
it is left out. What the person does is always timed after what it changes. At the same time a removal wins, then the
entry that says more, then the one written larger, so that two devices settle on the same.

## Pairing a device

Neither device needs a camera, as the code can be typed. It lasts five minutes.

1. **The new device** is told one server that the person uses. It leaves an offer there and shows a code (`RDP2-…`), as
   text and to be scanned. The secret in the code never goes to the server.
2. **The other device** gets the code, finds the offer on one of its servers, and checks it against the code, which
   catches a server that swapped it.
3. The person says that the device is theirs, and unlocks.
4. The root, the recovery seed and recipient, the authenticator's secret and the vault are sealed to the offer and the
   code, and left for the new device. It refuses anything that whoever carried it could have sealed.

*Copy my message history* is on by default. The new device then gets a one-time ticket and fetches the whole history
straight from the other ([device sync](device-sync.md#pairing)).

A device that already lists a server may hold messages, and the one that pairs it can then ask for them. So it first
asks *Is this your own device?*

## Recovery words

**Recovering** takes the words and the address of one server. The words lead to the root, which the server keeps sealed
under them and could never open. The vault beside it brings the other servers. The authenticator's secret does not come
back: the words alone must not be the account.

**After a theft**, the box *A device of mine was stolen* leads straight to [replacing the
identity](#replacing-the-identity). The account is the one that the server's recovery authority names. The sealed root
and the vault are only hints then, as a thief with the words can overwrite them. So the person is asked which of the
vault's servers are theirs. All are offered, also the ones called removed, since a thief can put that mark on any.

### Keeping the words

Words that nobody wrote down are no way back:

- **They are typed back.** Three of them, picked at random. There is no way past that, only back to the words.
- **There is an emergency kit**, a page to print with the words, what to do, and the person's servers. It can only be made
  while the words are on the screen, as the device keeps the seed and never the words. The backup codes have one too.
- **They can be checked.** *Check my recovery words* compares them with the seed on this device. Nothing is sent.
- **There are reminders**: a month after they were made, half a year after each check, and at once on a device that never
  saw one. Whoever has a single device is asked to pair another.

### New words

*New recovery words* asks for the current ones, shows new ones and has some typed back. Only then do they count. Each
server's sealed root is replaced as the vault syncs with it. On every server that can be reached, the old words sign their
own power to replace the identity away.

"Your older recovery words no longer work anywhere" is only said when that is so everywhere. Otherwise the servers are
named where they still do. *Retire older recovery words* lists them later and asks for those words again, as they are
never kept.

## Authenticator

Optional and recommended. With it, the recovery words alone cannot add a device.

- **Setting it up** shows a secret to scan or type, and asks for a code to prove that the app has it. It is enrolled on
  every server that can be reached, with ten backup codes that are shown once. A server reached later is enrolled when
  its session opens, without codes.
- **A paired device** gets the secret and computes codes by itself. A recovered one does not have it, and asks for one.
- **When it is lost**, any device that is still paired sets up a new one, without an old code.
- **When it changed elsewhere**, the vault says so, and a device with the old secret drops it.

## Waiting out a lost authenticator

For somebody who has the words and nothing else. A server can let such a device in after a wait, a week unless its owner
says otherwise ([server](../../RaindropServer/docs/e2ee.md#recovering-without-the-authenticator)).

The wait starts on every server that asks for a code, so the person waits once. The pane says until when, and the device
signs in by itself then.

The person's other devices are told at once. *It was me* remembers that. *Stop it* ends the wait on every server that
device has a session with, and points to replacing the identity, as the words have leaked.

## Cloud backup

A copy of the identity in iCloud Keychain on an iPhone, or Google's Block Store on Android, both end-to-end encrypted. A
new phone with the same Apple or Google account gets it back without the words. It is off until the person turns it on,
and the app says what that costs: the identity becomes as safe as that account.

- **In it**: the root, the recovery seed and recipient, and the servers with their pins, up to 4 KB. Never the
  authenticator's secret.
- **Android** writes nothing unless Block Store encrypts it end to end, which takes a screen lock. When that lock goes,
  the copy is deleted.
- **A Mac** has none: without a team's signature it only gets the login keychain, which iCloud does not carry. Windows and
  Linux have no such place.
- **After replacing the identity** the copy of the old root is deleted, and the new one is not put there by itself. A
  stolen phone may be signed in to the same account and would be handed it.

## I lost a device

For a device that is gone. From any device the person still has, it signs the lost one out everywhere and keeps it out. It
does not take the identity back. For that there is [replacing it](#replacing-the-identity), which it offers at the end.

1. **Which one**, or every device but this. The vault says which device is which on each server, and one it cannot account
   for is shown.
2. **It is cut off**: its connections to this device end before any server is asked. Then it is removed on each server.
3. **A new authenticator**, since the lost device holds the old secret and could add itself back. The account's devices
   are looked at once more after that.
4. **A server that did not answer** is finished when it next opens, and a reminder shows until then.

Every device that the lost one had introduced goes with it, as it may have planted one
([why](device-sync.md#a-device-goes-with-the-one-that-introduced-it)). They are named first.

## Replacing the identity

For a device that was stolen **while it was unlocked**. It holds the root, the recovery seed and the authenticator's
secret, so signing it out does not take the identity back. What it does not have are the 24 words.

*Replace my identity* gives the person a new root on every server. Each account keeps its id, name, roles and messages.
The person's devices, the stolen one among them, are shut out. The server's side is
[here](../../RaindropServer/docs/e2ee.md#replacing-the-identity).

### The recovery authority

Each server with `identity.replacement.v1` holds a key that can approve a replacement, sealed so that only the words open
it. A device gives a server one when a session opens and there is none, and cannot overwrite one, so a thief's device
cannot either. Changing it takes the current words.

A device asks for the words once when it does not know their public half: when the identity is older than this, or when it
took newer words from the vault, whose public half a stolen device could have planted.

### What happens

1. The person gives the old words and, with an authenticator, a code. A backup code is better, as the other lapses while
   the new words are written down.
2. They get new words, a new authenticator and new codes, all confirmed, and are told what it costs. Until then nothing
   has changed.
3. This device goes off the network, as the stolen one may be connected to it. The cloud's copy of the old root is
   deleted. A **journal** is written to the keystore, and only then does the device take the new identity on. Every other
   device is marked as removed, and every server here as the person's, since a removal in the vault may be the thief's.
4. Each server is seen to when its session next opens: the authority is opened with the old words, and a new device key,
   staged beside the old one, signs in with its approval. The groups are joined again, and the messages stay.

Without a server on this device it refuses, as the identity would be replaced nowhere while saying that it was. Servers
that are not here keep the old identity, and the screen names them.

| A server is | Because |
|---|---|
| Pending | It was not reached yet, or wants a code. It is finished when it is |
| Done | The account has the new identity |
| Unsupported | It is too old for this. *I lost a device* is what is left there |
| Refused | Its authority belongs to other words. *Other words* tries an earlier set |

**An answer may get lost**: the server has the new identity and this device does not know. That is why the new key is
staged, and each try signs in with it first.

The journal holds the old secrets that waiting servers still need. They go as soon as none is waiting. After a crash the
new identity is installed from it at the next start.

### What others see

- **The person's other devices** are asked to pair again, and keep their messages.
- **Contacts** are asked about a changed key, with the reason that the server gives, told as the server's claim. Nothing is
  accepted for them.
- **In a channel** the old devices stay in the encryption group until somebody removes them. This client does that before
  it sends anything.

## Reclaiming an account

The last way back, for somebody who lost every device, the words and any copy. They make a new identity, and the server's
owner, once satisfied, gives them a one-time code (`RDC1-…`, good for a day,
[server](../../RaindropServer/docs/e2ee.md#reclaiming-an-account)). Joining with it hands the account over. Everybody sees
the safety number change, and the old encrypted history stays unreadable.

The account id cannot be derived after that, so the vault carries each server's. Whatever adds a server from the vault
uses it.

## Limits

- **Everything lost** means the identity is lost. The copy in the cloud stands in for the words. With nothing left, an
  owner's claim code is the way, one server at a time.
- **What a stolen device has already read stays readable.**
- **Replacing takes the words.** New words that were made after the old ones were lost do not change what servers already
  hold.
- **Without an authenticator the words alone are enough** to replace an identity, for whoever has them. So they are for 30
  days after one is first set up, as a thief may be who did that.
- **A thief can still leave a server or erase the account** before being shut out, and a server that is offline lets the
  stolen device in until it is reached.
- **Removing a server deletes this device's keys for it.** Adding it back registers a new device. A server takes ten per
  account.
- **History follows a paired device only over a shared network**, while both apps are open. Files are not copied: a message
  has their keys, and the server still has them.
