# Connecting to a server

From a typed address to a server in the list. Raindrop has no directory, so a server is only found by being told its
address. There is no password: the account follows from the person's root secret and the server's own key, and the device
signs in with a key of its own ([identity](identity.md)).

[`Connecting`](../crates/raindrop_core/src/servers/connect.rs) does it, and the screen is
[`connect.rs`](../crates/raindrop_app/src/screens/connect.rs).

## The address

The person types a host, a port (`5001` unless they say otherwise) and, if they like, a nickname. Without one the server
goes by its host. Then:

1. The server says who it is. Its certificate and its identity key are checked
   ([trusting a server](network-layer.md#trusting-a-server)). A server without an identity key is refused, as no account
   could be derived for it.
2. The account id is derived from the root and that key, so it is the same from every device of the person. If the
   [vault](identity.md#the-vault) already names an account for this address and key, that one is taken: after a claim code
   or a replaced identity it no longer follows from the root.
3. A server that is already in the list is refused.
4. The server says how that account stands there.

## Signing in

| The account is | The screen asks for |
|---|---|
| New, or erased | A username, or a claim code from the owner ([reclaiming](identity.md#reclaiming-an-account)) |
| Active, or left and kept | Nothing. It signs in at once. Another device of theirs has joined, or they add it back |

What the server may ask for on top:

- **An invite code**, when it lets nobody in without one and the person has no account there yet. It shows when the server
  says so, or refuses with `invite_required`.
- **An authenticator code**, when the account has an authenticator and this device does not hold its secret. A backup code
  works too.

Somebody who was removed from the server is told so ([when only the person can help](servers-and-sessions.md#when-only-the-person-can-help)).

## Saving it, or not

Once signed in, the certificate and the identity key are pinned, the session is kept, the vault notes the server as added
**here and now**, and the server is listed. That note is newer than any removal made before, so an older removal on another
device does not take the server off again ([device sync](device-sync.md#adding-it-again)).

Whoever backs out leaves no trace: the keys made on the way are deleted.

Nobody signs in this way again. A lapsed session is renewed by itself.
