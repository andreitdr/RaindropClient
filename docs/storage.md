# Storage

Where the app keeps what it has to remember, and where something new goes. The code is in
[`storage`](../crates/raindrop_core/src/storage).

| If it is … | it goes into … |
|---|---|
| What signs this device in or protects its data | The keystore, per server: [`ServerSecrets`](../crates/raindrop_core/src/storage/server_secrets.rs) |
| A secret of the person's that belongs to no server | The keystore: [`IdentityStore`](../crates/raindrop_core/src/identity/store.rs) |
| Messages, private keys and groups | The server's encrypted store: [`CryptoStores`](../crates/raindrop_core/src/storage/crypto_stores.rs) |
| A setting or a list that is no secret | [`Preferences`](../crates/raindrop_core/src/storage/preferences.rs) |

## The keystore

`Keystore` is one trait, which each system implements:

| System | Where |
|---|---|
| macOS, iOS | The keychain |
| Android | A file, encrypted under a key that Android's Keystore never hands out |
| Windows | A file, encrypted under one key in Credential Manager |
| Linux | A file, encrypted under one key in the desktop's keyring (GNOME Keyring, KWallet) |

**A Mac app signed without a team** is refused the keychain that secrets normally go to. `SingleItem` then keeps them all
in one item of the login keychain, so an update asks for the person's password once and not a dozen times.

For each server (`server.<id>.…`):

| Key | What |
|---|---|
| `fingerprint`, `identity` | The pinned certificate, and the server's own key ([network layer](network-layer.md#trusting-a-server)) |
| `token` | The session |
| `dbkey` | The key of the server's encrypted store |
| `pushkey`, `pushtoken` | What pushes from this server are sealed with, and where they go ([notifications](notifications.md)) |

Taking a server off this device removes all of them at once. The person's own (`client.…`) stay: the root, the recovery
seed and recipient, the authenticator, this install's id, the PIN, the devices this one syncs with
(`client.device_sync`), and the journal of a replacement that is under way (`client.identity_replacement`). What each is
for is in [identity](identity.md#what-a-device-holds).

A server's account id is no secret: the server tells it to every member.

## The encrypted store

Each server has one SQLCipher file, `raindrop-<id>.db`, with this device's private keys, its groups, the messages it has
read, and the index they are searched with. It goes when the server is taken off the device.

The key can be lost while the file stays, as when the keychain is reset. The file can never be opened again then. So it is
thrown away, and the device signs in as a new one of the same account. Android keeps the app's files out of its backups, so
none comes back without its key.

## Preferences

One file, `preferences.json`, read when the app starts and written whole. Nothing in it is secret. A value that is missing
or of the wrong kind reads as the default, so a setting that is added later starts with it.

Some that need a word:

- `servers.to_erase` is written before a server leaves the list, and cleared once its store and keys are gone. What is
  left of it is finished at the next start.
- `servers.hidden` has the servers taken off this device, so that the vault does not bring them back.
- `chat.keep_messages_days` counts only from 30 to 36500. Anything else reads as "for ever", which erases nothing.
- `identity.vault` is the person's [vault](identity.md#the-vault) as this device has it.

## Other files

- **The layout** of the main view is `layout.json`, a file of its own, because the person may export, copy and import it
  ([layout](layout.md)).
- **Attachments** are kept as they came, encrypted, up to 512 MB, and the ones unused for longest go first. What is opened
  lies readable in `cache/opened`, which is emptied whenever the app starts ([attachments](attachments.md)).
- **The copy in the cloud** is the one thing that leaves the device on purpose, and only when the person turns it on
  ([identity](identity.md#cloud-backup)).
