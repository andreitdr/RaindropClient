# Platforms

There is one core and three UIs ([architecture](architecture.md#one-core-three-uis)). This page is about what a system or a
window's size changes.

## By width

What is shown goes by how wide the window is, and not by what it runs on. A phone is a narrow window.

| Width | What changes |
|---|---|
| Under 680 | One pane at a time: the servers and channels are a drawer on the left, the members one on the right. The call's bar has the buttons that the person's panel has otherwise |
| From 680 | The panes side by side, as the person has [arranged](layout.md) them |
| From 840 | [Settings](settings.md) beside the list of them |

Pages of settings and lists stay in a column of 720 at most, so that a label and its switch are not at opposite ends of a
wide window. A UI tells the core its width, which decides.

**Menus and dialogs** are each system's own. On a phone a dialog is a sheet that comes up to the thumb. On a computer or a
tablet it is in the middle, and a menu opens where the pointer is.

**What the core has to know of a system** is in [`platform.rs`](../crates/raindrop_app/src/platform.rs): which one it is, what
it can do, and what only it can do.

## What each has

| | macOS | iOS | Android | Windows | Linux |
|---|:-:|:-:|:-:|:-:|:-:|
| Unlocking | Touch ID, password | Face ID, passcode | Fingerprint, face, passcode | Windows Hello | The app's own PIN |
| A code from another device by camera | ✓ | ✓ | ✓ | — | — |
| [Copy of the identity](identity.md#cloud-backup) with the person's account | — | iCloud Keychain | Block Store | — | — |
| Picking the microphone and speakers | ✓ | — | — | ✓ | ✓ |
| Earpiece or loudspeaker | — | ✓ | ✓ | — | — |
| [Camera effects](voice.md#camera) | ✓ | ✓ | ✓ | — | — |
| [What can be shared](voice.md#sharing-a-screen) | Screen, window | Whole screen | Whole screen | Screen, window, its sound | Screen, window |
| [Going on with the window closed](background-and-live-calls.md) | ✓ | — | — | ✓ | With a tray |
| [Pushes](notifications.md#pushes-to-phones) | — | ✓ | ✓ | — | — |

A system without a way to unlock uses the PIN as well.

## Phones

**A phone stops an app that leaves the screen.** Two things follow:

- **A call has to ask to go on.** iOS allows it for the `audio` background mode. Android wants a service with a notification
  ([`CallService`](../apps/android/app/src/main/kotlin/com/raindrop/client/calls/CallService.kt)), which may only be started
  while the app is in front. So it lasts as long as the call, also while that is put together again.
- **What happened meanwhile was missed**, and no server says it again. When the app comes back it asks each server for a new
  `ready`, and everything is read once more ([live updates](live-updates.md)).

**Two speakers and no list of devices.** The button for them is in the call's bar and is remembered. It begins with the
loudspeaker, as somebody who joins from a list of channels listens rather than holding the phone to their ear. A headset wins
over both.

**A call never rings**, so it is not in the phone's own list of calls, and an iPhone shows its microphone's mark instead of a
green clock.

## Permissions

Each is asked for when it is first needed. Without any of them the rest works.

| Permission | For | Without it |
|---|---|---|
| Microphone | Speaking in a call | Listening |
| Camera | Being seen in a call, reading another device's code | No picture, and the code is typed |
| Screen recording: once on macOS, each time on a phone and with Wayland | Sharing | Watching only |
| Notifications | New messages, and the call on Android | None, though the call goes on |
| Local network: iOS, macOS, Android 17 | [Device sync](device-sync.md), and a server at home on Android | The devices do not find each other |
| Accessing the keychain on a Mac | The identity | The app cannot open. See [storage](storage.md#the-keystore) |

Why each is needed is in the text that Apple's systems show, in [`project.yml`](../apps/apple/project.yml), and in the
comments of [`AndroidManifest.xml`](../apps/android/app/src/main/AndroidManifest.xml).

## Notifications

One for each channel, which another for it takes the place of. What they say is in [notifications](notifications.md).

- **macOS** groups them by channel. Opening one brings the window back.
- **Windows** wants a registered id of an app that has no installer. The app registers `Raindrop.Client` when it starts.
  Opening a notification does something only while the app runs.
- **Linux** shows them through the desktop's own service, over D-Bus.
