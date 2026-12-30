# Connecting to a server

How the app adds a server: from a typed address to a signed-in session in the server list. The code is in
[`lib/features/onboarding/`](../lib/features/onboarding/).

## Contents

- [Overview](#overview)
- [Step 1: the address](#step-1-the-address)
- [Step 2: signing this device in](#step-2-signing-this-device-in)
  - [Invite codes](#invite-codes)
  - [Refusals](#refusals)
- [Saving the server](#saving-the-server)
- [Backing out](#backing-out)
- [Afterwards](#afterwards)
- [Tests](#tests)
- [Related](#related)

## Overview

Raindrop has no directory server, so a client can only find a server by being told its address. The person types the
address and, the first time, a username. There is no password: the account is derived from the person's root secret and
the server's identity key, and the device signs in with its own key. See [Identity](identity.md).

[`ConnectServerFlow`](../lib/features/onboarding/controllers/connect_server_flow.dart) runs the whole process. It is
deliberately not a Riverpod provider. The connect and sign-in screens own it: a new one is made each time somebody
starts adding a server, and it is thrown away when they finish or back out.

## Step 1: the address

[`ConnectServerScreen`](../lib/features/onboarding/screens/connect_server_screen.dart) asks for a host, a port (default
`5001`) and an optional local nickname. Without a nickname the server is listed under its host. Host and port are
[`ServerAddressFields`](../lib/features/identity/widgets/server_address_fields.dart), which pairing and recovery use
too. The host is typed as an address: URL keyboard, no autocorrect (iOS would turn `localhost` into "local host"), no
suggestions and no smart punctuation.

Submitting does this:

1. `flow.probe()` calls `ServerService.GetServerInfo` to check that the server answers. This first call also opens the
   gRPC connection, and with it the TLS handshake `CertificatePinner` observes (see [Network layer](network-layer.md)).
   Unless the system trusts the certificate, what the server says about itself has to fit it
   (`ServerTrust.checkFirstContact`). A server with no identity key is refused
   (`auth_unavailable`), because there would be nothing to derive an account from.
2. `probe()` works out the account id with `IdentityCrypto.accountId(root, serverKey)`. The server knows the person by
   this id, it is the same from every device of theirs, and it is also this client's local storage key
   (`ServerProfile.id`). If the [vault](identity.md#the-vault) already names an account for this address under the same
   server key, that id is used instead: after a claim or an identity replacement the id no longer follows from the root.
3. A server that is already in the list is refused (`already_added`).
4. `flow.checkStatus()` calls `UserService.GetUserStatus` with that id.
5. The flow, the status and the display name are handed to `/connect/auth`.

## Step 2: signing this device in

[`ServerAuthScreen`](../lib/features/onboarding/screens/server_auth_screen.dart) depends on the `state` the server
returned:

| `state` | Screen shows | Then |
|---|---|---|
| `unregistered`, `erased` | A username field, or a claim code field behind *I have a claim code from the owner* | `flow.signIn(ref, username: …)` makes the account. With a claim code, `flow.useClaim` runs first ([reclaiming](identity.md#reclaiming-an-account)) |
| `active`, `left_preserved` | Nothing to fill in | It signs in as soon as it opens |

The second row is a person adding a server that another of their devices joined, or adding back one they removed.
Signing in restores a preserved account.

`flow.signIn` opens the server's crypto store through `cryptoEngineProvider`, because the session that follows opens the
same file and a store has only one owner. It then calls [`signInWithDevice`](identity.md#signing-in).

### Invite codes

`GetServerInfo` carries `registration`, which is `open` or `invite` (absent means open). `ServerInfo` exposes it as
`registrationOpen`, `registrationInvite` and `needsInvite`.

On an invite-only server (`ConnectServerFlow.needsInvite`), a person with no account yet also gets an *Invite code*
field. The code goes to `flow.signIn(inviteCode: …)` and `signInWithDevice(inviteCode: …)`, which send it as
`CompleteAuth.invite_code`. The field also appears when the server refuses a join with `invite_required`. A code the
server does not accept (`invite_invalid`) is reported in the form. A person who already has an account never needs a
code.

### Refusals

- `authenticator_required`: the account has an authenticator and this device does not hold its secret. A code field
  appears and the sign-in is repeated with the code. A backup code works too.
- `banned`: the person was removed from the server and is still out, as on any sign-in. See
  [Servers & sessions](servers-and-sessions.md#when-signing-in-needs-the-person).

## Saving the server

On success, `flow.persist(ref, session: ..., displayName: ...)`:

1. Pins the certificate fingerprint seen during the flow
   ([trust on first use](network-layer.md#certificatepinner-trust-on-first-use)) and the server's identity key
   (`ServerTrust.settlePins`), whether or not the system trusts the certificate. The key later lets the client follow a
   replaced certificate, and every sign-in is derived from it and signed against it. The flow's connection is held to
   that certificate too, since the session goes on using it.
2. Saves the session token to `SecureStore`.
3. Hands the new `ServerSession` over with `serverSessionProvider(guid).notifier.adopt(...)`. This comes before the
   server is listed, so that the session provider's first build takes this session and does not open a second one.
4. Tells the vault that the person added the server here (`VaultController.addedHere`, with the pins from step 1) and
   pushes that soon to the open servers.
5. Registers the server with `ServersController` and makes it the active one.

This is where a person adds a server; claim codes and deep links end here too. (`RecoverScreen` does the same for the
server the person recovers from.) `addedHere` writes the vault's entry for the address anew: for this account, not
removed, and newer than what was there. An older removal from another device therefore does not take the server off
again. See [Device sync](device-sync.md#removing-a-server).

## Backing out

A flow abandoned after it made this device's keys deletes them (`flow.dispose(container)`). Nothing lists the server, so
nothing else would ever use or remove them.

`dispose` takes the app's `ProviderContainer` and not a screen's `WidgetRef`. `ServerAuthScreen` calls it from its own
`dispose`, where its `ref` can no longer be used, and it goes on after awaits that the screen does not live through.
Each screen captures the container with `ProviderScope.containerOf` while it is still mounted.

## Afterwards

This flow is never used to sign in again. `ServerSessionController` renews a lapsed session by itself: see
[Servers & sessions](servers-and-sessions.md).

## Tests

- `test/features/onboarding/server_auth_screen_test.dart` backs out of the join screen and checks that the keys are
  deleted without an error.
- `test/features/onboarding/connect_server_flow_test.dart` adds a server over a real connection and checks the pins and
  the vault, with a certificate the system trusts and with the server's own.
- `test/features/onboarding/claim_code_test.dart` reads claim codes.
- `test/integration/reclaim_test.dart` takes an account back with a claim code, against a live server.

## Related

- [Identity](identity.md): the root, device sign-in, the vault, pairing, recovery and the authenticator.
- [Servers & sessions](servers-and-sessions.md): `ServersController`, `ServerSession`, and what runs on every launch.
- [Storage](storage.md): where each piece ends up.
- [Network layer](network-layer.md): `RaindropChannel`, `CertificatePinner` and `UsersApi`.
