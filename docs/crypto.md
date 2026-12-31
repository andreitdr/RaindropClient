# Encryption

Messages, files and calls are encrypted end to end with **MLS** (RFC 9420). The cryptography is all in
[RaindropCrypto](../../RaindropCrypto/docs/README.md), a Rust library that the client compiles in from the folder beside
it. This page is where the client uses it.

| Part of RaindropCrypto | Used by |
|---|---|
| `Session`: this device on one server, with its keys, groups and messages | [`crypto_store.rs`](../crates/raindrop_core/src/storage/crypto_store.rs), and through it [`messages/groups`](../crates/raindrop_core/src/messages/groups) |
| The root, recovery words, pairing, profiles | [`core/identity`](../crates/raindrop_core/src/identity), [`core/servers`](../crates/raindrop_core/src/servers) |
| Files, each under its own key | [`core/files`](../crates/raindrop_core/src/files) |
| The Noise channel, and comparing two stores | [`device_sync`](../crates/raindrop_core/src/device_sync) |
| `raindrop_video`: the camera effects, which have nothing to do with keys | [`raindrop_media`](../crates/raindrop_media) |

RaindropCrypto never touches the network. It turns what the person wants into bytes to deliver, and delivered bytes into
messages.

## Groups

Every channel has one MLS group, whose id is the channel's. `Groups` does this device's part, one step at a time
([messages](messages-chat.md#encryption)).

**Changing a group** makes a commit, which the server either takes or refuses because another came first. Only a clear
refusal throws it away. After a timeout it stays, as the server may have taken it, and the next look settles it.

**A group that nobody can follow.** The server cannot read a commit, so it may hold one that no member can process. A device
then drops its copy, keeping the messages, and tries to join again. If that fails too, it reports the commit, and the
server starts a new **generation** of the group, which everybody follows.

**A device's own keys** move on after 7 days or 500 messages, once a day at most. Every member has to process each change,
and one that is too far behind has to join again, so it is not done more often. A call's keys change every ten minutes.

## Messages on the device

MLS deletes keys as the group moves on, which is what keeps old messages safe. What is fetched again later can no longer be
decrypted. So every message that was read is kept in the server's encrypted store, and history is shown from there. A
device's own messages go in as they are sent.

The same store has the [search index](messages-chat.md#searching), and forgets a message when it is deleted or its
[time](messages-chat.md#disappearing-messages) has come.

## Whom to trust

Each person has an identity key on each server, which certifies their devices. Every member of every group is checked: the
certificate has to hold, and the key has to be the one that was seen first. A changed key is
[the person's decision](messages-chat.md#a-changed-key). `safetyNumber` is what two people can compare.

## Once a session is open

The server confirms that this device is still the person's. Then, in this order
([`device.rs`](../crates/raindrop_core/src/servers/device.rs)): the [vault](identity.md#the-vault) is brought up to date,
an authenticator that the server lacks is enrolled, the account gets its
[recovery authority](identity.md#the-recovery-authority), and a lost device that is still to be cut off is.

A device whose store was lost, or that was taken off the account, is asked to set itself up again
([`set_up_again.rs`](../crates/raindrop_app/src/screens/set_up_again.rs)).

## Two cryptography libraries

The encrypted store brings OpenSSL on Windows, Linux and Android, and LiveKit brings BoringSSL. They must not meet in one
binary, which is why [the call engine is a library of its own](architecture.md#the-call-engine-is-a-library-of-its-own).
