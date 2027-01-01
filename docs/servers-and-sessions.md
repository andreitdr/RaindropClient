# Servers and sessions

The servers on this device, the session with each, and leaving or removing one.

| File in [`servers`](../crates/raindrop_core/src/servers) | What it does |
|---|---|
| `list.rs` | The list, and erasing what a removed server leaves |
| `session.rs`, `sign_in.rs` | Opens a session, and ends it |
| `server.rs` | One server for as long as it is listed: opens its session, opens a new one when that ends |
| `open.rs` | A server with a session, and everything that follows what it pushes |

The rail and what stands in the place of a conversation are in
[`home.rs`](../crates/raindrop_app/src/home.rs) and
[`signed_out.rs`](../crates/raindrop_app/src/screens/signed_out.rs).

## The list

It is this device's own: nothing in it is fetched. The person's other devices hear of a server through the
[vault](identity.md#the-vault). A server is listed by the person's account id there.

**Every server is followed**, whichever is open, so that its unread mark and notifications arrive. The person reads as
online only where they have opened the server since the app started ([live updates](live-updates.md#the-stream)). The one
that was open last is open again after a start.

## Opening a session

At every start, for each server:

1. The kept session is tried.
2. Without one, or when the server refuses it, the device signs in again with its key. Sessions lapse after twelve idle
   hours, and a server that restarts forgets them all. The person notices neither.
3. When the certificate does not match, the change is followed if the pinned identity key signed it, and the first two
   steps are tried again.
4. When nothing answers, that says nothing about the account. The pane names the address and offers *Try again* and
   *Remove server…*, as a server that is gone for good never answers.

While the person's [identity is being replaced](identity.md#replacing-the-identity), replacing it there takes the place
of signing in.

## When only the person can help

Each case asks for the one thing that is missing. All of them offer *Remove server…*.

| The server says | Because | The person gives |
|---|---|---|
| `authenticator_required`, `invalid_authenticator_code`, `authenticator_locked` | This device does not hold the authenticator's secret | A code or a backup code. Without either, [a wait](identity.md#waiting-out-a-lost-authenticator) |
| `recovery_pending` | This device waits to be let in without a code | Nothing. It signs in by itself when the time comes, or takes a code |
| `recovery_cancelled` | Another device stopped that wait | A code or a backup code |
| `invalid_username` | The server has no such account any more | A username, to join again |
| `invalid_credentials`, `device_exists` | This device was taken off the account | A go-ahead. Its keys there are made anew |
| `banned`, `removed_from_server` | A moderator removed them | Nothing that helps. It says until when, or that it is a ban |
| `identity_mismatch` | The account has another identity now | *Pair again* with a device that holds it. The messages here stay |

## Leaving a server

*Leave server* is for good. The person says whether the account is erased at once or kept, inactive, for as long as the
owner keeps such data, and unlocks the device. A call there is hung up, and the server goes from this device. See the
server's [account lifecycle](../../RaindropServer/docs/users.md#lifecycle).

## Removing a server

*Remove server…* takes it off this device, or all of the person's. It needs nothing from the server, so it also works
when that is gone. **The account stays**: only the person's devices or recovery words can open it, and adding the server
again leads back to it.

- **Only this device**: the address is remembered, so that the vault does not bring it back.
- **All my devices**: the vault marks it removed, and each other device
  [asks](device-sync.md#nothing-is-erased-without-asking) before it takes it off. The server itself is told first, for
  five seconds at most, as this device is about to sign out of it. If no server could be told, the person hears that the
  other devices learn of it on the same network.

**Erasing what it leaves.** The account id is written down before the list changes. Then the store's key goes, the
store's files, the pins, the session and what a replacement still kept for it, each even when another failed. The note
stays until all of it worked, and the next start goes on with what is left.

## Names

A message carries its author's id and no name. [`names.rs`](../crates/raindrop_core/src/members/names.rs) asks the server
once for each, and again when that member is renamed, leaves or joins. An erased account without a name is *Unknown*.
