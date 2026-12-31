# Device sync

The person's own devices keep each other the same by talking directly, over the network they share. No server or anybody
else takes part, and no server sees any of it. A newly paired device gets the whole message history this way.

The code is in [`device_sync`](../crates/raindrop_core/src/device_sync). The cryptography and the comparing of two stores
are [RaindropCrypto's](../../RaindropCrypto/docs/device-sync.md).

| File | What is in it |
|---|---|
| `mod.rs` | `DeviceSync`: when this device is on the network, whom it dials, whom it lets in |
| `peers.rs` | The devices that are approved or removed, the tickets, and what others say of theirs |
| `finding.rs`, `address.rs` | What was found on the network, how often each address is worth a try, and which addresses are local |
| `link.rs` | One connection: TCP with RaindropCrypto's Noise channel on it |
| `session.rs`, `meeting.rs` | The conversation of two devices over it |
| `number.rs` | The number that the person compares on two screens |

The screens are [`sync.rs`](../crates/raindrop_app/src/screens/sync.rs). What the vault asks is
[`questions.rs`](../crates/raindrop_app/src/screens/questions.rs), and what it carries is
[`follower.rs`](../crates/raindrop_core/src/servers/follower.rs).

## What is kept the same

- **Messages** of every server that both are on, with edits, reactions and deletions.
- **What was verified of other members**, and the keys to their profiles. It is only added for somebody this device has not
  met, and never replaces a key.
- **The [vault](identity.md#the-vault)**: servers and [settings](#settings-that-follow).
- **Which devices the person approved**, so approving one is enough for all.

A device takes no message that is older than it keeps any, and does not bring back what it erased.

## Finding each other

A device announces `_raindrop-sync._tcp` on the network, and looks for the same. Apple's systems do that themselves
([`Discovery.swift`](../apps/apple/Raindrop/Core/Discovery.swift)). Elsewhere the app speaks multicast DNS
([`raindrop_discovery`](../crates/raindrop_discovery/src/lib.rs)), as Android has another way on most of its versions and
Linux needs a service that may not run.

- **The name is random** and new each time. A tag, made from the root and the day, says that it is one of the person's. It
  names nobody, and cannot be followed from day to day. A system may still announce its host name, which is often the name
  that the person gave the device.
- **It is on the network only** while the app is unlocked, in front on a phone, and has a device to meet. So the system
  asks about the local network when the person first pairs a device, and not at the first start.
- **The key is one of the day's**, so what was recorded on one network opens nothing on another day. Yesterday's and
  tomorrow's are taken too. Devices more than a day apart by their clocks do not find each other.

**Nothing that is announced is trusted**, as anybody on the network can announce anything:

| | |
|---|---|
| Addresses | Only those on the local network are dialled or let in, and 4 of each device |
| Devices found | 16. Only one that was dialled three times for nothing makes room |
| Dials at once | 4, the one tried longest ago first |
| Trying again | After 5 s, doubling to a minute, by address and not by name. Where somebody answered who does not hold the root, a minute, doubling to ten |
| Connections that have not proved who they are | 8, two from one address, ten seconds each. The one waiting longest goes |
| Connections of devices not yet approved | 4 |
| What arrived and was not read yet | 32 MiB |

When two devices dial each other, both keep the connection of the one whose key sorts first.

## Who is let in

**Holding the root is not enough.** A lost device holds it too, and so does whoever got in with the words. Each install has
a key of its own, and a device says nothing to one whose key it has not approved. It is approved by:

1. **Pairing**, with a one-time ticket ([below](#pairing)).
2. **Comparing a number** on both screens: *Sync…* on the device's row. This is for a device that joined with the recovery
   words or a copy from the cloud.
3. **An approved device that vouches for it.**

### Two ways to be out

The vault alone cannot say whether the person removed a device, or a thief with the root wrote that they did:

| | Removed for good | Taken off |
|---|---|---|
| Who says so | The person here, or an approved device directly | The vault, or an approved device that only knows its id |
| It goes by | The key | The install's id and the time |
| What came through it | Is banned as well | Goes as well, and is not banned |
| The way back | [A new key](#coming-back), or pairing again | Approving it again |

**The later of approval and removal counts.** The time of an approval travels with it, so an old one that is heard of late
is still old. When two devices give different times for one key, the one heard first stands, as a later one could let the
device outlive its removal.

### A device goes with the one that introduced it

A device that is lost later may have named any key it liked before. So each approval says which devices it came through:

- The first is always the one that spoke, by the key its connection proved and never by its word.
- **Removing a device removes and bans all that came through it.** A real one among them has to be paired again.
- **What the person approved here stays**, whoever else named it.
- One key is one device: it is not taken under a second id, or removing one would ban the other.
- A device that is paired again keeps what it had introduced. One that was removed and then paired again does not.

### Limits on what others say

At most 32 devices, 8 between an approval and here, 1000 removed keys and 1000 removed ids, 100 devices taken off. When one
of these is full, no new device is learned, but the devices that are here can always be removed. So a list that was filled
up beforehand cannot keep a lost device in. A time more than 24 hours ahead is nobody's: an approval with it is the oldest
there is, and a removal with it is passed over.

## The number

Twenty digits, the same on both screens only if each device sees the other's real key.

1. Each side makes 32 random bytes and binds itself to them in its greeting.
2. Only when it has the other's greeting does it show them.
3. The number is made from both keys and both sides' bytes. Anything that does not fit ends the connection.

Somebody with the root could stand between two devices, under keys of their own. A number made of the keys alone would not
stop them, as they could look for keys that give the same one. With the bytes they are left with luck: one chance in 10^20
for each try. So that nobody tries often, at most ten numbers a minute are shown to devices that are not approved.

**It is new for each connection and lasts as long as that**, so the person can walk from one screen to the other. What is
approved is the key that the number was made with, even if the connection changes meanwhile.

**A device says who it is, and anybody with the root can say it is the laptop.** So an approved device is shown as it was
approved, never as it calls itself now. When two keys claim to be the same device while *Sync…* is open, it stops for
good, says so, and tells the person to make new recovery words.

## Coming back

A device whose key was banned is turned away before anything is said, so neither side can tell why. Its way back is a new
key: *Sync…*, then *Start again on this device*, on the one that was removed. It gives up all it had approved, but not what
is banned, and each device approves it again by the number. Its messages, servers and identity stay.

*Sync…* offers this after ten seconds without a find, on both devices, as either may know that of the other. A device that
was turned away three times in a row says so in its row.

## Pairing

The device that pairs puts a one-time ticket into what it seals for the new one, with where it can be reached and whom it
has approved. The ticket is good for seven days. It does not say which device it went to, so removing any device cancels
all that were not used, and so does a pairing that is not finished.

Both devices show how far the copy has got. It can be hidden, and goes on when the two are next on the same network.

## One conversation

Two approved devices exchange [frames](../../RaindropProto/raindrop/v1/device_sync.proto): the devices they approved, the
vault, and what each store holds. Each takes what it lacks, one step at a time, and what changes later is told within a
couple of seconds.

- **A device that is not approved** hears that it is refused, and is not listened to.
- **A conversation belongs to the root it began under.** Once this device goes by another, every answer is "closed".
  Otherwise a stolen device that is connected while the person replaces their identity could hear the new secrets.
- **A store that went back** to an older copy is read from its beginning, once.
- **Under a changed key** of a contact, messages from another device are passed over without a question. Once the person
  accepts the key, all connected devices are compared again.

What came from another device is told a second after it did, so that open conversations read again.

## Settings that follow

They travel in the vault with the time they were changed, and the newest counts. So they also reach devices that never
share a network.

| Setting | What |
|---|---|
| `theme.active`, `theme.custom.<id>` | The chosen theme, and the person's own |
| `layout` | The main view's layout |
| `member.<server>/<user>` | How a member sounds and looks in calls |
| `chat.typing` | Whether others see that they are writing |
| `chat.keep_days` | How long messages are kept |

A server's nickname follows too. The microphone, the camera, and what goes on in the background are each device's own.

## Nothing is erased without asking

Every device holds the root, so a stolen one can write the vault. What the vault says is therefore never enough to erase
anything. A removed server and a shorter time to keep messages are **questions**, until the person answers on this device:
"Remove Home here too?" and "Keep messages for 30 days here too?"

- They follow from the vault and are kept nowhere, so they are there again after a restart, and go when the person adds the
  server back elsewhere.
- They wait while a call goes on, while a history arrives, and while something else is open.
- **Yes** is done here, and not told as a new choice, or those who said no would be asked again.
- **No** is remembered on this device only, with the time of what was declined. The vault stays as it is.
- **A device without messages** takes the shorter time without a question, as there is nothing to erase.

### Adding it again

The newest word counts. Adding a server writes its entry anew, not removed and with a newer time. A removal made after that
is asked about, and one made before is not. Nothing that comes out of the vault counts as adding.

The mark is for one account and not for an address. A server that was installed again answers at the same address with
another account, so an entry only speaks of the server that has its account id.

## Limits

- **The vault cannot tell a thief's word from the person's.** It can only ever ask. Only
  [replacing the identity](identity.md#replacing-the-identity) ends that. Until then a thief can make the person's devices
  drop each other, but not read anything.
- **A hostile approved device can hand over false copies**, or pass on a deletion or a shorter time to live, which is kept
  for good. What came from another device is that device's word, and is not proved again.
- Both apps have to be open on the same network. A guest Wi-Fi that keeps its devices apart blocks it.
- Nothing runs in the background on a phone.
- Files are not copied: a message has their keys, and the server still has them.
- A client from before device sync does not know that a server was removed, and may bring it back through a server's copy
  of the vault.

What has not been tried on real devices is in the [parity list](parity.md#not-verified).
