# Settings

They are split by what they belong to: this device, the person, or one server. The code is in
[`screens/settings`](../crates/raindrop_app/src/screens/settings), and each UI draws it as [pages](architecture.md#pages).

| Page | Opened from |
|---|---|
| This device | *User settings*, beside the person's name. Also where a server is signed out or cannot be reached, as there is no such panel there |
| Identity & devices | This device's settings |
| A server | Its name above its channels, its menu in the rail, or the list in this device's settings |

**From 840 px** they are one page, with a list of entries at the side, and open at the entry that was asked for. Choosing
another is no step to go back through. Narrower, each is a page of its own.

## This device

### Appearance

A card for each [theme](theming.md), with a small drawing of the main view in its colours. *New theme* begins as the one in use.
Deleting asks.

### Layout

*Customize layout* opens the [editor](layout.md#the-editor), where the window has room for it.

### Chat

- **Show when I am typing**, usually on. Off, nobody sees that this person writes, and they still see others.
- **Keep messages** forever, or for a year, 90 or 30 days. Older ones are erased for good, on every server. Choosing a shorter
  time asks first, as it erases at once. The person's other devices each
  [ask as well](device-sync.md#nothing-is-erased-without-asking), and follow a longer time by themselves.

### Voice & video

*Camera & effects* opens the [same dialog](voice.md#camera) as in a call. On a computer there are the microphone and the
speakers to choose, then on every system the output volume and three switches: echo cancellation, noise suppression and gain
control. *System default* is the app's own entry: WebRTC lists the default as a device too, and the engine leaves that one
out. A call takes each change at once. What is remembered is which camera and which effect, never that the camera is on.

### Background

| Switch | Where | Off |
|---|---|---|
| Keep running in the menu bar, the notification area, or the tray | macOS, Windows, Linux | Closing the window quits, and leaves the call |
| Show calls as a Live Activity | iOS, macOS from 27.3 | A Mac shows them at the notch or in the menu bar |
| Show calls in the status bar | Android | The call has a plain notification, which it needs to go on |

Both are usually on. What they do is in [outside the window](background-and-live-calls.md).

### Servers on this device

Each with its address, and *Leave server* and *Remove server…* in its menu
([servers](servers-and-sessions.md#leaving-a-server)).

*About Raindrop* on Windows and Linux names Slint, which draws the app there and asks for that in its licence.

## Identity & devices

What wants the person comes first: somebody getting in with the recovery words, a lost device that is still to be cut off, an
identity that is still to be replaced somewhere, words that were never checked, or this being the only device. Below:

- **Your devices**: this one, which can be renamed, and the others with how their [sync](device-sync.md) stands. *Pair a
  device*, *I lost a device*, *Replace my identity*.
- **Getting back in**: *New recovery words*, *Check my recovery words*, *Retire older recovery words* while a server still
  takes some, the authenticator, new backup codes, and the copy in iCloud or with Google.
- **App lock**: how this device is unlocked.

All of it is explained in [identity](identity.md).

## A server

It opens without a session too, so also for a server that is down, and closes when the server is removed.

| Section | What is there | When |
|---|---|---|
| Your account | The [username](members-presence.md#usernames) | Signed in |
| Members | [Roles](roles.md) | Signed in |
| | Removed members and invites | With the right to kick, ban or invite |
| | Reported messages, and how many are open | For administrators |
| Encryption | This device and the person's others on that server, and members whose [key has changed](crypto.md) | Always. It says why when there is none |
| Leave this server | *Leave server*, *Remove server…* | Always |
