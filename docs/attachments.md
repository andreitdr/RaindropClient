# Attachments

Members add files of any type to messages, and the chat previews the kinds it knows (images, video, audio).
This page covers how the client sends a file, receives and previews one, checks what it really is, and where it
keeps it on disk.

Files are end-to-end encrypted like the messages carrying them. The server stores ciphertext and enforces the
rules in its owner's `raindrop.json`: size, and which extensions are allowed or blocked. See the server's
[Attachments](../../RaindropServer/docs/attachments.md).

## Contents

- [Where the code is](#where-the-code-is)
- [Sending](#sending)
  - [When the button shows](#when-the-button-shows)
  - [Picking and dropping](#picking-and-dropping)
  - [Upload](#upload)
  - [Thumbnail](#thumbnail)
  - [The message](#the-message)
  - [While it is being sent](#while-it-is-being-sent)
- [Receiving](#receiving)
  - [Previews](#previews)
  - [Opening and saving](#opening-and-saving)
- [Content check](#content-check)
  - [How it decides](#how-it-decides)
  - [Where it is applied](#where-it-is-applied)
- [On disk (`AttachmentCache`)](#on-disk-attachmentcache)
- [Reports](#reports)
- [Platform notes](#platform-notes)
  - [Playback](#playback)
  - [Patched packages](#patched-packages)
- [Tests](#tests)

## Where the code is

| Piece | File | Role |
|---|---|---|
| `AttachmentCipher`, `RustAttachmentCipher` | `core/crypto/attachment_cipher.dart` | Encrypts and decrypts files in the Rust core |
| `AttachmentsApi`, `AttachmentPolicy` | `core/network/attachments_api.dart` | The calls of `raindrop.v1.AttachmentService`, and the server's rules. Also `extensionOf`, `formatBytes` |
| `AttachmentDescriptor`, `ThumbnailDescriptor` | `core/crypto/message_payload.dart` | What a `files` message says about each file, inside the encryption |
| `checkFileContent`, `FileFormat` | `core/media/file_signature.dart` | What a file really is from its first bytes (see [Content check](#content-check)) |
| `AttachmentCache` | `core/storage/attachment_cache.dart` | Where ciphertext, plaintext and uploads live on disk, and `safeFileName` |
| `attachmentPolicyProvider`, `AttachmentTransfers` | `features/chat/controllers/attachment_transfers.dart` | The server's rules (null when it takes no files), and uploading and opening files on one server |
| `ChatAttachment` | `features/chat/models/message.dart` | A file in a message: outgoing (path and progress) or received (descriptor and server record) |
| Previews, `FileCard` | `features/chat/widgets/attachments/` | `AttachmentPreviewRegistry`, the image, video and audio previews, the file card, upload progress, composer chips |

`AttachmentCipher` uses the core's `raindrop/attachment/v1` format through the bridge
(`bridge/api/attachment.dart`). Paths cross the bridge, not bytes. `attachmentCiphertextLength` is the same
length formula in Dart.

`AttachmentsApi` has policy, create, `upload`, status, complete, cancel and `download`. `upload` is a client
stream: a header, then frames of at most the server's `frame_bytes` (256 KiB). `download` is a server stream
from an offset, appended to a file so that it can resume.

## Sending

### When the button shows

The composer's paperclip needs all of these:

- the server offers `attachments.v1` and has attachments enabled;
- the channel grants `attach_files` (`Channel.canAttachFiles`) and `send_messages`;
- this device encrypts in this server (`channelGroupsProvider`). A file's key travels inside the encrypted
  message, so a file cannot be sent without end-to-end encryption.

### Picking and dropping

The paperclip (`FilePicker.pickFiles`) or, on desktop, dropping onto the chat (`desktop_drop`) queues files. On
a phone, a picked file with no path (a content URI) is copied into the temporary folder first.

Each file is checked before it is queued, and a refused one gets no further. A snackbar says why:

- `AttachmentPolicy.refusalFor` applies the server's rules: a blocked or unlisted extension, no extension, too
  large (per-extension limits included), and at most `maximumFilesPerMessage` per message. For example, ".exe
  files aren't allowed on this server."
- The [content check](#content-check) refuses a file that is not what its extension says: "movie.mp4: This .mp4
  file is actually a Windows program."

### Upload

`AttachmentTransfers.upload` handles one file:

1. Encrypt it into `raindrop-upload/` under a fresh key.
2. Call `CreateUpload` with the extension and ciphertext length.
3. Send the encrypted file in one `Upload` stream from the server's `received_size` (`File.openRead(offset)`),
   split into frames of the server's `frame_bytes`. Progress is counted as frames go out: the file is 95% of it
   and the thumbnail the last 5%.
4. Call `CompleteUpload` with the ciphertext's SHA-256.

When a stream breaks, the server keeps what it had committed. After a dropped connection,
`upload_offset_mismatch` or a `rate_limited` refusal, the client asks `GetUploadStatus` and streams the rest from
there. It retries up to three times in a row, and a stream that goes through resets the count. It waits 1, 2 and
then 3 seconds, or the server's `retryAfter` (at most 30 s) after `rate_limited`.

### Thumbnail

An image or a video gets a JPEG preview of at most 320 px, uploaded as its own `thumbnail` attachment.

- An image of up to 64 MB is decoded with `image` in an isolate.
- A video gives a frame without being shown anywhere (`grabVideoStill`, `core/media/`). On iOS, macOS and
  Windows `fc_native_video_thumbnail` takes it two seconds in and falls back to the first frame. Windows' shell
  thumbnail cannot seek, so there it is whatever frame Windows picks. On Android and Linux it is media_kit's
  `grabStill`.

The descriptor also records the pixel size, so that the timeline reserves the space, and for a video the
duration where the player gave one. A preview that fails, or is larger than the policy's `maximumThumbnailBytes`
(512 KiB by default), is skipped, and the file still goes.

### The message

`MessagePayload.files(caption, descriptors)` is attested under **v2** (`signMessageAttestationV2`). That version
also signs each file's id and ciphertext hash, thumbnails after their files. The payload is encrypted in the
channel's group and sent with `SendEncryptedMessage`, with `attachmentIds` in `attestedFiles` order.

### While it is being sent

Sending is [optimistic](messages-chat.md#sending-is-optimistic). The pending message shows an `UploadingCard`
with progress for each file, redrawn once per percent, and the composer is not locked while files upload. A
failure leaves the message `failed` but keeps the descriptors already uploaded, so Retry does not upload them
again and Discard cancels them on the server. The sender's own files are remembered by path (`rememberSent`), so
the sent message shows them without downloading them.

## Receiving

`ChatController._decode` reads a `files` payload into `ChatAttachment`s, pairing each descriptor with the
server's `MessageAttachmentRef` for the same id. Three things can be wrong with a file:

- **Unavailable**: the payload names a file the server does not list for this message. It is never fetched,
  because a message may only point at files it really carries.
- **Extension mismatch**: the extension the sender declared to the server differs from the one in the name
  inside the message, so a client lied to get past the server's type rules. The file is never previewed, and its
  card carries a warning.
- **Content mismatch**: the decrypted file's first bytes are not what its extension says. It is never previewed
  or played (see [Content check](#content-check)).

A payload type this build does not know shows "This message needs a newer version of Raindrop", not the lock of
an undecryptable message.

### Previews

`MessageAttachments` shows a file as a preview only when `AttachmentPreviewRegistry` has a builder for its
extension, the server's owner lists the extension in `preview.extensions`, and the file is neither unavailable
nor mismatched. Anything else is a `FileCard` (icon, name, size, Save).

| Kind | Built-in extensions | Behaviour |
|---|---|---|
| Image | png, jpg, jpeg, gif, webp, bmp | Loads by itself up to `preview.autoLoadMaximumMegabytes`. Above that it shows the thumbnail and the size, and loads on a tap. A tap on the image opens it full screen (`InteractiveViewer`) |
| Video | mp4, webm, mov, mkv, m4v | Thumbnail, play button, duration and size. Never plays by itself: the first tap fetches, decrypts and plays it inline (`MediaPlayback.view()`) |
| Audio | mp3, m4a, ogg, oga, wav, flac, opus, aac | A compact player: play and pause, seek bar, position |

`AttachmentPreviewRegistry.register(extensions, builder)` is the client's extension point for plugins, such as a
PDF page or a code snippet. The owner's `preview.extensions` still decides whether it is used.

### Opening and saving

`AttachmentTransfers.open` downloads the ciphertext into the cache, with a `Download` stream that starts at the
size of any partial copy and is appended to it. It then decrypts the file into the temporary plaintext folder.
`decryptFile` refuses a ciphertext whose hash is not the one in the message, and one that fails its tags, and
the cached copy is then thrown away. Each file is fetched and decrypted once per run. Thumbnails are decrypted
in memory (`decryptBytes`).

**Save** asks where first on desktop (`file_selector`'s `getSaveLocation`), then copies the decrypted file
there. On phones `FilePicker.saveFile` takes the bytes. The app never opens or runs a received file itself.

## Content check

A file's extension is only the sender's claim. The server cannot check it, because it never sees a file's
plaintext. A `.mp4` could hold a Windows program, an HLS playlist that makes a player fetch URLs, or anything
else crafted for a different decoder than the one its name picks. This device is the only place the claim can be
checked. `core/media/file_signature.dart` does it from the first 4 KiB (`fileSignatureBytes`).

### How it decides

`sniffFileFormat` names the format from its magic number:

- images: PNG, JPEG, GIF, WebP, BMP;
- ISO media: MP4, MOV, M4A, by `ftyp` or an older QuickTime atom;
- other media: Matroska/WebM, Ogg, WAV, AVI, FLAC, MP3 (ID3 or a frame sync), AAC (ADTS, ADIF);
- documents and archives: PDF, RTF, ZIP (and so Office, OpenDocument, JAR and APK), OLE (old Office, MSI), 7z,
  RAR, gzip, xz, bzip2, Zstandard;
- programs: Windows PE, ELF, Mach-O and Java class. A PE has `MZ` and also `PE\0\0` where the header points, so
  text starting with "MZ" is not one.

`expectedFormats` maps each extension it can check to the formats it may hold. A file with one of these
extensions must be one of them, so empty or unrecognised content does not pass. The map covers the previewed
types and others such as 3gp, avi, PDF, RTF, Office and OpenDocument, epub, msi, archives and programs. Any
other extension (`.txt`, `.csv`, none) passes unless the content is a program.

The result is a `FileContentCheck`:

- `matches` is the answer, and `problem` says why not, in words.
- `disguisedProgram` means it does not match and it is a program: a `.mp4`, `.txt` or extensionless file that is
  a PE, ELF, Mach-O or Java class. There is no honest reason to name a program after something else, so this one
  is blocked with no way to override it.

### Where it is applied

| When | Where | On a mismatch |
|---|---|---|
| Queueing a file | `ChatView._addFiles` | Not queued; a snackbar says what it really is |
| Uploading | `AttachmentTransfers.upload` | `AttachmentRefused`, with nothing encrypted or sent, so skipping the composer does not help |
| Opening a received file | `AttachmentTransfers.open`, after decrypting, against the name in the message | `AttachmentContentMismatch`. Previews show "…It was not opened." and never hand it to the image decoder or the player |
| Saving | `FileCard._fetch` | A disguised program cannot be saved; anything else asks first |
| Thumbnails | `AttachmentTransfers.thumbnail` | Anything but a JPEG is refused before `Image.memory` |

When saving, `open` refuses a disguised program even with `allowMismatch`. Its decrypted copy is deleted from the
temporary folder at once, and the card drops its Save button and says "Blocked". For any other mismatch the card
asks first ("This file is not what it says", **Save anyway**) and names what the file really is. Only then does
it call `open(allowMismatch: true)`.

The result is cached with the decrypted file, so each file is checked once per run.

## On disk (`AttachmentCache`)

| What | Where | Lifetime |
|---|---|---|
| Ciphertext | `<app cache>/raindrop-attachments/<server>/<attachment id>` | Kept, least recently used first out beyond 512 MB. Useless without the key, which lives only in the encrypted message cache |
| Plaintext | `<temp>/raindrop-open/<random>/<safe name>` | Written only when a file is opened. Emptied at startup and on exit (`AppLifecycleListener` in `main.dart`) |
| Outgoing ciphertext | `<temp>/raindrop-upload/` | Deleted once sent; emptied at startup |

`safeFileName` keeps only the last component of a sender's file name, drops control and reserved characters and
`.`/`..`, and cuts the rest to 120 characters. The name inside a message is never trusted as a path.

## Reports

Reporting a message with files sends `attachments: attestedFiles` with the v2 attestation.
`ChatMessage.payloadType` remembers which payload type was signed. The server checks the signature, and that
those are the files stored with the message.

Where the server has `moderation.report_files.v1`, the report also reveals the keys of the files and their
thumbnails (`revealedFilesOf`), and the dialog says so. `reportAttachments`
([`report_files.dart`](../lib/features/members/models/report_files.dart)) turns a report's files into
`ChatAttachment`s with a `reportId`, which `AttachmentTransfers` passes to `Download`. They are then previewed
and checked like any received file. See
[Reported messages](members-presence.md#the-files-of-a-reported-message).

## Platform notes

On macOS, `com.apple.security.files.user-selected.read-write` is in both entitlement files, for picking,
dropping and saving. Pasting an image from the clipboard is not supported yet, so pick or drop it.

### Playback

Playback goes through `MediaPlayback` (`core/media/`), the only code that imports a player.

| Platform | Player | Controls |
|---|---|---|
| iOS, macOS | `video_player`, over AVFoundation | The picture, tap to pause, a seek bar |
| Windows (x64 and ARM64) | `video_player`, over Media Foundation, through `video_player_win`, which registers itself as its Windows implementation | The same |
| Android, Linux | media_kit, over libmpv | media_kit's `Video` with its own controls |

`playsMediaThroughSystemPlayer` picks between them, and `SystemPlayback` (`system_playback.dart`) is the side
that uses the system's own player. The macOS and iOS apps therefore bundle no libmpv or ffmpeg frameworks.

On Android and Linux, `initializeMedia()` in `main.dart` starts media_kit. libmpv comes from
`media_kit_libs_android_video` and `media_kit_libs_linux` (Linux uses the system's libmpv).

No `media_kit_libs_*` package is a dependency for Apple or Windows. `media_kit_libs_windows_video` ships only
x64 libmpv and ANGLE, which an ARM64 build cannot link, so without it `media_kit_video` builds its empty Windows
stub there. The umbrella `media_kit_libs_video` must not come back, since it pulls the Windows libraries in.

### Patched packages

Two packages are patched copies, set as `dependency_overrides` and each with a `PATCHED.md`:

- `native/media_kit_video`, without its CocoaPods-only iOS and macOS plugins;
- `native/fc_native_video_thumbnail`, without its Android and Linux plugins, and working down to iOS 15 and
  macOS 12.

## Tests

- `test/core/crypto/message_payload_test.dart`: `files` payloads round-trip; a descriptor this build cannot read
  is dropped; the v2 attestation bytes match the server's golden vector.
- `test/core/network/attachments_api_test.dart`: policy refusals, the allow-list, `extensionOf`, the length
  formula, `formatBytes`, `safeFileName`.
- `test/core/media/file_signature_test.dart`: each signature, a `.mp4` that is a program or a playlist, which
  mismatches are disguised programs, text beginning "MZ", extensions with no signature, reading from disk.
- `test/features/members/report_files_test.dart`: what reporting a message with files reveals, and what an
  administrator sees and fetches.
- `test/core/crypto/attachment_cipher_test.dart` (the real Rust library): a file round-trips through the bridge;
  a substituted or tampered file is refused and leaves nothing behind.

`test/integration/e2ee_attachments_test.dart` runs against a live server:

1. It uploads a file holding a known secret in two streams, the second resuming where the server says the first
   got to.
2. It checks the server's refusals: blocked type, too large, impossible size, early download, resending.
3. A second member decrypts the file byte for byte and resumes a download.
4. It makes a v2 report, and a forged one.
5. It confirms that deleting the message takes the file.
6. An administrator opens a reported file after its message is deleted. This needs a fresh database, because the
   first account owns the server.

Search the server's database and attachments folder for the secret afterwards. It must appear in neither.
