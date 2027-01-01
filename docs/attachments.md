# Attachments

Files in messages. Each is encrypted here under a key of its own, which travels inside the message. The server stores what
it cannot read, and enforces its owner's rules: size, and which types ([server](../../RaindropServer/docs/attachments.md)).

The code is in [`core/files`](../crates/raindrop_core/src/files):

| File | What it does |
|---|---|
| `transfers.rs` | Sends files, and gets them |
| `content.rs` | What a file really is, from its first bytes |
| `policy.rs` | The server's rules, said before anything is sent |
| `cache.rs` | Files on this device |
| `preview.rs` | The small picture that goes along |

How they show, in a conversation or with a report, is [`shelf.rs`](../crates/raindrop_app/src/shelf.rs).

## Sending

Files can be added when the server takes them, the channel allows it, and this device can encrypt there, as the key
travels in the encrypted message. They are picked, or dropped on the conversation on a computer. Each is checked before it
is added, and a refusal says why: "`.exe` files aren't allowed on this server", or that it is
[not what it says](#what-a-file-really-is).

1. The file is encrypted into the app's cache.
2. It is sent in one stream of frames, from where the server says it has got to.
3. The server gets its hash.

When a stream breaks, it goes on from what the server has, up to three times in a row, after as long as the server asks
for. The composer is free meanwhile. A message that fails keeps the files that arrived, so *Retry* does not send them
again.

**A picture or a video** has a small picture with it, 320 pixels at most, so nobody has to fetch the file to see what it
is. A video's comes from the system: AVFoundation, Android's retriever, Media Foundation, or libmpv on Linux. Without one
the file still goes.

## Receiving

A file is shown in the message when the server's owner lists its type and the app knows it. Everything else is a card with
its name and size, to save.

| Kind | How |
|---|---|
| Pictures | Fetched by themselves up to the size the server sets, and a press shows them large |
| Videos | A picture with a button. Nothing plays by itself |
| Sounds | A small player |

- **A file that the message names and the server does not** is never fetched.
- **A file whose type the sender gave the server differently** is never shown, only saved, with a warning.
- **Whatever was changed on the way** does not pass its hash, and is thrown away.

The app never opens a received file with another program.

## What a file really is

The name's ending is only the sender's word, and the server never sees what is inside. A `.mp4` could be a program, or
something made for another decoder than the one its name picks. So a file has to be what its name says, by its first 4 KB:
before it is sent, shown, played or saved.

- **Types it can check**, which are all that it shows and many others, have to be one of the formats that go by that name.
- **Other names** pass, unless what is inside is a program.
- **A program that calls itself something else** is blocked, with no way around it. There is no honest reason for that.
- **Any other mismatch** is not shown, and is saved only after a question that says what it really is.

## On this device

| What | Where | How long |
|---|---|---|
| Files as they came, encrypted | The app's cache | Up to 512 MB, the ones unused for longest go first |
| Files that were opened | `cache/opened` | Until the app starts again |
| Files on their way out, encrypted | The app's cache | Until they are sent |

A name inside a message is never trusted as a path: only its last part is taken, without characters that a system reserves,
and 120 at most.

## Playing

| System | Player |
|---|---|
| macOS, iOS | AVFoundation |
| Android | Media3 |
| Windows | The system's `MediaPlayer` ([`windows.rs`](../crates/raindrop_system/src/player/windows.rs)) |
| Linux | libmpv, loaded when it is first needed ([`mpv.rs`](../crates/raindrop_system/src/player/mpv.rs)). A Mac with mpv from Homebrew plays through it in the desktop app too, so this can be tried there |

On Windows and Linux the player hands over one picture after another, which Slint draws. libmpv is told to read nothing but
the file itself, as it comes from somebody else.
