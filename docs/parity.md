# Parity with the Flutter client

Every feature of the Flutter client, and how far the Rust client has it. This list is how the rewrite knows it is
done: nothing merges into `internal` while a row still has a `·`. Where the old docs and the Dart code disagree, the
code decides.

| Mark | Meaning |
|---|---|
| `·` | Not built yet |
| `✓` | Built, and seen working or covered by a test on that platform |
| `?` | Built and compiled, but not verified there. The last section says what is missing |
| `—` | Does not apply |

Most screens are pages of the core, which each UI draws with one renderer ([architecture](architecture.md#pages)). Their
flows are tested once, against a real server. Such a row has a `✓` on a platform when the kinds of rows it is made of
were seen there.

## Connecting and sessions

Specified by [connecting-to-a-server](connecting-to-a-server.md), [servers-and-sessions](servers-and-sessions.md), [network-layer](network-layer.md), [live-updates](live-updates.md).

| Feature | Core | macOS | iOS | Android | Windows | Linux |
|---|:-:|:-:|:-:|:-:|:-:|:-:|
| One pinned gRPC connection per server; system trust first, then the pinned fingerprint | ✓ | — | — | — | — | — |
| Follow a certificate change only when the pinned identity key signed it | ✓ | — | — | — | — | — |
| Refusals as typed errors: reason, `RetryInfo`, metadata | ✓ | — | — | — | — | — |
| Connect screen: address, server info, refusing a server with no identity key | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Sign-in screen: username for a new account, none for a returning one | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Invite code when the server is invite-only or asks for one | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Claim code from the owner | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Authenticator code asked only when this device cannot compute it | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Session restore at launch, signing in again with the device key | ✓ | — | — | — | — | — |
| Sign-in pane: removed device, erased account, banned until a date, banned, Try again | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Unreachable pane with retry and Remove server | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Event stream: heartbeat, reconnect with backoff, resubscribe, hidden from presence | ✓ | — | — | — | — | — |
| Live sync: re-read on ready, buffer early events, poll only while down | ✓ | — | — | — | — | — |
| Catch up when the app returns to the front | ✓ | — | ✓ | ✓ | — | — |
| Several servers at once; last one restored | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Server rail with drops, unread and mention marks | ✓ | ? | ? | ? | ? | ? |
| Server menu: mark as read, mute, settings, leave, remove | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Leave server: keep or erase the account, unlock first, hang up | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Remove server: only this device, or all my devices | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Finish erasing a removed server's data after a crash | ✓ | — | — | — | — | — |

## Identity

Specified by [identity](identity.md).

| Feature | Core | macOS | iOS | Android | Windows | Linux |
|---|:-:|:-:|:-:|:-:|:-:|:-:|
| Welcome: new, pair, recovery words, restore a cloud copy | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| 24 recovery words shown once and typed back | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Unlock once per launch: system biometrics or passcode | ✓ | ? | ✓ | ? | ? | — |
| App PIN where the system cannot unlock (6 characters, not one digit repeated) | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Unlock again before sensitive actions | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Identity unreadable screen instead of Welcome | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Login keychain, one item, on ad hoc signed Macs | — | ? | — | — | — | — |
| Vault: merge, seal, sync with each server, times and ties | ✓ | — | — | — | — | — |
| Settings follow between devices: theme, layout, member media, typing, keep days | ✓ | — | — | — | — | — |
| Questions before anything the vault says erases messages | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Pair a device: code `RDP2-…`, QR, five minutes, relay checks | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Scan a pairing code with the camera | — | ? | ? | ? | — | — |
| Copy message history while pairing, with progress | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Recover with words, also after a theft | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| New recovery words, older words list, retiring them | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Reminders to check the words | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Emergency kit (PDF) | ✓ | ? | ✓ | ✓ | ? | ? |
| Authenticator: set up, remove, backup codes | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Waiting out a lost authenticator; other devices can stop it | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Cloud backup: iCloud Keychain, Block Store | ✓ | — | ? | ? | — | — |
| I lost a device | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Replace my identity, with journal and offline servers finished later | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Reclaim an account (a claim code from the owner) | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Rename this device | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |

## Device sync

Specified by [device-sync](device-sync.md).

| Feature | Core | macOS | iOS | Android | Windows | Linux |
|---|:-:|:-:|:-:|:-:|:-:|:-:|
| Noise channel over TCP, one key a day | ✓ | — | — | — | — | — |
| Find the person's devices on the network (DNS-SD) | ✓ | ? | ✓ | ? | ? | ? |
| Approve by pairing, by comparing 20 digits, or by vouching | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Message history kept the same, resumable | ✓ | — | — | — | — | — |
| Device list: last synced, remove, pair again | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |

## Channels

Specified by [channels](channels.md).

| Feature | Core | macOS | iOS | Android | Windows | Linux |
|---|:-:|:-:|:-:|:-:|:-:|:-:|
| Channel list: unread, mute, voice participants | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Create, rename, delete, with the server's name rules | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Topics, order, categories; menus everywhere | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Drag to arrange | ✓ | ? | — | — | ? | ? |
| Direct messages: open, list, block, unblock | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Disappearing messages: 1 day, 1 week, 4 weeks, badge | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |

## Messages

Specified by [messages-chat](messages-chat.md), [crypto](crypto.md), [wire-format](wire-format.md).

| Feature | Core | macOS | iOS | Android | Windows | Linux |
|---|:-:|:-:|:-:|:-:|:-:|:-:|
| Timeline: day headings, grouping, tombstones, security marks | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| History paging by cursor, load newer, jump to present | ✓ | ? | ? | ? | ? | ? |
| Jump to a message and highlight it for 2 s | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Optimistic sending, retry, discard | ✓ | ? | ? | ? | ? | ? |
| MLS groups: join, catch up, welcomes, key packages, reconcile, generations | ✓ | — | — | — | — | — |
| Decrypt oldest first; other devices' history | ✓ | — | — | — | — | — |
| Payload version 2, reading version 1 | ✓ | — | — | — | — | — |
| Rotate this device's keys (7 days or 500 messages) | ✓ | — | — | — | — | — |
| Attestations; hide what could not be reported or names the wrong author | ✓ | — | — | — | — | — |
| Changed identity key: banner, dialog, safety number, held messages | ✓ | ? | ? | ? | ? | ? |
| Encryption setup pane | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Edit, reply, react (emoji picker) | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Delete: own always, others' with permission | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Report, with the choice to reveal files | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Pin, unpin, pins panel | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Mentions: suggestions, highlight | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Typing indicator, sending and showing | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Search: FTS index, panel, Cmd/Ctrl+F, jump | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Keep messages: forever, 1 year, 90 days, 30 days | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Forget expired messages on time | ✓ | — | — | — | — | — |
| Message toolbar on hover, sheet on long press, selectable text | — | ✓ | ✓ | ✓ | ✓ | ✓ |

## Attachments

Specified by [attachments](attachments.md).

| Feature | Core | macOS | iOS | Android | Windows | Linux |
|---|:-:|:-:|:-:|:-:|:-:|:-:|
| Pick files; drop files on the desktops | ✓ | ? | ? | ✓ | ? | ? |
| Policy, permission and content checks before sending | ✓ | — | — | — | — | — |
| Encrypted upload in frames, resume, progress, cancel | ✓ | ? | ? | ✓ | ? | ? |
| Encrypted download, cache of 512 MB, plaintext folder emptied | ✓ | — | — | — | — | — |
| Image, video and audio previews inline; full view | ✓ | ? | ✓ | ✓ | ✓ | ✓ |
| Video thumbnails | — | ? | ? | ? | ✓ | ✓ |
| File card, saving, warnings, disguised programs blocked | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |

## Members and moderation

Specified by [members-presence](members-presence.md), [roles](roles.md).

| Feature | Core | macOS | iOS | Android | Windows | Linux |
|---|:-:|:-:|:-:|:-:|:-:|:-:|
| Roster by presence, pushed updates | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Member card: picture, about, roles, actions | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Profiles: sealed picture and about line, editor | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Change username | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Kick (1 hour, 1 day, 7 days), ban | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Removed members and invites | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Reported messages: filter, resolve, dismiss, reopen, note, files | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Open report count | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Roles: list, editor, permissions from the server, assign | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |

## Notifications

Specified by [notifications](notifications.md).

| Feature | Core | macOS | iOS | Android | Windows | Linux |
|---|:-:|:-:|:-:|:-:|:-:|:-:|
| Unread state and mutes synced with the server | ✓ | — | — | — | — | — |
| Mute choices for channels and servers | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Mark read when the newest message is on screen | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| System notification: who and where, never what; mentions | ✓ | ? | ✓ | ✓ | ? | ? |
| Opening one jumps to the message | ✓ | ? | ✓ | ✓ | ? | ? |
| Encrypted pushes through each server's gateway | ? | — | ? | ? | — | — |
| Clear pushes take notifications down | — | — | ? | ? | — | — |

## Calls

Specified by [voice](voice.md), [mobile](mobile.md).

| Feature | Core | macOS | iOS | Android | Windows | Linux |
|---|:-:|:-:|:-:|:-:|:-:|:-:|
| Join, leave, switch, move the call to this device | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Signalling through the pinned server | ✓ | — | — | — | — | — |
| Media key from the MLS group, rotation every 10 minutes, right key slot | ✓ | — | — | — | — | — |
| Refuse AV1 and unencrypted media, silence what does not decrypt | ✓ | — | — | — | — | — |
| Lock state in the call bar | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Mute, deafen as settings; mute for everyone | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Speaking ripples | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Per-member volume, mute, hide camera | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Microphone and speaker choice | ✓ | ? | — | — | ? | ? |
| Earpiece or loudspeaker | ✓ | — | ? | ? | — | — |
| Echo cancellation, noise suppression, gain control | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Failed microphone: explained, retry | ✓ | ? | ? | ? | ? | ? |
| Rejoin after a network drop, five tries | ✓ | — | — | — | — | — |
| Hang up releases every device at once; leave before quitting | ✓ | ? | ? | ✓ | ? | ? |
| Camera: sheet, preview, picker, 360p/540p/720p, grant before track | ✓ | ? | ? | ✓ | ? | ? |
| Camera effects: blur, picture, strength | ✓ | ✓ | ✓ | ✓ | — | — |
| Camera off in the background | — | — | ? | ✓ | — | — |
| Video tiles, placeholders, sizes reported to the media server | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Share a screen or a window, picker with thumbnails | ✓ | ? | — | — | ? | ? |
| Share a phone's whole screen | ✓ | — | ? | ✓ | — | — |
| A window's sound, Windows 11, with the process-tree guard | ✓ | — | — | — | ? | — |
| Share quality: ladder, ceilings, change without stopping | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| What the share is really sending, and why | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Watch a share: stage, strip, full view, quality, volume | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |

## Outside the window

Specified by [background-and-live-calls](background-and-live-calls.md).

| Feature | Core | macOS | iOS | Android | Windows | Linux |
|---|:-:|:-:|:-:|:-:|:-:|:-:|
| Keep running with the window closed, setting | — | ✓ | — | — | ? | ? |
| Menu bar item, tray or notification-area icon with call controls | — | ✓ | — | — | ? | ? |
| Notch island or menu bar pill | — | ? | — | — | — | — |
| Live Activity (macOS 27.3+, iOS) | — | ? | ✓ | — | — | — |
| Call notification, chip, Live Update, foreground service | — | — | — | ✓ | — | — |
| Hide call details while locked | ✓ | — | — | — | — | — |
| One Raindrop at a time | — | — | — | — | ? | ? |
| No App Nap while hidden or in a call | — | ? | — | — | — | — |

## Look, layout and settings

Specified by [theming](theming.md), [layout](layout.md), [settings](settings.md), [native-feel-per-platform](native-feel-per-platform.md).

| Feature | Core | macOS | iOS | Android | Windows | Linux |
|---|:-:|:-:|:-:|:-:|:-:|:-:|
| Light and dark themes, match the system | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Theme editor, custom themes, contrast correction | ✓ | ✓ | ✓ | ✓ | ? | ? |
| Drops, ripples, ground and sheet, Commissioner font | — | ✓ | ✓ | ✓ | ✓ | ✓ |
| Wide layout with four panes; one pane and drawers under 680 | — | ✓ | ✓ | ✓ | ✓ | ✓ |
| Layout file, normalising, unknown ids kept | ✓ | — | — | — | — | — |
| Layout editor: panes, widths, buttons, reset, import, export | ✓ | ✓ | ? | ✓ | ? | ? |
| Device settings, identity settings, server settings | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Navigation pane beside settings from 840 | — | ✓ | ✓ | ✓ | ✓ | ✓ |
| 720 column on wide windows | — | ✓ | ✓ | ✓ | ✓ | ✓ |
| Sheets on phones, popovers and dialogs elsewhere | — | ✓ | ✓ | ✓ | ✓ | ✓ |
| About Slint, on Windows and Linux | — | — | — | — | ? | ? |
| App icon | — | ✓ | ✓ | ✓ | ? | ? |
| Screen reader labels and keyboard use | — | ? | ? | ✓ | ✓ | ✓ |

## Left out on purpose

Missing in the Flutter client too, and not part of the rewrite: push-to-talk, camera effects on Windows and Linux,
a window's sound on macOS and Linux, microphone volume, a hardware codec for shares, threads. See
[Roadmap](roadmap.md#not-implemented-yet).

## Differences

- What is written and not sent is kept for each channel while the app runs. The Flutter client took it along to the next
  channel.
- A sound or a video goes on when it is scrolled out of sight on Windows and Linux, until another channel is opened.
- Linux has no volume in the video player. The system's mixer has one for the app.
- A member's card is a dialog everywhere. The Flutter client showed it beside the member's row on a computer.
- After a report is acted on, a question offers to close it. The Flutter client had a button in a message at the foot of
  the window.
- A member's menu in a call is a dialog everywhere, too.
- The camera that a call sends and the one that is tried in the camera's dialog are one: choosing another there shows
  the call that one too, once the dialog is confirmed.
- A share's picture stops for a moment when a computer has to take more pictures a second for a better quality.
- The button to share says so when as many people share as the server allows.
- The layout editor is a page of its own over the whole window, with its buttons in a bar above. A computer's layouts are
  drawn smaller in it where they would not fit.
- Closing the layout editor asks before it throws away what was changed, whichever way it is closed.
- Linux names a call and its time in the tray item's title, as many desktops show no text beside an icon.
- Windows and Linux have "About Raindrop" at the end of the settings, which Slint asks for.
- A picture of any kind that the system can read becomes a profile picture, those of an iPhone's camera included.

## Not verified

The reasons for a `?` above, for as long as there are any:

| What | What it takes |
|---|---|
| Conversations: older pages, messages that did not get there, changed identity keys | The three UIs draw them, but no walk brings them about yet. Their logic is tested in the core |
| Dragging a channel, dropping a file, the dialogs for files of the Mac, Windows and Linux | A person, or a system that lets a test move the pointer |
| Videos on the Mac, and sending one from Apple and Android | A person who tries it |
| The copy in iCloud Keychain and in Block Store | A person's own account on two phones. An iPhone's simulator keeps and deletes the copy, and Android's emulator keeps none, as Google encrypts it only for somebody who is signed in |
| Finding the person's devices on the network | Two devices on one Wi-Fi, as neither an emulator nor the machines that build this pass such packets on. A Mac asks first. The code for Windows, Linux and Android found an iPhone's simulator from a Mac |
| The mark on a server that is not open | A second server with something unread |
| Notifications on the Mac, Windows and Linux | A person who allows them and opens one. On a Mac the system asks first |
| Pushes | A server with a push gateway. On an iPhone also a paid Apple team, on Android a Firebase project. What opens a push on an iPhone has tests of its own |
| How calls sound: microphones, speakers, the earpiece, Bluetooth, echo cancellation, a microphone that fails | A person who listens. The tests send a tone, and see that it arrives and from whom |
| Cameras, screens and windows of the Mac, Windows and Linux, and a window's sound on Windows 11 | Real ones, and the person's leave for them. The tests paint the pictures. On Linux with Wayland the system shows its own list |
| The camera of an iPhone, sharing its screen, and the camera going off in the background | An iPhone, as its simulator has neither a camera nor broadcasts |
| Leaving the call when the app is quit, but for Android | Another person in the call who sees it |
| The call at a Mac's notch, and as a Live Activity on macOS 27.3 | A Mac with a notch. For the Live Activity also an app signed by a team. Without either, the menu bar shows the call, which was seen |
| What a hidden Mac app is allowed to do | A person who leaves it closed for an hour, and is still shown online |
| The tray, closing to it, and one Raindrop at a time, on Windows and Linux | A person there. The machines that build this have neither a taskbar nor a tray |
| Themes, the layout editor, the icon and About on Windows and Linux | They were seen on a Mac, which draws the same UI, and wait for the pictures from there |
| The layout editor on an iPad | A person who tries it. It is the Mac's own |
| VoiceOver on a Mac and an iPhone | A person who listens. Every button has a name, which the Mac's and the iPhone's tests do not read back |
