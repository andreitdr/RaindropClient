# Device sync

How the person's own devices get each other's message history and settings, by talking directly over the network they
share. No server, relay, STUN or other third party is involved, and no server sees any of it.

A newly paired device gets the whole message history straight from the device that paired it. Afterwards the person's
devices keep each other the same.

The code:

- [`core/sync/`](../lib/core/sync/): the connection, and finding devices.
- [`core/crypto/device_channel.dart`](../lib/core/crypto/device_channel.dart) and
  [`synced_store.dart`](../lib/core/crypto/synced_store.dart): the Rust core's channel and store comparison.
- [`features/identity/`](../lib/features/identity/): `models/sync_peers.dart`; `device_sync.dart`,
  `device_sync_session.dart`, `device_list_watch.dart`, `pairing_adopt.dart`, `vault_follower.dart` and
  `vault_questions.dart` in `controllers/`; `device_sync_widgets.dart`, `text_prompt.dart` and `vault_questions.dart` in
  `widgets/`.
- [`server_removal.dart`](../lib/features/servers/controllers/server_removal.dart): removing a server.

The cryptography and the comparing are described in
[RaindropCrypto: device sync](../../RaindropCrypto/docs/device-sync.md).

## Contents

- [What is kept the same](#what-is-kept-the-same)
- [Finding each other and connecting](#finding-each-other-and-connecting)
  - [Announcing](#announcing)
  - [One key a day](#one-key-a-day)
  - [When a device is on the network](#when-a-device-is-on-the-network)
  - [The listener's port](#the-listeners-port)
  - [What the listener accepts](#what-the-listener-accepts)
  - [Who is dialled, and how often](#who-is-dialled-and-how-often)
- [Who is let in](#who-is-let-in)
  - [Two ways to be out](#two-ways-to-be-out)
  - [A device goes with the one that introduced it](#a-device-goes-with-the-one-that-introduced-it)
  - [Limits on what others say](#limits-on-what-others-say)
- [The number](#the-number)
  - [How it is made](#how-it-is-made)
  - [What it protects against](#what-it-protects-against)
  - [Which device is which](#which-device-is-which)
- [Coming back after being banned](#coming-back-after-being-banned)
  - [A new key](#a-new-key)
  - [How the person finds it](#how-the-person-finds-it)
- [Pairing](#pairing)
- [One conversation](#one-conversation)
  - [A conversation belongs to one root](#a-conversation-belongs-to-one-root)
  - [Reading the other device's log](#reading-the-other-devices-log)
  - [A contact's changed key](#a-contacts-changed-key)
- [Settings that follow](#settings-that-follow)
- [Nothing is erased without asking](#nothing-is-erased-without-asking)
  - [Answering](#answering)
  - [A device that holds no messages](#a-device-that-holds-no-messages)
- [Removing a server](#removing-a-server)
  - [Telling the other devices](#telling-the-other-devices)
  - [Adding it again](#adding-it-again)
  - [Two accounts at one address](#two-accounts-at-one-address)
- [Platform notes](#platform-notes)
- [Limits](#limits)
  - [What cannot be solved](#what-cannot-be-solved)
  - [What it does not do](#what-it-does-not-do)
  - [Older builds](#older-builds)
  - [What has been tried](#what-has-been-tried)
- [Tests](#tests)

## What is kept the same

- **Messages** of every server both devices are on: the decrypted cache, edits and reactions, and deletions made on the
  server. The core compares each server's store separately.
- **Pins and profile keys** of other members, so a "verified" mark carries over. A pin is only added for a person this
  device has not met. It never replaces a key.
- **The [vault](identity.md#the-vault)**: the servers (with `VaultServer.removed`) and the
  [settings](#settings-that-follow).
- **The devices the person approved**, so approving one is enough for all.

"Keep messages for" in Settings → Chat is for all the person's devices, though each
[asks before it keeps less](#nothing-is-erased-without-asking). A device takes no message older than its own limit, and
does not bring back what it erased.

## Finding each other and connecting

[`SyncLink`](../lib/core/sync/sync_link.dart) is the connection: TCP with the core's Noise channel on top
(`TcpSyncLink`). `SyncListener` is the other end.

### Announcing

[`PeerDiscovery`](../lib/core/sync/peer_discovery.dart) (`BonsoirPeerDiscovery`, the `bonsoir` package) announces
`_raindrop-sync._tcp` over each platform's own DNS-SD: Bonjour on Apple's, `NsdManager` on Android, the DNS API on
Windows, Avahi on Linux.

The service name is random and new each time. Its tag is the core's daily tag, made from the root and the day, so it
names nobody and cannot be followed from one day to the next. But DNS-SD also announces the device's host name, which is
often the name the person gave it ("Anna's iPhone"), and the addresses the system chooses. Anybody on the network can
read both.

### One key a day

The channel's key comes from the root and the UTC day, so a first message recorded on one network cannot be sent again
on another day. The dialling device uses today's key and tag. The listener also takes yesterday's and tomorrow's, for
clocks either side of midnight.

**Devices more than a day apart in UTC date neither find each other nor connect.** Setting a clock right is the cure.
Nothing in the app says so yet. See [RaindropCrypto](../../RaindropCrypto/docs/device-sync.md#one-key-a-day).

### When a device is on the network

`deviceSyncProvider` (`DeviceSyncController`, watched once by the app's root) is on the network only while the app is
unlocked, in front (on a phone), and there is a device to meet: an approved one, one being looked for in a screen that
is open, or an unused pairing ticket. So the system's question about the local network comes when the person first pairs
a device, not when they first open the app.

### The listener's port

It listens for IPv4 and IPv6 on whatever port the system gives it. macOS and iOS also give out a port that another
program holds for IPv4 only or at one address (Dart sets `SO_REUSEADDR`), and that program then gets the connections. So
on those two, `SyncListener` tries the port at each address and takes another if one is held, up to 100 times. The other
systems refuse such a port themselves.

A program that later takes the port at one address, and also sets `SO_REUSEADDR`, is not kept off it.

### What the listener accepts

- **Only the local network.** `isOnLocalNetwork` ([`local_network.dart`](../lib/core/sync/local_network.dart)) accepts
  loopback, the private, link-local and unique-local ranges, and an address on a network shared with one of this
  device's own: the same first 24 bits for IPv4 and 64 for IPv6, as Dart does not give the netmask. Carrier-grade NAT,
  100.64.0.0/10, never counts. Any other connection is closed before it is read, because a public address (IPv6 gives
  nearly everybody one) would be reachable from the internet. Own addresses are kept for 30 seconds. If they cannot be
  read, the fixed ranges alone decide.
- **Handshakes.** At most 8 are pending, 2 from one address, and each has 10 seconds to prove who it is. When the places
  are taken, the one that has waited longest is let go and not the newcomer, so silent connections cannot keep real
  devices out.
- **Devices not yet approved** may hold at most 4 connections at once.
- **Frames.** A link goes on reading while a send waits. It is closed when the frames that arrived and were not taken
  yet pass 32 MiB (`TcpSyncLink.maxQueuedBytes`, two of the core's largest frames), so a device that sends faster than
  this one works is cut off. Requests go one at a time, so an honest device is nowhere near that. A frame the other side
  does not read within 30 seconds ends the connection.
- **Two connections for a moment.** Two devices find each other at once. Both keep the connection made by the device
  whose key sorts first.

### Who is dialled, and how often

The announcements are not trusted. The tag is the same for all the person's devices that day, so anybody on the network
can announce any number of services with it, each with any addresses. So there are limits:

- **Only local addresses are dialled**, by the same rule, also for the addresses in a pairing invitation. A link-local
  IPv6 address is only kept if the announcement names its interface (`fe80::1%en0`).
- **At most 16 devices are kept, and 4 addresses of each** (`maxFoundPeers`, `maxPeerAddresses`). Private IPv4 and
  link-local addresses come first, then loopback and unique-local, then the rest (`bestAddresses`). When 16 are kept, a
  new name is ignored, so announcing 1000 pushes nobody out. Only a device dialled for nothing 3 times in a row makes
  room (`PeerDiscovery.dialled`; one connection clears the count), so the first to come cannot keep a real device out
  for ever.
- **At most 4 dials at a time**, over all names. The invitation's address goes first, then the device tried longest ago
  or never, so dead ones do not keep a real one waiting.
- **The back-off goes by address and port**, not by name, which the announcer changes at will. It is 5 seconds, doubling
  to 1 minute. An address where somebody answered but failed the handshake (they do not hold the root) waits 1 minute,
  doubling to 10. So does one where a removed device, or this one itself, answered. A connected device is not backed
  off. The invitation's address is dialled only until the two are admitted to each other, or one is removed.
- **Forgetting.** An address not dialled for 15 minutes is forgotten, and at most 128 are kept. Opening a dialog
  (`startSearching`) clears the back-off, but the limits above still hold.

## Who is let in

**Holding the root is not enough.** A device that was lost holds it too, and so does whoever got in with the recovery
words. Each install has its own sync key (`client.device_sync` in the keystore, tied to the root: with another root it
starts again, with nobody approved), and a device only says anything to one whose key it approved. A device is approved
by:

1. **Pairing**, with a one-time ticket in the pairing payload ([below](#pairing)).
2. **Comparing numbers**, for devices paired before this existed, or that joined with the recovery words or a cloud
   backup. Each device lists the other in Settings → Identity & devices with *Sync…* on its row. That shows a 20-digit
   number, which is the same on both only if each sees the other's real key ([below](#the-number)). The person checks
   that both screens show it and chooses *It shows the same* on each, which asks them to unlock.
3. **An approved device vouching.** Devices tell each other whom they approved, and through whom
   ([below](#a-device-goes-with-the-one-that-introduced-it)).

The key of a device the person removed ([I lost a device](identity.md#i-lost-a-device)) is never approved again, on any
device. A device paired again is known by its new key only.

Every approved device is shown in Settings → Identity & devices. One that is in no vault entry has a row of its own
(`UnlistedDeviceTile`, "Not in your device list") with *Stop syncing*, which removes it as described next.

### Two ways to be out

The vault alone cannot say whether the person removed a device or a thief with the root wrote that they did. So there
are two kinds of removal (`SyncPeers`):

| | Removed for good (`removedKeys`) | Taken off (`removedDevices`, `dropped`) |
|---|---|---|
| Who says so | The person here, or an approved device directly | The vault, or an approved device naming id and time |
| It goes by | The key | The install id and the time |
| What came through it | Banned as well | Goes as well, nothing is banned |
| The way back | [A new key](#coming-back-after-being-banned), or pair again | Approve it again, by numbers or pairing |

**The later of approval and removal counts.** `SyncPeer.approvedAtMs` is when the person approved the device, on
whichever device that was. The time travels with the approval and is kept, so an old approval heard of late is still
old. A device is let in only if it was approved after it was last removed. Approving and removing are always timed after
what they undo, whatever clock that was told by (`timeAfter`). The time of a removal stays when the device is approved
again. A device that still has the old key therefore hears of the removal together with the new key, and takes the new
one.

**When two devices give different times for one key**, the one heard first stands, because a later one, true or made up,
would let the device outlive a removal. What the person approved here keeps its own time.

**`dropped` keeps the devices taken off, as they were**: the removed one and those that came through it. None of their
keys counts as a way in, so a device that has not heard cannot bring back what the lost one planted. They are whole
entries because a removal for good may follow, which then takes the same devices with it. A real device among them comes
back through any device the person approved it on.

**A device removed by its id only**, because this one never saw its key, is kept out the same way. Only the id and the
time travel then (`removed_devices` in the frames), so no device hears of a ban that nobody made. This is weaker than a
ban: a device the lost one planted, still approved elsewhere, can claim that the person approved the lost one again
since. Removing it on a device that has or had its key ends that.

The vault is also read when the list is loaded, and before this device accepts the one that pairs it. `removed: false`
in the vault lets nobody in.

### A device goes with the one that introduced it

A device that is lost later may have named any key it likes before. So every approval says which devices it came through
(`SyncPeer.introducedBy`, nearest first, empty when the person approved the device here):

- **The first is always the device that spoke**, by the key its connection proved (`DeviceSyncHost.learnPeers`) and never
  by its word. After it comes what that device says it got the approval through. A device tells the others every device
  in between that it knows of.
- **Removing a device removes and bans all that came through it**, however many devices away, whether it is removed here
  or by what another device says. A real device among them has to be paired again. *I lost a device* names them first.
  When only the vault says so, [they go without a ban](#two-ways-to-be-out).
- **What the person approved here stays**, whoever else named it. What they approved on another device counts next: it
  takes the place of a longer way, and of one through a device that the same list removes.
- **One key is one device.** A key already here is not taken under a second id, or removing one would ban the other.

**A device paired again keeps what it introduced.** The entry keeps its old key (`SyncPeer.earlierKeys`) and says so to
the others, which replace the key they have only when it is among those. The old key is never let in again. This cannot
keep what a hostile device planted:

- A device *removed* and then paired again has no earlier keys, so what it planted goes.
- Saying that a lost device has a new key does not help: what it came through still holds the old key, and goes when
  that device is removed.
- A device cannot say it of itself, or name a key of another device here.
- What a replaced key had introduced goes with whoever had introduced *that key*.

**What this costs.** A device may first have heard of a real one through the one that is lost. It then bans that one,
and its ban reaches the others, also where the person approved it themselves. The rule about the person's approval on
another device keeps this rare. Clocks matter too: if the device an approval was made on is ahead, a removal made within
that time, on a device that had not heard of the approval, does not count.

### Limits on what others say

| What | At most |
|---|---|
| Devices in all | 32 |
| Devices that an approval came through | 8 |
| Earlier keys of a device | 8 |
| An id or a name | 64 characters (names are cut to that) |
| A key | exactly 32 bytes |
| Removed keys | 1000 |
| Removed ids | 1000 |
| Dropped devices | 100 |

Once the removed keys, the removed ids or the dropped devices are full, no new device is learned. The keys and ids of
devices that are here are always taken as removed, so a list filled up beforehand cannot keep a lost device in.

A time more than 24 hours ahead of this clock is nobody's. An approval with one counts as the oldest there is, and a
removal with one is passed over.

What is over a limit is passed over and the connection goes on. What the person approves or removes here always fits.

## The number

### How it is made

Each connection adds something that nobody can choose after seeing the other's part
([`DeviceSyncSession`](../lib/features/identity/controllers/device_sync_session.dart), `syncCheckCommitment` and
`syncCheckNumber` in `models/sync_peers.dart`):

1. Each side makes a **nonce** of 32 random bytes and binds itself to it in its greeting (`SyncHello.check_commitment`):
   SHA-256 of `raindrop/device-sync/check-commitment/v1\n`, the sender's public sync key, the receiver's, and the nonce.
2. Once it has the other's greeting with a commitment, it shows its nonce (`SyncReveal`).
3. The other side checks that against the commitment. Only then is there a **number**: SHA-256 of
   `raindrop/device-sync/check-number/v1\n`, the two keys (the one that sorts first, as unsigned bytes, in front) and
   the two nonces in the order of their keys. Each of its first four groups of five bytes, as a big-endian number modulo
   100000, gives five digits.

Everything is 32 bytes except the two texts (ASCII), with nothing between the parts. The keys are the ones the
connection proved. Each of these ends the connection: a nonce before the greeting, a second nonce or greeting, a nonce
that does not match, and a greeting without a 32-byte commitment. Approved devices do the same, since neither knows yet
whether the other has approved it.

**The number is new for each connection** (`ConnectedDevice.checkNumber`, null until it is there). The dialog shows the
number of the connection there is, or *Looking for it…* when there is none. It approves the key that the number was made
with, even if the connection changes while the person unlocks.

**It lasts as long as the connection.** The number must not change while the person walks from one screen to the other,
and a connection nothing is heard over is given up after 100 seconds. So a device that is not approved is told so again
every 30 seconds (`SyncRefused`). The approval is looked up again each time, as another device may vouch for it
meanwhile.

**When each device dials the other**, the number of the connection that is dropped leaves the screen before the
connection does, and one that the other would replace is held back for 2 seconds.

### What it protects against

Whoever holds the root can stand between two devices and hold a connection with each, under keys of their own. A number
made from the two keys alone would not stop them: they choose both keys, at leisure, until a pair gives the same number
on both sides (about 2^33 tries a side for 20 digits).

With the nonces, they are left with luck: one chance in 10^20 for each pair of connections they hold. They learn a
device's number just before they must show their own nonce, so they can drop a connection unseen and try again, about
6000 times a second. Against 20 digits that does not help, but it would against a person who compares only the first
group.

So **at most 10 numbers a minute are shown to devices that are not approved**. `SyncReveal` is sent at most 10 times a
minute over all such connections together (`DeviceSyncHost.mayReveal`, kept by `DeviceSyncController`), and over that the
session ends without showing it. The count is in total, not by key or address, because both change freely with every
try. Approved keys are not counted. The cost is that somebody with the root can use the ten up and keep a device not yet
approved from showing its number for a minute. It tries again by itself.

### Which device is which

A device says who it is, and anybody with the root can say it is the laptop. So `DeviceSyncState.connected` is keyed by
the key the connection proved (base64), and what is shown of an approved device is what was approved (name, install id,
when last level), never what it says now:

- `connectionOf(installId)` is the connection of an approved device, by the key it was approved with.
- `connectedAs(installId)` is every connection that is **not** approved and says that it is that device.

Somebody saying it is the laptop therefore neither takes the row or number of a laptop that is connected, nor takes it
away when it leaves. While the laptop is away, the row only says that something asks with a new key.

*Sync…* (`ApproveDeviceDialog`) looks only at `connectedAs`. It shows the number of the first key that claimed the
device's id while it was open, and follows that key's new connections. **If another key claims the same id, at the same
time or later, it stops for good.** It says that another device also says that it is this one, and to go no further, make
new recovery words and find out which device has the old ones, with only *Close*. A real device does not show up under
two keys while somebody looks at it.

When `approve()` says no, the dialog says why: the key was removed before and is never let in again, so the other device
has to [start again](#coming-back-after-being-banned).

## Coming back after being banned

A connection from a banned key (`removedKeys`) is closed before anything is said. On the devices that banned it, *Sync…*
therefore only ever shows *Looking for it…*, and neither side can tell why. The way back is a new key for the banned
device, which the others see as an unknown key under the same install id. It is not a pairing, and no other device has to
agree first.

### A new key

`DeviceSyncController.startOver()` runs on the banned device (`SyncPeers.startOver`). It makes a new key pair with nobody
approved, no tickets (given or held) and no invitation. Every connection ends, the listener and what it announces are
made again with the new key, and the list is saved.

- `removedKeys`, `removedDevices` and `dropped` stay, so a lost device cannot get in through it.
- Its old key is not banned, because that would take away what it had introduced.
- The root, messages, servers and identity are untouched.
- It does nothing if the identity changed while the key was made.
- The cost is that this device stops syncing with all its devices until each approves it again, by numbers (*Sync…* on
  both).

The new key is then approved like any unknown key. It is in no `removedKeys`, and `approve` times it after the removal in
`removedDevices`. A device that hears of it from the one that approved it takes it, replacing the old key under that id
when that is banned or was removed by the vault.

Letting a device back in ends its *I lost a device* (`LostDeviceController.found`), or finishing that would sign it out
once more. It does not when every other device was to go.

### How the person finds it

**In the *Sync…* dialog, on both devices.** When nothing is found for 10 seconds (`ApproveDeviceDialog.patience`; not
when a device is connected, number or not), it shows "Not found? If one of the two was removed from your devices before,
it has to start again with a new key. Do this on the one that was removed." and *Start again on this device*. That asks
first, says whom it stops syncing with, and then goes on looking.

**On the banned device.** It still has the others as approved, and nobody tells it. It sees it from what they do: they
end the connection without a word once it has greeted them (`DeviceSyncSession.turnedAway`). After three times in a row
`DeviceSyncState.turnsAway(installId)` says so, until that device speaks again or this one starts over. Then:

- the row says "Does not let this device in. Choose Sync… to be added again.",
- the dialog offers *Start again on this device* at once,
- the address is dialled like any other that answers for nothing (a minute, up to ten).

Nothing is taken back by itself, because a connection that breaks early looks the same.

**On the device that has the ban** it is said at once. `DeviceSyncState.wasRemoved(installId)` (the ids in
`removedDevices`) tells the person to choose *Sync…* and then *Start again* on that device. Only an id can say it, as a
key is not a name, and an id does not say which way the device was removed. So the sentence goes as soon as any
connection says it is that device: one only taken off by the vault connects and shows a number. Until then it may show
for a device that is simply not on the network yet. The row of such a device that is not connected says "Removed before.
Choose Sync… to add it again." (`describeSync(removedBefore:)`).

After the 10 seconds *Start again on this device* is offered here too, because each of the two may know that of the
other, and then neither could start again.

**On an approved device that does not approve this one** (it is `waitingThere`) there is *Sync…* as well. The dialog
shows the number to compare and nothing to agree to, since that is for the other device. An approved device that is not
connected, while something says it is that device under another key, is said to ask "with a new key": it started again,
or it is not that device, and the number tells. If both keys are there, the dialog stops.

**The list of devices catches up while it is on screen** (`deviceListWatchProvider`). While a server lists a device the
vault does not know, the vault is read again every 3 seconds, at most 10 times.

## Pairing

The approving device puts a one-time ticket, valid 7 days, in the sealed pairing payload (`PairingPayload.sync`, a
`SyncInvitation`), with where it is listening and the devices it already approved. The new device shows the ticket on
connecting and is approved by it. It takes the invitation with a new sync key of its own, even when it had the same
identity before, because its old key may be banned.

**A ticket does not say which device it went to**, so removing any device cancels every ticket not yet used
(`SyncPeers.remove`, also when no peer matches, since a device paired but not yet connected is none). A removal heard
through the vault cancels the tickets given out before it (`SyncTicket.issuedAtMs`). The removal's time is capped at this
clock and each removal counts once, so a ticket given out since lives. The cost is pairing again. A device that already
used its ticket is held out only by its key being removed.

**If the approval fails or is cancelled** after the ticket was made, it is taken back (`DeviceSyncController.takeBack`).

**A device that already holds messages asks *Is this your own device?*** before it takes such a payload on, since the
device that paired it can then ask for every message here. *Cancel* leaves it untouched and the ticket lapses unused.

**History.** The pairing question has a *Copy my message history* choice, on by default. With it, the approving device
invites the new one as above and shows a progress dialog. The new device shows its own (*Copying your messages*) and says
when it has everything. Both can be hidden (*Hide*), and the copy resumes when the two are next on the same network. If
the new device is not found, the dialog says to put both on the same Wi-Fi with Raindrop open and unlocked.

[Identity](identity.md#pairing-a-device) describes the rest of pairing.

## One conversation

[`DeviceSyncSession`](../lib/features/identity/controllers/device_sync_session.dart) runs over one link, in frames
defined by [`device_sync.proto`](../../RaindropProto/raindrop/v1/device_sync.proto).

1. Both sides greet first, once, and show their part of [the number](#the-number). A device that is not approved hears
   nothing more than that it is refused, and is not listened to.
2. Each side sends the approved devices, the vault and a list of its stores, and takes what it lacks one step at a time
   (the core's offer, want, records, apply). What changes later is announced within a couple of seconds.
3. When the person approves a device that is connected, the approved list tells the other side, which then says
   everything again, as what it said before went unheard.

Each device's row shows where it has got to and when it was last the same as this one.

The core keeps how far it has read the other device's log under that device's sync key (`SyncLink.peerKey`, proved in
the handshake) as well as the store id it names. So a device cannot move the position kept for another by claiming its
store (`SyncedStore.syncReceived` and `syncApply` take the key first).

After a step brings messages for a channel, an open chat looks up again, in place, the messages it could not read
(`ChatController.historyArrived`; nothing is read from the server). `ChannelGroups` finds missed messages from
`CryptoEngine.lastReceived`, which ignores what another device handed over.

### A conversation belongs to one root

A conversation belongs to the root it was opened under for as long as it lasts. A session reaches this device through a
host made for that root and its sync key (`DeviceSyncHost`). Once the device goes by another root or key, the host ends
the session and does not answer. `VaultController.forDevice` and `takeFromDevice` are told the root as well, and ask
again after everything that takes time. Every conversation ends the moment `identityProvider` has another root, or none,
and a connection begun before that is closed when it comes through.

Otherwise a stolen device that is connected while the person
[replaces their identity](identity.md#replacing-the-identity) could hear the new recovery seed, or plant its own.
*Replace my identity* also keeps the device off the network while it runs (`DeviceSyncController.whileOff`). Nobody is
approved under the new root: each device is paired again. If the replacement does not come about, sync comes back as it
was.

### Reading the other device's log

A store is read in steps, from the position kept for that device (`SyncedStore.syncReceived`) up to the head the other
device announced (`theirs.head`, the highest position it ever gave out). `DeviceSyncSession._pullStore` copes with what
the core's positions can do:

- **A head below the position** means the other store went back to an older copy of its file (a restored backup). The
  store is read again from 0, once, even when the head is 0. The position moves to the head, so the next announcement
  finds them level. Passing over what is held is cheap. The progress counts such a store in full.
- **Positions forgotten in the middle of a step** (a contact's changed key accepted, a channel joined again, messages
  kept for longer): the core applies the step but keeps its position, so `received` is below where the step began and
  `more` is true. The pull goes on from `received`, at most `DeviceSyncSession.maxRestarts` (3) times, so an odd or
  hostile peer cannot keep it going. The next announcement tries again.
- **A step that leaves the position where it was** ends the pull of that store.

`done` and `total` only go forward.

### A contact's changed key

Messages another device offers under an identity key this device refuses (the contact's changed key) are passed over and
raise no question. Accepting the key (`PendingIdentityChanges.accept`) makes the core forget the positions in the other
devices' logs. The app then asks `DeviceSyncController.compareAgain()`, which compares with every connected device again,
so those messages come in.

A message already on screen as another device's copy can later turn out to be under such a key. The copy then leaves the
cache and is held (see [Messages and chat](messages-chat.md#end-to-end-encryption)).

## Settings that follow

`vaultFollowerProvider` (`VaultFollower`, watched once by the root) makes this device what the vault says, and the vault
what the person does here. Settings travel in `Vault.settings` as named JSON values with a time. The newest wins. They
take at most 64 KiB in all, and the oldest are dropped first.

| Setting | What |
|---|---|
| `theme.active` | The chosen theme's id |
| `theme.custom.<id>` | One of the person's own themes; a shipped theme's id, or a theme naming another id, is ignored |
| `layout` | The main view's layout |
| `member.<server>/<user>` | How a member sounds and looks in calls |
| `chat.typing` | Whether others see that they are writing |
| `chat.keep_days` | How long messages are kept |

`chat.keep_days` erases messages. A value that keeps them at least as long as this device does is followed like the rest,
and a shorter one is [asked about](#nothing-is-erased-without-asking). Only a choice the person makes travels, to all
their devices on purpose. A value outside 30 to 36500 days is ignored. A value from before this existed is never
recorded, and never followed from a vault at the unknown time, so each device keeps what it had until then.

Server nicknames follow the vault too. Devices (the microphone, say) and what the app does when it is not in front are
each device's own.

Because the vault is also sealed on each server, these follow between devices that never share a network.

## Nothing is erased without asking

Every device holds the root, so a stolen one can write the vault, through any server or directly. What the vault says is
therefore never enough to erase anything. A removed server and a shorter `chat.keep_days` are **questions**
([`vaultQuestionsProvider`](../lib/features/identity/controllers/vault_questions.dart)) until the person answers on this
device.

The questions follow from the vault and are not kept anywhere:

- `removalsToAnswerProvider` is the servers in this device's list whose entry is for this very account (`isEntryOf`), is
  `removed` and was not declined.
- `keepDaysToAnswerProvider` is a `chat.keep_days` shorter than this device's own and not declined.

So a question is still there after a restart, and goes away (an open dialog too) once the person adds the server again
elsewhere.

### Answering

[`VaultQuestions`](../lib/features/identity/widgets/vault_questions.dart), around the main view, asks them one after the
other: "Remove Home here too?" (*Remove* / *Keep*) and "Keep messages for 30 days here too?" (*Erase older messages* /
*Keep them here*). Only an answer closes the dialog (`showAdaptiveQuestion`). It waits while a call is on, while the
history of a device just paired arrives, and while a dialog, menu or page is over the main view.

- **Yes** is `removeServer(…, ServerRemoval.followed)`, or the vault's days taken on (`VaultFollower.followKeepDays`).
  That is not recorded as a new choice, or the devices that said no would ask again.
- **No** is remembered on this device only (`AppPrefs` `identity.declined_removals`, by account id, and
  `identity.declined_keep_days_at`), with the time of what was declined. A newer removal or a newer shorter time asks
  again.

After a no, the vault is left as it is, so a device the person did remove the server from does not get it back. While
kept, the server does not follow its entry's name. This device's own days stay and are not written over the vault's, and
a later choice made here travels as usual. The no is forgotten when the server is removed here or added again, and all
of them are when the [identity is replaced](identity.md#replacing-the-identity).

### A device that holds no messages

Such a device, one just paired or just set up with the recovery words, takes the vault's shorter `chat.keep_days`
without a question, since it would be asked with nothing to erase. `holdsMessages` asks every server's store
(`CryptoEngine.hasMessages`: any cached or held message) and counts a store that cannot be opened as holding some.
`vaultQuestionsProvider` then leaves the question out and `VaultFollower` takes the value. At pairing,
`takeKeepDaysUnasked` takes it before the payload's servers are adopted. Only a valid value the person chose is taken,
and it is not recorded as a new choice (`VaultFollower.takeKeepDays`).

A device that holds messages, such as one paired again after its identity was replaced, is asked as usual, and so is
this one once it holds any. Its history from another device then stops at the same limit, as any device's does.

## Removing a server

*Remove server…* asks **Only this device** or **All my devices** when the person has others
([`removeServer`](../lib/features/servers/controllers/server_removal.dart),
[`RemoveServerDialog`](../lib/features/servers/widgets/remove_server.dart)). The second marks the server `removed` in the
vault first, so each other device [asks](#nothing-is-erased-without-asking) whether to take it off too, with its
messages, when it next hears of it. A server kept here although it was removed elsewhere is marked anew, so others that
kept it ask again. Either way the account stays on the server.
[Servers & sessions](servers-and-sessions.md#remove-server) has the rest of what removing does.

### Telling the other devices

**The server being removed is written to first.** Other servers are only written to a few seconds later
(`VaultFollower.pushSoon`), and this device signs out of the removed one at once, so when it is the only open server
nothing would carry the mark. `removeServer` therefore takes its open session up front and, after the mark and before
signing out, calls `VaultController.sync` on it. That takes at most 5 seconds (`tellFor`), any failure is ignored, and
the removal goes on. The mark has the newer time, so it stands, and the entry is removed, so `adoptServers` does not add
the server again.

When no open server could be written to, the person is told: "Your other devices hear of this when they are next on the
same network." (*All my devices* only.)

A removed server not listed here still counts when the identity is replaced: the
[replace screen](identity.md#what-the-person-does) names it, and the platform backup and emergency kit list servers kept
here.

### Adding it again

Adding is the person's word, and the newest word wins. Adding a server (`ConnectServerFlow.persist`, which claim codes
also end in, and `RecoverScreen`) calls `VaultController.addedHere`. It writes the entry for that address anew, for this
account with these pins, not removed, with a time newer than any entry there, and pushes it soon.

A removal made after that, by any device, is newer and is asked about. One made before, even if it arrives later, is
older and the server stays. A removal timed ahead of this clock (devices may be up to a day off) still beats an
`addedHere` made before the entry arrived. The person is asked, and nothing is erased before they say so.

Nothing else that comes from the vault counts as adding: `adoptServers` and the vault's upkeep never write an entry as if
the person had added it. `RecoverScreen` calls `addedHere` before it takes on the vault that came from the server, which
may call that server removed.

### Two accounts at one address

The mark is for one account, not an address. A reinstalled server answers at the same `host:port` with another account
id. So `VaultController.markServerRemoved` marks only an entry whose account is the removed server's (an older build's
entry without an id is resolved from the root and the entry's identity key), and this device asks about a server, or
renames it, only for an entry that is its own. Removing the dead server from all devices while the vault names the live
one at that address only takes the dead one off this device, and leaves the live one with its keys and messages.

With two accounts at one address the vault keeps one entry, the one added last. `VaultController._local` writes an entry
only when there is none for the address, or completes an older build's entry without an id when it is about this account,
so two devices that differ settle and do not send each other a new vault for ever. The profile the vault does not name
stays here. `adoptServers` skips an address it already lists.

## Platform notes

- **iOS and macOS**: `NSLocalNetworkUsageDescription` and `NSBonjourServices` (`_raindrop-sync._tcp`, which must match
  `BonsoirPeerDiscovery.serviceType`) are in both `Info.plist` files.
- **Android**: no permission is needed while `targetSdk` is 36. From 37, `ACCESS_LOCAL_NETWORK` is.
- **Linux**: the packages recommend Avahi (`avahi-daemon`, `avahi`). Without it a device cannot be found, and the row
  says so.

If the system will not let the app look, because the person said no to the local network, the device list says so.

## Limits

### What cannot be solved

- **The vault cannot tell a thief's word from the person's.** Whoever holds the root can write it, so it can only ever
  ask. Only [*Replace my identity*](identity.md#replacing-the-identity) ends that. Meanwhile a thief can:
  - make the person's devices drop each other, as often as they approve each other again,
  - with a thousand made-up ids, have them stop introducing each other, so that each has to be approved by hand. Nothing
    is banned and nothing is read by it,
  - take the person's removal back before a device has read it. That device keeps the lost one until it meets a device
    that made the removal or heard of it.
- **A hostile approved device can send false copies**, and with more than 1000 false records for one sender can make that
  sender's next messages unreadable here until the group's next change.
- **Some things can erase messages everywhere without a question.** A deletion on the server (by a moderator, the
  server's owner or a malicious server) erases the message on every device. Any approved device can do the same by
  passing on a deletion, which is kept for good, or a shorter expiry time, which both devices then settle on.
- **A recorded first message** is answered within a day either side, but opens nothing.
- Synced history is the other device's word. It is not proved again by MLS once its keys are gone.

### What it does not do

- Both apps must be open on the same network, and a connection from outside it is refused. Guest or office Wi-Fi that
  isolates devices blocks it. A transfer resumes.
- Nothing runs in the background on a phone yet.
- Devices more than a day apart in UTC date [neither find each other nor connect](#one-key-a-day).
- Files are not copied: messages carry each file's key and the server still has the file.

### Older builds

An older build can bring a removed server back. A build from before device sync does not know that a server was removed,
and writes its copy of that server without the mark, at the removal's time, into the copies on the servers. A device
that has heard of the removal keeps it, since at the same time a removal stands, and writes it back. One that has not (a
new install, or one that was off) adds the server again. The server is back for good when that build changes its entry,
which it does when the name or the account it has for it is another.

Such a build also takes no part in direct sync, and leaves the settings out of its copy, which the other devices put
back. Updating every device ends all of this.

### What has been tried

- **Not tried on real hardware:** real phones, iOS's local network question (the simulator does not ask), Android, and
  Windows and Linux discovery. No installed macOS release was tried either: releases are ad-hoc signed, and Apple
  (TN3179) says the local network permission is unreliable then.
- **Tried by hand** on two iOS simulators: pairing with history, finding each other again by Bonjour after a restart, the
  theme following, and removing a server from all devices.

## Tests

`test/core/sync/`:

- `local_network_test.dart`: which addresses are local.
- `peer_discovery_test.dart`: the limits on what is kept, and which make room.
- `sync_link_test.dart`: the listener turning away other addresses, its pending places, a port of its own, a connection
  reset during the handshake, and the limit on frames not taken, which many arriving at once do not reach.

`test/features/identity/`:

- `sync_peers_test.dart`: approving, removing for good or by the vault's word, tickets, vouching, what goes with a
  removed device, a device paired again, limits, and known answers for the number.
- `vault_time_limit_test.dart`: times nobody's clock has, and devices whose clocks differ.
- `device_sync_session_test.dart`: one conversation, the number and what ends the connection over it, a store restored
  from a copy, positions forgotten in the middle of a pull.
- `device_sync_test.dart`: the controller: being on the network, pairing, numbers, a device that stops reading, finding a
  device by itself.
- `device_sync_pairs_test.dart`: two whole devices that dial each other.
- `device_sync_removal_test.dart`: a device taken off, one that was banned and starts over, tickets, a lost device and
  what it had introduced.
- `device_sync_identity_test.dart`: a stolen device that is connected while the identity is replaced.
- `device_sync_dialling_test.dart`: the limits on dialling.
- `vault_follower_test.dart` and `vault_keep_days_test.dart`: what a device does with the vault it hears, and what it
  asks before it erases. The dialogs for that are in `test/features/home/vault_questions_test.dart`.
- `vault_settings_test.dart`: merging settings, and their size limit.
- `pairing_adopt_test.dart`: what a device in use asks before it is paired again.
- `device_sync_widgets_test.dart`: the dialogs and each device's row; `text_prompt_test.dart`.
- `device_list_watch_test.dart`: reading the vault again for a device a server lists and the vault does not.

Elsewhere:

- `test/features/servers/servers_erasure_test.dart`: removing a server erases its messages and keys, also after an
  interrupted removal.
- `test/features/chat/history_arrived_test.dart`: an open chat when history comes in.
- `test/core/theme/theme_catalog_test.dart`: a shipped theme cannot be replaced or removed.
- `test/integration/device_sync_test.dart` runs two devices against a live server with the real Rust core.

`test/support/` holds the doubles they share. `sync_harness.dart` is the device and the network the controller's tests
run on. Most of these need the Rust library built, or skip themselves: see
[CI & releases](ci-and-releases.md#the-rust-library-for-the-tests).
