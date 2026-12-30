# Servers & sessions

The local list of servers, the signed-in session for each of them, the server rail, and leaving or removing a server.
The code is in [`lib/features/servers/`](../lib/features/servers/).

## Contents

- [The server list](#the-server-list)
  - [`ServersController`](#serverscontroller)
  - [Erasing a removed server](#erasing-a-removed-server)
  - [The active server](#the-active-server)
- [`ServerSession` and `ServerSessionController`: the live connection](#serversession-and-serversessioncontroller-the-live-connection)
  - [Opening a session](#opening-a-session)
  - [When the server does not answer](#when-the-server-does-not-answer)
  - [When signing in needs the person](#when-signing-in-needs-the-person)
  - [Changing a session](#changing-a-session)
- [Author names](#author-names)
- [Server rail](#server-rail)
- [Leaving or removing a server](#leaving-or-removing-a-server)
  - [Leave server](#leave-server)
  - [Remove server](#remove-server)
- [Related](#related)

## The server list

Raindrop has no central directory, so the list on this device is the person's server list. Nothing in it is fetched. It
is kept in `AppPrefs.serverProfilesJson` (see [Storage](storage.md)). Their other devices learn of a server through the
[vault](identity.md#the-vault).

### `ServersController`

`serversControllerProvider` ([`servers_controller.dart`](../lib/features/servers/controllers/servers_controller.dart))
holds a `List<ServerProfile>`. A [`ServerProfile`](../lib/core/models/server_profile.dart) has an `id`, `host`, `port`
and `displayName`. The `id` is the person's account id on that server. [`ConnectServerFlow`](connecting-to-a-server.md)
derives it from the root secret and the server's identity key, or takes the id written in the vault or in a claim code.

- `.add(server)` does nothing if the id is already present. Otherwise it also takes the address off
  `AppPrefs.hiddenServers`.
- `.rename(serverId, displayName)`
- `.remove(serverId)` takes the server off the list and erases what this device holds for it. It is called by
  `removeServer` (this device or all devices) and by the leave dialog (with or without deleting the account).

### Erasing a removed server

`.remove` writes the account id to `AppPrefs.serversToErase` before the list changes, closes the crypto engine, and then
tries each erasing step even if another throws:

1. the store's key,
2. the store's files,
3. the pins and token (`SecureStore().forgetServer(serverId)`),
4. the server's entry in an [identity replacement](identity.md#replacing-the-identity).

The id stays listed until all of them worked. The next start, when the controller is first built, erases the listed ids
that are not in the server list.

`.add` never erases anything: it is synchronous, and the connect flow opens the new store before calling it. What an
earlier removal left of an id is erased in `cryptoEngineProvider` before the store is opened
(`ServersController.finishErasure`), and then only the store's key and files, not the pins. If even the key cannot be
deleted, the store is not opened until a later try works, and the server shows its usual store error. Opening the store
takes the id off the list.

### The active server

`activeServerIdProvider` (`String?`) is the server the shell is showing. On a cold start it restores the last active one
from `AppPrefs.lastServerId` if that still exists, and otherwise takes the first in the list, or `null` when there is
none.

`openedServersProvider` ([`server_presence.dart`](../lib/features/servers/controllers/server_presence.dart)) is the set
of servers the person has opened since the app started. They show as online there. The app follows every other server
only in the background, on a hidden event stream, for its [notifications](notifications.md). A server once opened stays
in the set for the rest of the run.

## `ServerSession` and `ServerSessionController`: the live connection

`ServerSession` ([`session_controller.dart`](../lib/features/servers/controllers/session_controller.dart)) holds a
server's `ServerProfile`, its `RaindropChannel` (`client`, one pinned HTTP/2 connection), the bearer token and the
signed-in `UserProfile`.

The API wrappers are `late final` fields over that one channel: `UsersApi`, `ChannelsApi`, `MembersApi`,
`TextMessagesApi`, `RolesApi`, `VoiceApi`, `E2eeApi`, `AttachmentsApi` and `NotificationsApi` (see
[Network layer](network-layer.md)). They are not passed in, so a new domain is one line here and nothing at the places
that build a session.

`serverInfoProvider(serverId)` is what the server says about itself (`ServerService.GetServerInfo`), read once per
session: its capabilities, and where it sends pushes.

### Opening a session

`serverSessionProvider` is an `AsyncNotifierProvider.family<ServerSessionController, ServerSession?, String>` keyed by
`serverId`. On a cold start, `build(serverId)` does this for a server in the list:

1. Finds the `ServerProfile` in `ServersController`'s list. Without one the session is `null`.
2. Reads the session token from `SecureStore`. If there is one, it builds a `RaindropChannel` pinned to the stored
   fingerprint and calls `UserService.GetMe`. Without a stored fingerprint the channel accepts only a certificate the
   system trusts.
3. With no token, or on `invalid_session`, signs in again with the device key
   ([`signInWithDevice`](identity.md#signing-in)) and saves the new token. Sessions lapse after twelve idle hours, and a
   restarted server forgets them all; the person notices neither.
4. On `network_error` (nothing answered, or not within the 20 s deadline) it throws, because not reaching a server says
   nothing about the account.
5. On a certificate mismatch it follows the change only if the pinned identity key signed the new certificate
   (`ServerTrust.followCertificateChange`), and then tries steps 2 and 3 again.
6. With the session open, it brings the pins up to date
   ([`ServerTrust.settlePins`](network-layer.md#servertrust-following-a-certificate-change)): a server that an older
   build left without them is pinned, and goes into the [vault](identity.md#the-vault), and a renewed certificate is
   followed. The fingerprint is registered with `PinRegistry` too, for the voice engine's sockets
   ([Voice](voice.md#how-a-call-is-carried)). When the identity key is missing and there is no session to restore,
   this comes before step 3, which needs the key.

While the person's [identity is being replaced](identity.md#replacing-the-identity) and this server is still to be seen
to, a stored token belongs to the old identity and is not used. The sign-in is then `replaceIdentityOnServer`, and its
outcome is recorded with `IdentityReplacementController.record`. A server that cannot be reached stays pending and is
done when its session next opens.

### When the server does not answer

An error puts `ServerUnreachablePane` (`features/servers/widgets/`) in the chat pane, beside the rail (`HomeShell`'s
`_SignedOutLayout`). It says "Can't reach …", names the stored `host:port`, and offers **Try again** and
**Remove server…**. A server that is gone for good never answers, so removing it cannot depend on an answer.

### When signing in needs the person

Any other failure makes the session `null` and records why in `signInFailureProvider(serverId)`.
[`SignInPane`](../lib/features/servers/widgets/sign_in_pane.dart) then takes the chat pane's place and asks for the one
thing that is missing:

| Refusal | Means | Asks for |
|---|---|---|
| `authenticator_required`, `invalid_authenticator_code`, `authenticator_locked` | The device is new to an account with an authenticator and does not hold its secret | A code or a backup code. With both lost, it offers to start [a wait](identity.md#waiting-out-a-lost-authenticator) |
| `authenticator_required` while the [identity is being replaced](identity.md#replacing-the-identity) there | The old authenticator's code, or an old backup code, was not given | That code. The pane says so |
| `recovery_pending` | This device is waiting to be let in without a code | Nothing. It says when, and signs in by itself then, or takes a code |
| `recovery_cancelled` | One of the person's devices stopped the wait | A code or a backup code |
| `invalid_username` | The server no longer has the account (reset or erased) | A username, to join again |
| `invalid_credentials`, `device_exists` | This device was removed from the account | A go-ahead. Its keys for the server are deleted and new ones made |
| `banned`, `removed_from_server` | A moderator kicked or banned this account | Nothing that helps; see below |
| `identity_mismatch` | The account belongs to another identity now: [replaced](identity.md#replacing-the-identity) from another device, or [taken back with a claim code](identity.md#reclaiming-an-account) | **Pair again** with a device that holds it. This device keeps its messages |
| Anything else | | **Try again** |

After a kick the pane says "A moderator removed you from *server* until *date*". The date is `until` in
`ErrorInfo.metadata`, in ISO 8601 UTC. After a ban it says "You are banned from *server*". Both have **Try again**.

Every case also offers **Remove server…**. The pane calls `ServerSessionController.signInWith(...)`, and
`requestRecovery()` to start a wait.

### Changing a session

- `.adopt(session)` takes a fresh session from [`ConnectServerFlow.persist`](connecting-to-a-server.md) or `signInWith`.
  It does not set `state`. It puts the session aside and invalidates the provider, and the next `build` returns it (and
  closes its channel when it is rebuilt). If `state` were set directly, a build already in flight could land afterwards
  with a second session, and everything that follows the session (device setup, the event stream, channel groups) would
  start twice.
- `.logout({forgetDevice})` clears the stored token, sets the state to `null` at once, and then sends
  `UserService.Logout` without waiting for it (five-second timeout, failures ignored). With `forgetDevice` it sends
  `DeviceService.RevokeDevice` for this device instead. Removing a server has to work when the server is down.
- `.leave({preserveData})` calls `UserService.LeaveServer` and then clears the token and the state too. Its failures are
  not swallowed. There is no password to confirm with: the server accepts that the session is bound to a device, and the
  dialog has the person unlock first.

## Author names

A message carries its author's UUID and no name. `userLookupProvider`
([`user_lookup.dart`](../lib/features/servers/controllers/user_lookup.dart)), keyed by `serverId` and `userId`, resolves
it with `UserService.LookupUser`. Riverpod's cache per argument means one request per author, however many messages they
wrote. An entry is dropped and looked up again when that member is renamed, leaves or joins, so every message they wrote
shows the new name.

`displayNameFor` gives the name to show: the username, `Unknown` for an erased account with no name left, or the first
part of the UUID while the lookup runs or after it failed. See
[Messages and chat](messages-chat.md#resolving-author-names).

## Server rail

[`server_rail.dart`](../lib/features/servers/widgets/server_rail.dart) is the leftmost pane of the shell. It has one
avatar per server, with the first letter of its `displayName`, and below them the `rail.footer`
[layout slot](layout.md). The slot holds an "add server" button that pushes `/connect`, unless the person moved, added or
removed buttons there. The selected server's avatar is drawn as a drop, a server with something unread has a dot beside
it, and a muted one has a crossed-out bell. Tapping an avatar calls `activeServerIdProvider.notifier.select`, so another
server is always one tap away, however deep in a channel the person is. Discord-style clients work the same way.

The rail is the only pane on screen for every server, signed in or not. `HomeShell`'s `_SignedOutLayout` keeps it beside
`SignInPane` and `ServerUnreachablePane`, and the narrow layout puts it in the drawer. That is why a server's menu, with
its *Server settings*, opens from its avatar.

User settings sit beside the person's name in the channel list by default. The two signed-out panes have no channel list
beside them, so they link to User settings themselves. See [Settings](settings.md).

## Leaving or removing a server

Right-click a server's avatar, or long-press it on touch, for its menu. The channel tiles use the same gesture (see
[Channels](channels.md)). The entries come from
[`server_actions.dart`](../lib/features/servers/widgets/server_actions.dart), which the server list in Device settings
and the Server settings page use too:

- *Mark as read* and *Mute server…* (or unmute) are only in the rail's menu, and only when the server keeps them. See
  [Notifications](notifications.md).
- *Server settings* opens `/servers/<id>/settings` (see [Settings](settings.md#serversettingsscreen)).
- *Leave server* and *Remove server…* are described below.

### Leave server

[`leave_server_dialog.dart`](../lib/features/servers/widgets/leave_server_dialog.dart) has an *Erase my account* switch,
off by default. It is `preserveData` inverted. Off, the account stays inactive but reserved until the server's retention
runs out. On, it is erased at once. See the server's
[Users doc](../../RaindropServer/docs/users.md#lifecycle).

The person unlocks the device (`confirmUnlock`). The dialog then hangs up a call on that server, calls
`serverSessionProvider(id).notifier.leave(...)`, and last `ServersController.remove(id)`. The address goes into
`AppPrefs.hiddenServers`, so the vault does not put the server back on this device.

### Remove server

*Remove server…* is `confirmRemoveServer`
([`remove_server.dart`](../lib/features/servers/widgets/remove_server.dart)). The rail's menu, the server list in Device
settings, Server settings, `ServerUnreachablePane` and `SignInPane` all use it. A person with other paired devices is
asked **Only this device** or **All my devices**
([`removeServer`](../lib/features/servers/controllers/server_removal.dart)); one without is only asked to confirm.

It is local, and works with the server down or gone. It leaves a call on that server, then runs
`logout(forgetDevice: true)` and `ServersController.remove`.

- *Only this device* records the address in `AppPrefs.hiddenServers`, so the [vault](identity.md#the-vault) does not put
  the server back.
- *All my devices* first marks the server `removed` in the vault and writes the vault to that server before signing out
  of it, for five seconds at most and ignoring failures. When no open server could be written to, a snack bar says that
  the other devices hear of it when they are next on the same network
  ([Device sync](device-sync.md#removing-a-server)).

The mark is only made when the vault's entry is for this server's account. After a reinstall, the entry at the same
address may be the live server's, and then the removed one only goes from this device.

Each other device [asks](device-sync.md#nothing-is-erased-without-asking) whether to take the server off too, with its
messages, when it next hears of the removal. *Keep* there keeps it on that device only and leaves the vault as it is.

**The account is not deleted.** It stays on the server, where only this person's paired devices or recovery words can
sign in to it. Adding the server again arrives back at it. That is also the person's newest word on the address
(`VaultController.addedHere`), so an older removal is not asked about again.

## Related

- [Connecting to a server](connecting-to-a-server.md): how a `ServerSession` first comes into being.
- [Storage](storage.md): `AppPrefs` (server list, last active id) and `SecureStore` (fingerprint, token).
- [Settings](settings.md): Server settings, and the server list in Device settings.
