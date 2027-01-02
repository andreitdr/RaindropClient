# Roadmap

What the app has, and what it does not have yet. Each feature's page says how it works, and the
[parity list](parity.md) where it was seen working. The [server](../../RaindropServer/docs/roadmap.md) and
[RaindropCrypto](../../RaindropCrypto/docs/roadmap.md) have lists of their own, and what is missing here is often missing
there too.

## What there is

| | |
|---|---|
| [Identity](identity.md) | One for all servers, held by the person's devices, without a password. Pairing, recovery words, an authenticator, and what to do about a lost or a stolen device |
| [Servers](servers-and-sessions.md) | Any number, each pinned, with an account of its own |
| [Device sync](device-sync.md) | A person's devices keep each other's messages, settings and servers the same, directly over the network they share |
| [Channels](channels.md) | With categories, topics and an order, and direct messages with blocking |
| [Messages](messages-chat.md) | Encrypted end to end: replies, edits, reactions, mentions, pins, typing, search on the device, and messages that disappear |
| [Files](attachments.md) | Encrypted with a key each, sent on after a break, shown and played in the conversation |
| [Calls](voice.md) | Encrypted, with cameras, effects, and shared screens and windows |
| [Outside the window](background-and-live-calls.md) | Calls go on and are shown there, on every system |
| [Members](members-presence.md) | Who is there, sealed profiles, [roles](roles.md), kicking, banning, invites and reports |
| [Notifications](notifications.md) | Who wrote and where, never what. Sealed pushes to phones |
| [Look](theming.md), [layout](layout.md) | Themes and a main view of the person's own |

## Not implemented yet

**Calls**

- Push-to-talk, and a volume for the microphone.
- Camera effects on Windows and Linux. RaindropCrypto has them for all systems. What is missing is taking each picture on its
  way from the camera.
- The sound of a tab in Firefox and Safari, which hand out none, and of a screen before Android 10 and iOS 27.2.
- The sound of one app on Android 17, which may be able to.
- A hardware encoder for shares. Another codec would first have to be shown to leave nothing unencrypted.
- 60 pictures a second from an iPhone's screen, which an extension with 50 MB of memory hands over one by one.
- Ringing, and a place in the phone's own list of calls.
- Saying in the settings when Android was told not to show the app's calls in the status bar.
- Buttons in the taskbar's preview on Windows, and a notification with buttons on a Linux without a tray.

**Identity**

- A question on the person's devices when a new one starts pairing.
- Identities that were compared and approved reach another device only over a shared network.

**Notifications**

- Opening one on Windows while the app does not run.
- Taking them down on an iPhone when a channel was read elsewhere works as well as iOS lets it.

**Chat**

- Threads, which the server lacks as well.

### Packaging

- **The stores.** There is an `.apk`, but no bundle for Google Play and nothing for iPhones.
- **Signatures.** The Mac and Windows apps are signed by nobody. Until a team signs the Mac app, it keeps its secrets in the
  [login keychain](storage.md#the-keystore), asks for the password again after an update, and has no copy in iCloud. Moving on
  has to bring those secrets along.

## Not planned

- **The web.** The app checks certificates itself and keeps keys in the system's keystore. A browser allows neither.
- **Anything but Raindrop servers.** No bridges, and no servers that talk to each other.
- **Unencrypted messages where there is encryption.** They are only for servers that allow them openly.
- **What a message says in a notification**, as those of a phone pass through Apple or Google.
