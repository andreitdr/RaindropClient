# Attachments

Members add files of any type to messages, and the chat previews the kinds it knows (images, video,
audio). Files are **end-to-end encrypted** like the messages carrying them. The server stores
ciphertext, and the rules it enforces (size, allowed and blocked extensions) are the owner's
`raindrop.json` — see the server's [Attachments doc](../../RaindropServer/docs/attachments.md).

## Where the code is

| Piece | File | Role |
|---|---|---|
| `AttachmentCipher` / `RustAttachmentCipher` | `core/crypto/attachment_cipher.dart` | Encrypts and decrypts files in the Rust core's `raindrop/attachment/v1` format, through the bridge (`bridge/api/attachment.dart`). Paths cross the bridge, not bytes. `attachmentCiphertextLength` is the same length formula in Dart |
| `AttachmentsApi`, `AttachmentPolicy` | `core/network/attachments_api.dart` | `raindrop.v1.AttachmentService`: policy, create, `upload` (a client stream: a header, then frames of at most the server's `frame_bytes`, 256 KiB), status, complete, cancel, and `download` (a server stream from an offset, appended into a file to resume). `AttachmentPolicy.refusalFor` applies the server's rules before anything is sent. Also `extensionOf`, `formatBytes` |
| `AttachmentDescriptor`, `ThumbnailDescriptor` | `core/crypto/message_payload.dart` | What a `files` message says about each file, inside the encryption |
| `checkFileContent`, `FileFormat` | `core/media/file_signature.dart` | What a file really is from its first bytes, and whether that is what its extension says (see [Content check](#content-check)) |
| `AttachmentCache` | `core/storage/attachment_cache.dart` | Where ciphertext, plaintext and uploads live on disk, and `safeFileName` |
| `attachmentPolicyProvider`, `AttachmentTransfers` | `features/chat/controllers/attachment_transfers.dart` | The server's rules (null when it takes no files), plus uploading and opening files on one server |
| `ChatAttachment` | `features/chat/models/message.dart` | A file in a message, outgoing (path plus progress) or received (descriptor plus server record) |
| Previews, `FileCard` | `features/chat/widgets/attachments/` | `AttachmentPreviewRegistry`, image, video and audio previews, the file card, upload progress, composer chips |

## Sending

1. **Pick or drop.** The composer's paperclip (`FilePicker.pickFiles`) or, on desktop, dropping onto
   the chat (`desktop_drop`) queues files. Each is checked with `AttachmentPolicy.refusalFor` first:
   blocked or unlisted extension, no extension, too large (per-extension limits included), and at most
   `maximumFilesPerMessage` per message. A refused file never gets further, and a snackbar says why
   ("`.exe` files aren't allowed on this server"), and so is a file whose content is not what its
   extension says ("movie.mp4: This .mp4 file is actually a Windows program."; see
   [Content check](#content-check)). On a phone, a picked file with no path (a content
   URI) is copied into the temporary folder first.
2. **When the button shows.** The server offers `attachments.v1` and has attachments enabled, the
   channel grants `attach_files` and `send_messages` (`Channel.canAttachFiles`), and this device
   encrypts in this server (`channelGroupsProvider`). A file's key travels inside the encrypted
   message, so there is no sending a file without end-to-end encryption.
3. **Upload** (`AttachmentTransfers.upload`, per file): encrypt into `raindrop-upload/` under a fresh
   key; `CreateUpload` with the extension and ciphertext length; then **one `Upload` stream** of the
   encrypted file from the server's `received_size` (`File.openRead(offset)`), split into frames of the
   server's `frame_bytes`, with progress counted as frames go out. A stream that breaks keeps what the
   server committed: after a dropped connection, `upload_offset_mismatch` or a `rate_limited` refusal
   (which first waits the server's `retryAfter`, at most 30 s), ask `GetUploadStatus` and stream the
   rest from there (three tries in all). Then `CompleteUpload` with the ciphertext's SHA-256.
4. **Thumbnail.** For an image (up to 64 MB, decoded with `image` in an isolate) or a video (a frame
   grabbed headless by `grabVideoStill`, `core/media/`: on iOS, macOS and Windows
   `fc_native_video_thumbnail` takes it two seconds in, falling back to the first frame, because
   Windows' shell thumbnail cannot seek; on Android and Linux media_kit's `grabStill`), a JPEG of at most 320 px, uploaded as its own
   `thumbnail` attachment. The descriptor also records the pixel size (so the timeline reserves the
   space) and, for video, the duration. A preview that fails is skipped; the file still goes.
5. **The message.** `MessagePayload.files(caption, descriptors)` is attested under **v2**
   (`signMessageAttestationV2`, which also signs each file's id and ciphertext hash, thumbnails after
   their files), encrypted in the channel's group, and posted to `send-encrypted` with `attachmentIds`
   in `attestedFiles` order.

Sending stays optimistic. The pending message shows an `UploadingCard` with progress for each file
(redrawn once per percent). A failure leaves it `failed` **with the descriptors already uploaded**, so
Retry does not upload them again, and Discard cancels them on the server. The composer is not locked
while files upload. The sender's own files are remembered by path (`rememberSent`), so the sent message
shows them without downloading them.

## Receiving

`ChatController._decode` reads a `files` payload into `ChatAttachment`s, each pairing the descriptor
with the server's `MessageAttachmentRef` for the same id:

- **Unavailable**: the payload names a file the server does not list for this message. It is never
  fetched, because a message may only point at files it really carries.
- **Extension mismatch**: the extension the sender declared to the server differs from the one in the
  name inside the message, which means a client lied to get past the server's type rules. The file is
  never previewed; its card carries a warning.
- **Content mismatch**: the decrypted file's first bytes are not what its extension says. It is
  never previewed or played (see [Content check](#content-check)).
- A payload type this build does not know shows "This message needs a newer version of Raindrop"
  instead of the lock of an undecryptable message.

### Previews

`MessageAttachments` shows each file as a preview **only when** `AttachmentPreviewRegistry` has a
builder for its extension, the server's owner lists the extension in `preview.extensions`, and it is
neither unavailable nor mismatched. Anything else is a `FileCard` (icon, name, size, Save).

| Kind | Extensions (built in) | Behaviour |
|---|---|---|
| Image | png, jpg, jpeg, gif, webp, bmp | Loads by itself when at most `preview.autoLoadMaximumMegabytes`, otherwise shows the thumbnail with a "tap to load" size. Tap to view full screen (`InteractiveViewer`) |
| Video | mp4, webm, mov, mkv, m4v | Thumbnail, play button, duration and size. Never plays by itself; the first tap fetches, decrypts and plays inline (`MediaPlayback.view()`: media_kit's `Video` with its controls, or, through the system player, the picture with tap-to-pause and a seek bar) |
| Audio | mp3, m4a, ogg, oga, wav, flac, opus, aac | A compact player: play/pause, seek bar, position |

`AttachmentPreviewRegistry.register(extensions, builder)` is the **client-side seam** for plugins,
such as a PDF page or a code snippet. The owner's `preview.extensions` still decides whether it is used.

### Opening and saving

`AttachmentTransfers.open` downloads the ciphertext into the cache (a `Download` stream from the size of
any partial copy, appended to it), then decrypts it into the temporary plaintext folder. `decryptFile` refuses a ciphertext whose
hash is not the one in the message, and one that fails its tags, and then the cached copy is thrown
away. Each file is fetched and decrypted once per run. Thumbnails are decrypted in memory
(`decryptBytes`).

**Save** asks where first on desktop (`file_selector`'s `getSaveLocation`), then copies the decrypted
file there. On phones, `FilePicker.saveFile` takes the bytes. The app never opens or runs a received
file itself.

## Content check

A file's extension is only the sender's claim, and the server cannot check it: it never sees a
file's plaintext. So a `.mp4` could hold a Windows program, an HLS playlist that makes a player
fetch URLs, or anything else crafted for a different decoder than the one its name picks. This device
is the only place the claim can be checked, and `core/media/file_signature.dart` does it from the
first 4 KiB (`fileSignatureBytes`):

- `sniffFileFormat` names the format from its magic number: images (PNG, JPEG, GIF, WebP, BMP), ISO
  media (MP4, MOV, M4A, `ftyp` or an older QuickTime atom), Matroska/WebM, Ogg, WAV, AVI, FLAC,
  MP3 (ID3 or a frame sync), AAC (ADTS, ADIF), PDF, RTF, ZIP (and Office/OpenDocument/JAR/APK),
  OLE (old Office, MSI), 7z, RAR, gzip, xz, bzip2, Zstandard, and programs: a Windows PE (`MZ` **and**
  `PE\0\0` where the header points, so text starting "MZ" is not one), ELF, Mach-O and Java class.
- `expectedFormats` maps each extension it can check to the formats it may hold. A file with one of
  these extensions **must** be one of them; empty or unrecognised content does not pass. Any other
  extension (`.txt`, `.csv`, none) passes unless the content is a program.
- `FileContentCheck.matches` is the answer and `problem` says why not, in words.
- `FileContentCheck.disguisedProgram`: it does not match **and** it is a program (a `.mp4`, `.txt` or
  extensionless file that is a PE, ELF, Mach-O or Java class). There is no honest reason to name a
  program after something else, so this one is blocked outright, with no way to override it.

Where it is applied:

| When | Where | On a mismatch |
|---|---|---|
| Queueing a file | `ChatView._addFiles` | Not queued; a snackbar says what it really is |
| Uploading | `AttachmentTransfers.upload` | `AttachmentRefused`, nothing encrypted or sent (a client that skips the composer still cannot send it) |
| Opening a received file | `AttachmentTransfers.open`, after decrypting, against the name in the message | `AttachmentContentMismatch`: previews show "…It was not opened." and never hand it to the image decoder or the player |
| Saving | `FileCard._fetch` | A disguised program cannot be saved: `open` refuses it even with `allowMismatch`, its decrypted copy is deleted from the temporary folder at once, and the card drops its Save button and says "Blocked". Any other mismatch asks first ("This file is not what it says", **Save anyway**), naming what it really is; only then `open(allowMismatch: true)` |
| Thumbnails | `AttachmentTransfers.thumbnail` | Anything but a JPEG is refused before `Image.memory` |

The result is cached with the decrypted file, so each file is checked once per run.

## On disk (`AttachmentCache`)

| What | Where | Lifetime |
|---|---|---|
| Ciphertext | `<app cache>/raindrop-attachments/<server>/<attachment id>` | Kept, least recently used first out beyond 512 MB. Useless without the key, which lives only in the encrypted message cache |
| Plaintext | `<temp>/raindrop-open/<random>/<safe name>` | Only when a file is opened. Emptied at startup and on exit (`AppLifecycleListener` in `main.dart`) |
| Outgoing ciphertext | `<temp>/raindrop-upload/` | Deleted once sent; emptied at startup |

`safeFileName` keeps only the last component of a sender's file name and drops control and reserved
characters, `.`/`..` and absurd lengths. The name inside a message is never trusted as a path.

## Reports

Reporting a message with files sends `attachments: attestedFiles` with the v2 attestation.
`ChatMessage.payloadType` remembers which payload type was signed. The server checks the signature and
that those are the files stored with the message.

Where the server has `moderation.report_files.v1`, the report also reveals the keys of the files and their
thumbnails (`revealedFilesOf`), and the dialog says so. `reportAttachments`
([`report_files.dart`](../lib/features/members/models/report_files.dart)) turns a report's files into
`ChatAttachment`s with a `reportId`, which `AttachmentTransfers` passes to `Download`, so they are previewed
and checked like any received file. See [Members & presence](members-presence.md#reported-messages).

## Platform notes

- **macOS**: `com.apple.security.files.user-selected.read-write` is in both entitlement files, for
  picking, dropping and saving.
- **Playback** goes through `MediaPlayback` (`core/media/`), the only code that imports a player.
  **iOS, macOS and Windows play through the system's own player**, `video_player`
  (`playsMediaThroughSystemPlayer`): AVFoundation on Apple, and Media Foundation on Windows through
  `video_player_win`, which registers itself as `video_player`'s Windows implementation, on x64 and
  ARM64 alike. `SystemPlayback` (`system_playback.dart`) is that implementation, with tap-to-pause
  and a seek bar. The macOS and iOS apps therefore bundle no libmpv or ffmpeg frameworks. **Android
  and Linux use media_kit**: `initializeMedia()` in `main.dart` starts it, and libmpv comes from
  `media_kit_libs_android_video` and `media_kit_libs_linux` (Linux uses the system's libmpv). No
  `media_kit_libs_*` package exists for Apple or Windows:
  `media_kit_libs_windows_video` ships only x64 libmpv and ANGLE, which an ARM64 build cannot link, so
  it is not a dependency at all and `media_kit_video` builds its empty Windows stub there. `media_kit_video`
  is a patched copy (`native/media_kit_video`, without its CocoaPods-only iOS and macOS plugins),
  and so is `native/fc_native_video_thumbnail` (without its Android and Linux plugins, and working
  down to iOS 15 / macOS 12); both are `dependency_overrides` with a `PATCHED.md`. The
  umbrella `media_kit_libs_video` must not come back, since it pulls the Windows libraries in.
- Pasting an image from the clipboard is not supported yet; pick or drop it.

## Tests

- `test/core/crypto/message_payload_test.dart`: `files` payloads round-trip; a descriptor this build
  cannot read is dropped; the v2 attestation bytes match the server's golden vector.
- `test/core/network/attachments_api_test.dart`: policy refusals, the allow-list, `extensionOf`, the
  length formula, `formatBytes`, `safeFileName`.
- `test/core/media/file_signature_test.dart`: each signature, a `.mp4` that is a program or a
  playlist, which mismatches are disguised programs, text beginning "MZ", extensions with no signature, reading from disk.
- `test/features/members/report_files_test.dart`: the files of a report: what reporting reveals, and what an
  administrator sees and fetches.
- `test/core/crypto/attachment_cipher_test.dart` (real Rust library): a file round-trips through the
  bridge; a substituted or tampered file is refused and leaves nothing behind.
- `test/integration/e2ee_attachments_test.dart` (live server): uploads a file holding a known secret
  in two streams, the second resuming where the server says the first got to; checks the server's refusals (blocked type, too large, impossible size, early download,
  resending); has a second member decrypt it byte for byte and resume a download; runs a v2 report (and
  a forged one); confirms deleting the message takes the file; then has an administrator open a reported
  file after its message is deleted, which needs a fresh database (the first account owns the server). Grep the server's database **and
  attachments folder** for the secret afterwards: it must appear in neither.
