# Messages & chat

Feature folder: [`lib/features/chat/`](../lib/features/chat/). Server-side reference:
[Messages](../../RaindropServer/docs/messages.md).

Text channels are real: `ChannelsApi` fetches the channel list (see [Channels](channels.md)) and
`TextMessagesApi` wraps `raindrop.v1.TextChannelService` (`SendEncryptedMessage`, `SendMessage`,
`GetHistory`, `DeleteMessage`, `ReportMessage`, `SendMessageUpdate`, `DeleteMessageUpdate`,
`ListMessageUpdates`; see
[Network layer](network-layer.md)).
[`ChatController`](../lib/features/chat/controllers/chat_controller.dart) owns one channel's timeline,
keyed by a `(serverId, channelId)` pair — the same client can be signed into several servers at once,
and channel ids are only unique within one server.

`chatProvider` is `AsyncNotifierProvider.autoDispose.family<ChatController, ChatTimeline, ChatScope>`.
`autoDispose` matters here: the event subscription and any fallback poll (below) live as long as the
provider, so leaving a channel actually stops listening to it rather than leaking a timer.

## End-to-end encryption

Messages are end-to-end encrypted (server side: [Messages](../../RaindropServer/docs/messages.md#end-to-end-encryption)).
`ChatController` gets the server's `ChannelGroups` (`features/security/controllers/channel_groups.dart`,
`channelGroupsProvider`). It is null against a server without `e2ee.delivery.v1` or before this device
is set up, and then messages stay plaintext as before.

- **Groups run from the start.** `notifications_binding.dart` watches `channelGroupsProvider` for every
  server, so each server's groups are running as soon as the app is, not only once a chat is opened: this
  device's key packages go up and Welcomes are taken. Before, a member who had opened nothing could not be
  added to a new group and could not read the first message sent to them, most visibly a first
  [direct message](channels.md#direct-messages).
- **Opening a channel** joins its MLS group before the first page is decoded (`ensureJoined`). A device
  that cannot join still sees the timeline, with placeholders. Rejoining after a resync keeps the
  cached history, and a message id seen again is served from the cache.
- **Sending:**
  1. The text goes into a `MessagePayload` (`core/crypto/message_payload.dart`: version byte `0x02`,
     then protobuf `raindrop.v1.MessagePayload` with type, body, client message id, send time and files, and, on a server with member profiles, the sender's `profile_key` ([Members](members-presence.md#profiles));
     `type` an open string). Version 1 MessagePack payloads from older clients still decode; see
     [Wire format](wire-format.md#inside-an-end-to-end-encrypted-message).
  2. It is encrypted in the channel's group and sent with `SendEncryptedMessage`.
  3. It is then kept in the local cache (`rememberSent`, given the same ciphertext that was posted: messages, edits
     and reactions all go through `_postEncrypted`), because a device cannot decrypt what it sent.
  4. On `stale_epoch` the group catches up and the message is encrypted once more.
  5. The server's echo can arrive before the send returns. `ChannelGroups` keeps the plaintext of
     in-flight ciphertext for exactly that case, so `_withoutEchoOf` still matches it.
  6. In the background, once 7 days or 500 sent messages have passed since this device's last rotation in
     the channel (never more than once a day), it rotates its own keys in the group; the send never waits
     for it. See [Crypto](crypto.md#rotating-a-devices-own-keys).
- **Receiving and history.** `_decode` turns every `ChannelMessage` into a `ChatMessage` with a
  `MessageSecurity`:
  - `encrypted`: decrypted, or read from the local cache (the only copy once the epoch keys are gone)
  - `undecryptable`: sent before this device joined, or from a newer client. The pane shows a lock
    and "Encrypted before this device joined". One sent before the device joined is filled in if another of the
    person's devices hands it over ([Device sync](device-sync.md)).
  - `awaitingIdentity`: the sender's identity key changed, so the core holds the message until the
    person accepts the new key. The pane shows "Waiting for you to confirm <name>'s new key", with
    `IdentityChangeBanner` above the messages (the dialog compares the safety numbers). Accepting
    reads the channel again, so the held messages appear.
    A message already shown can become held on a later read: it was another device's copy, and the sender's key
    turned out to be one this device refuses, so the core drops the copy from the cache and throws
    `identityChanged`. `decryptOrHeld` treats that as for a fresh message (held, and the change is announced, so the
    pending question appears), and `mergeMessages` replaces the copy shown. Accepting the key also compares with the
    person's other devices again, which is how messages they offered under that key come in
    ([Device sync](device-sync.md#a-contacts-changed-key)).
  - `wrongAuthor`: the server says one member wrote it and the encryption proves another did
    (`decryptOrHeld` compares the two). The text is hidden, with "Hidden: the server gave the wrong
    author for this message".
  - `unproven`: decrypted, but it could not be reported (`isUnproven` in
    [`message_proof.dart`](../lib/core/crypto/message_proof.dart), the one place this is decided). It shows
    "Hidden: this message is not properly signed, so it could not be reported", with no text, files, edits
    or mention, and cannot be answered, reacted to, copied or reported; it can still be deleted. It is never grouped with its
    neighbours, raises no mention notification, gives no profile key and is indexed as nothing for search.
    The verdict is worked out on each read and never stored.
  - `plaintext`: posted before the server required encryption. The pane shows an open-lock marker
    whose tooltip says the server owner can read it.

**Messages are decrypted in the order they were sent**, whichever channel is open. MLS deletes a key
once it is used, the keys before it in that sender's chain soon after, and an epoch's two commits
later, so a message that is skipped can never be read. Reading the newest page first would lose the
rest of a long unread stretch. So `ChannelGroups`:
- decrypts each message as `message.created` brings it, even in a channel nobody has opened
- after a (re)connect, and whenever a channel is opened, first reads the history back to the last
  message **this device read itself** in its cache (`CryptoEngine.lastReceived`; a message another of the person's
  devices handed over does not count, since it may be newer than ones this device has yet to read) (at most
  2,000) and decrypts it oldest first, each message before the commit
  that would take its key away
- reads nothing newer while that history cannot be fetched

Edits and reactions use up their sender's keys just as messages do, so they are read in the same order:
`ChannelGroups` takes an `updates` callback (`ListMessageUpdates`, on a server with `messages.updates.v1`)
and decrypts the updates it missed together with the messages it missed, oldest first. Missed history is
read in pages of 50, since an older server cannot send a page of over a mebibyte and a page is cut by size
anyway.

**When another of the person's devices hands over messages** ([Device sync](device-sync.md)), an open chat does not
reload. `ChatController` keeps, as the server sent them, the messages it shows without text because this device could
not read them (and those with an edit or reaction it could not read). `historyArrived` (at most once a second while a
long history comes in) looks only those up again through `_decode` / `decryptOrHeld`, one run at a time with one more
after it if another call came meanwhile, and replaces only those whose result changed, with `mergeMessages`. So a
message being sent, the older pages loaded, the read marker, the selection and the scroll position stay, and the
server is not asked for anything. A message deleted on the other device needs nothing here: the server's tombstone
arrives as an event (or on the next re-read) and replaces it. With nothing waiting the newest page is read again as
before (a copy shown may now be held), and a chat that failed to load is loaded anew.

A deleted message is erased from the local cache (`ChannelGroups.forget`) when its deletion arrives,
or when it is found deleted in the history. `forget(channelId, {id: sentAt})` also erases the cached edits
of a deleted message, which is why it is given when the message was sent; an update taken back is forgotten
by its own id.

`ChannelGroups` also runs everything else about the group:
- catching up on commits (`e2ee.handshake`) and picking up Welcomes (`e2ee.welcome`, and after every
  reconnect); a pass that makes no progress throws `group_stalled`, and a commit claiming to be ours
  that is not (`resyncRequired`) resets the group and rejoins, keeping the cache
- keeping 20–50 key packages on the server (`e2ee.keypackages.low`)
- reconciling against the roster on `e2ee.group.reconcile`, after a random delay of up to 2 s so
  members do not all race
- recovering a group nobody can follow: a commit or group info that cannot be processed is reported
  to the server, which starts a new generation of the channel's group (`e2ee.group.reset`); the
  device creates or joins it and follows newer generations, keeping its history
- holding a changed identity's messages and raising them again after a restart
  (`announcePendingIdentityChanges`, `acceptChangedIdentity`)

A commit that fails with a network error (a timeout, a dropped connection) stays pending, because the
server may have taken it; the next successful sync settles it. Only a definitive refusal
(`epoch_conflict`, missing permissions) discards it at once.

**Attestations.** Every message and edit this client sends carries an attestation inside its encrypted
payload: the device's Ed25519 signature over the channel, client message id, time, type and body
(`MessagePayload.attestationBytes`), and for a message with files each file's id and hash (v2). File names,
mentions and the reply target are not covered. A `text`, `files` or `edit` payload is `unproven` when:

- it has no attestation
- the device MLS proves is not the `senderDeviceId` the server states
- it carries files and is not attested under v2 (a `files` message is the only one that is)
- an attested file id is not a canonical lower-case UUID
- the attestation does not verify against the sender's device certificate

Where no certificate is known (cached before certificates were kept, and the sender's device has left the
group) an attested message is shown as usual, and the server decides on a report. Reactions need no
attestation, and unknown types show nothing anyway. A new way of attesting needs a new payload type, or older
apps would hide its messages ([Wire contracts](../../RaindropCrypto/docs/wire-contracts.md#message-attestation)).
The check does not remove text that is already in a device's search index.

**Reporting.** Somebody else's message that passed that check offers *Report
message* (a flag on hover on desktop, the long-press sheet on touch). The dialog says plainly that the
text will be shown to the server's administrators. For a message with files, where the server has
`moderation.report_files.v1` (`reportsRevealFilesProvider`), it says text and files, and that the files are
kept until a week after the report is closed; only then does `report(revealFiles: true)` send their keys. `ChatController.report` sends the text and attestation (an
edit's, with its `update_id`, when `report(message, edit:)` is given one) and the sender's certificate,
and the server verifies them against the author's device key (or that certificate's, see the server's
[Messages](../../RaindropServer/docs/messages.md#reporting-an-encrypted-message)) before accepting the report. A proven edit can be
reported even when this device cannot read the message itself. A `files` message that names at least one file
is reported as v2, with those files (`ChatMessage.payloadType` remembers the type that was signed);
anything else as v1. Administrators read the reports in the
[reported messages](members-presence.md#reported-messages) screen.

**Files.** `ChatController.send(text, files:)` encrypts and uploads each file (with progress on the
pending message), then posts a `files` payload whose caption is the text. `_decode` turns a received
one into `ChatMessage.attachments`, and a decrypted payload of a type this build does not know is
marked `unsupported` rather than undecryptable. The echo of our own message is matched on its client
message id, which a message of files alone needs. Full detail: [Attachments](attachments.md).

Deleting a message asks for confirmation, and the dialog says truthfully where copies remain. For a
pre-encryption message, the server owner keeps its text. For an encrypted one, nobody keeps a copy on
the server.

Reconciling is written for races with the rest of the server. A device revoked between reading the
roster and committing is either skipped by the key-package claim, or refused as a Welcome recipient
(`not_allowed_in_group`). Either way the commit is discarded and the reconcile retries with a fresh
roster, rather than leaving the group half-built.

Reconciling removes any device that should not be in the group, which is the client's check on adds
it could not verify beforehand. It also adds devices that should be, leaving out a user whose identity
key changed. Every group operation runs one at a time, so two of them never interleave on MLS state.

## Editing, replying and reacting

An edit or a reaction is a **message update**: encrypted like a message (an MLS application message in the
channel's group, `MessagePayload` type `edit` or `reaction`) but sent with `SendMessageUpdate`, stored apart
and tied to its message. It is not a message: no history slot, no push, no unread dot, no read-marker move.
The server cannot tell an edit from a reaction (server side:
[Messages](../../RaindropServer/docs/messages.md#edits-reactions-and-replies)). A **reply** is an ordinary
text or files message whose payload has `target_message_id`, so the server knows nothing of it, and an
older app shows it as a normal message.

- **What is offered** depends on `messageUpdatesProvider` (the server has `messages.updates.v1` and this
  device can encrypt) and `repliesProvider` (this device can encrypt, since the target travels inside
  the encryption). `canUpdateMessage` says which messages can be reacted to or replied to, and
  `canEditMessage` that an edit is offered only on your own encrypted message.
- **Model.** [`message_updates.dart`](../lib/features/chat/models/message_updates.dart): `ChatUpdate` is one
  decrypted update, `MessageReaction` the reactions to a message grouped by emoji, and `UpdateLog` merges a
  history page with the updates pushed while it was in flight. `ChatMessage` gained `replyTo`, `updates`,
  `edits`, `text` (what to show: the latest honoured edit, else the original), `edited` and `reactions`.
- **Which updates count.** An edit is honoured only if the sender the encryption proves is the message's
  author **and** the encrypted `target_message_id` is the message it is attached to, so the server can
  neither let someone else edit nor move an edit to another message. An `unproven` edit is ignored, so the
  last proven version stays, and an `unproven` message shows none of its edits. A reaction must be exactly one
  grapheme. Anything else is ignored.
- **Controller.** `send(replyTo:)`, `edit(message, text)` and `toggleReaction(message, emoji)`. Both of the
  last two are optimistic and undone, with the error thrown, on failure. Tapping a reaction you already made
  takes it back (`DeleteMessageUpdate`). `report(message, edit:)` reports an edit. The server's
  `message.updated` and `message.update_removed` events change the message they are to, if it is held;
  history carries a message's updates, and an event's `updates` are always empty.
- **Desktop** shows a hover toolbar on a row (react, reply, edit, report, delete); **touch** a long-press
  sheet with six quick reactions beside the other actions. Reactions are chips under the message that toggle
  on tap, with a tooltip naming who reacted. A reply shows its target in a line above, and a tap jumps there
  (`pendingJumpProvider`). "(edited)" opens the edit history, where other people's versions can be reported.
- **The composer** shows a reply or edit bar above the field. An Up arrow in an empty composer edits your
  last message, and Esc cancels. Switching channel cancels an edit.

## Mentions

A mention is part of the encrypted `MessagePayload`, `repeated Mention mentions` (a `user_id`, and where in
the body: `start` and `length` in UTF-16 code units, the `@` included). **The server is deliberately told
nothing of who is mentioned.** The cost is that a phone's push, which the server writes while the app is
suspended, cannot say "mentioned you", and a muted channel stays quiet however many mentions it holds. There
is no `@everyone` either, because the server could not enforce who may use it. Mentions are not covered by
the attestation.

- **Reading them.** `MessageMention.readAll`
  ([`message_payload.dart`](../lib/core/crypto/message_payload.dart)) keeps only the ranges that fit the
  body, start with `@`, do not overlap an earlier one and are at most 50; the rest are plain text.
- **Finding them.** [`mentions.dart`](../lib/features/chat/models/mentions.dart): `findMentions` matches whole
  usernames after an `@`, case-insensitively, leaves trailing punctuation out and ignores an `@` inside an
  email address. `MentionQuery` is the mention being written at the caret, and `suggestMentions` the members
  whose username starts with it, online first, never yourself.
- **The composer** offers those members after an `@`: arrows choose, Enter or Tab or a tap takes one, Esc
  dismisses. `ChatView` keeps `membersProvider` alive for this without rebuilding on every change. A send or
  an edit finds its mentions in the text; an edit carries its own, apart from the message's.
- **Showing them.** `message_body.dart` shows a mention as the name that user goes by **now**, not what the
  sender typed, so a mention cannot impersonate somebody. `message_row.dart` tints a message that mentions you
  (`ChatMessage.mentionsUser`; `mentions` and `textMentions` are the original's, or the latest honoured
  edit's).
- **Notifications.** See [Notifications](notifications.md#mentions).

## Typing

[`typing.dart`](../lib/features/chat/controllers/typing.dart). Writing is announced with the unary
`TextChannelService.NotifyTyping` and heard as the `typing` event (see the server's
[Typing](../../RaindropServer/docs/messages.md#typing)); the capability is `typing.v1`.

- **Saying it.** `TypingNotifier.typed` is called as the person writes and says so at most every 4 s per
  channel, only if `sendTypingProvider` is on and the server has `typing.v1`. A failed call is dropped.
  Sending a message resets it. Nothing is said while editing a message.
- **Hearing it.** `typingProvider` (per server and channel) lists who is writing: each is shown for 6 s after
  last heard of, a little more than the 4 s between announcements, and gone as soon as their message
  arrives. `TypingLine` ([`typing_line.dart`](../lib/features/chat/widgets/typing_line.dart)) is a
  fixed-height line above the composer, so the timeline does not jump as it fills and empties.
- **The choice** is `AppPrefs.sendTyping` (`chat.send_typing`, on by default), set in
  [Settings](settings.md#chat) ("Show when I am typing").

The view is split across [`chat_view.dart`](../lib/features/chat/widgets/chat_view.dart) and, beside it,
`message_row.dart`, `message_body.dart`, `chat_composer.dart`, `message_reactions.dart`,
`typing_line.dart` and `emoji_picker.dart`.

## Pinned messages

A moderator pins a message so that everyone can find it again. Capability `messages.pins.v1`
(`pinsCapability`); see the server's [Pinned messages](../../RaindropServer/docs/messages.md#pinned-messages).
The server knows which message is pinned, never what it says, so the client decrypts the pins itself.

- **State.** [`pins.dart`](../lib/features/chat/controllers/pins.dart): `pinsProvider` (per server and
  channel) holds the pins as the server gives them, still encrypted, most recently pinned first, and re-reads
  on `pins.updated` and after a reconnect. `pinnedIdsProvider` is just the ids, for the timeline.
  `pinsSupportedProvider` says whether the server has the capability.
- **Pinning.** With `manage_messages` in the channel, a message's hover toolbar (desktop) and long-press
  sheet (touch) offer **Pin** or **Unpin**. A pinned message shows a pin mark beside its time. A channel holds
  50; the server answers `too_many_pins` past that.
- **The panel.** `PinsPanel` ([`pins_panel.dart`](../lib/features/chat/widgets/pins_panel.dart)) is a dialog
  on wide windows and a full screen under 680 px. It decrypts the pins through the timeline's own ordering
  (`ChatController.describe`), so a pin reads as the message does. Moderators can unpin from it. Tapping a pin
  closes the panel and jumps to the message through `pendingJumpProvider`.
- **The button** is the layout id `messages.pins`, shown only when the server has the capability. See
  [Layout](layout.md).

## Disappearing messages

A text or direct channel can make its messages disappear after 1 day, 1 week or 4 weeks. Capability
`messages.disappearing.v1` (`disappearingMessagesCapability`); see the server's
[Disappearing messages](../../RaindropServer/docs/messages.md#disappearing-messages).

- **Setting it.** The channel menu has **Disappearing messages…** (`showDisappearingDialog`,
  [`disappearing.dart`](../lib/features/chat/widgets/disappearing.dart)) for a member with `manage_messages`, or
  either member of a direct channel (`Channel.canSetDisappearing`), on a server with the capability
  (`disappearingSupportedProvider`). It calls `ChannelsController.setDisappearing`. The dialog says it applies to
  messages sent from now on, and says plainly that people can still copy a message or take a screenshot.
- **Seeing it.** `DisappearingBadge`, in the top bar's `status` slot, shows a timer and the length while one is on.
  The length is `Channel.disappearAfter`.
- **Each message has its time.** `ChannelMessage.expiresAtUtc` and `MessageUpdate.expiresAtUtc` come from the
  server, which stamps them when the message is sent. Changing the timer never changes a message already sent.
- **The screen.** `ChatMessage.expiresAt`; `withoutExpired` and `nextExpiry` (`models/message.dart`).
  `ChatController` overrides its `state` setter, so every timeline it holds leaves out expired messages, with one
  timer set for the next to go. The server sends no event when a message goes: each client uses its own clock.
- **The device.** `ChannelGroups` records every cached message's expiry (`CryptoEngine.setMessageExpiry`) when it
  decrypts or sends it, and when it catches up on missed history. `messageJanitorProvider(serverId)`
  ([`message_janitor.dart`](../lib/features/chat/controllers/message_janitor.dart)), watched for every server by
  `notifications_binding`, runs `CryptoEngine.forgetExpiredMessages` at once and then every minute. That erases the
  message and its search entry. `MessageSearch` does the same before each search.
- **Plaintext.** The server refuses plaintext posts while a timer is on (`encryption_required`), because deleted
  plaintext is archived for the server's owner.
- **Keeping less.** See "Keep messages" in [Settings](settings.md#chat): it applies to all the person's devices.
- **Other devices.** What one device reads arrives on the person's others over [device sync](device-sync.md); an open chat looks up again, in place, what it could not read when messages for it arrive (`ChatController.historyArrived`).

## Searching

The server cannot search encrypted messages, so search runs on the device, over the messages this device
has decrypted. The index is in the crypto core's encrypted store, beside the message cache it is made
from (see [End-to-end encryption](crypto.md#searching)).

- **Reading for the index.** The core cannot read a payload, so the app does. `MessageSearch`
  (`features/search/controllers/message_search.dart`) calls `catchUp` before each search: it takes the
  messages the core has queued (`searchPending`, 200 at a time), turns each into a `SearchEntry` with
  `searchEntryFor` (text, file names, or an edit of another message; nothing for an `unproven` one) and hands
  them back (`indexForSearch`) until none are left. Calls that overlap share one run. Nothing runs in the
  background.
- **What is indexed.** Text, and the names of files. A reaction or a payload the app cannot read adds
  nothing. An edit replaces a message's text only if the same user sent both, in the same channel, and
  it is not older than the edit already applied. An edit cannot empty a message.
- **Deleting.** A message taken out of the cache (a tombstone, or its channel's group deleted) leaves
  the index in the same step, and a deleted edit puts the earlier text back. A word that was deleted or
  edited away is not found.
- **The query.** Every word must match a word or the start of one. Case and accents are ignored,
  nothing typed is search syntax, and only the first 16 words count. Newest first.
- **The button and the key.** The search button (`messages.search`, `canSearchProvider`) is shown only
  when this device is set up for encryption on the server, since otherwise there is nothing to search.
  Cmd+F on Apple platforms and Ctrl+F elsewhere open it from a chat (`ChatView._onKey`), while nothing is
  in front of the chat.
- **The panel** (`features/search/widgets/message_search_panel.dart`) is a dialog on wide windows and
  the whole screen under 680 px. Its scope is this channel or all channels (the server's visible text
  channels). It waits 250 ms after typing, needs at least two characters, and "More results" adds 50
  at a time. Matches are bold in the snippet. Tapping a result opens the channel at that message through
  `pendingJumpProvider`, highlighted for two seconds (see [Reading, and jumping](#reading-and-jumping)).
  The footer says it searches the messages this device has read and that the server cannot search them.
- **Limits.** Only messages this device has decrypted are found. A message deleted while this device was
  away is still found until its page is seen again, since the tombstone is what removes it. CJK text
  matches only from the start of a token.

Tested in `test/integration/e2ee_updates_test.dart` (what was read is found; an edited-away or deleted
word is not) and in the core's own tests.

## `ChatTimeline`

The state shape: `messages` (confirmed, oldest first — render order), `pending` (optimistic messages
still in flight or failed — always rendered after `messages`, since they're by definition the newest
thing the user did), `olderCursor` (the opaque cursor for the page before `messages`, or `null` at the
channel's beginning), `newerCursor` (the cursor for the page after, set only while the timeline shows an
older stretch of history), and `loadingOlder` / `loadingNewer`. `.all` is the concatenation the chat pane
actually renders. `isDetached` is true while `newerCursor` is set: the timeline does not reach the
present, so a message that arrives is not added (it is picked up on the way back), though a change to
one already shown, a deletion, still applies, and nothing polls.

## Receiving is pushed

Messages arrive over the server's [event stream](live-updates.md). `message.created` and
`message.deleted` for this channel each carry the whole message — the tombstone, for a deletion — so
either is simply merged on id, exactly like a page that was read. Nothing polls while the stream is
live.

`_resync()` re-reads the newest page and merges it: after every (re)connect of the stream — the
server replays nothing, so this is how what happened while disconnected is picked up, deletions
included, since a deleted message comes back as a tombstone in place — and as the **fallback poll**
every three seconds (`_fallbackPollInterval`) while the stream is down, or against a server too old to
have one.

Events that arrive while the first page is still loading are buffered in `_early` and folded into it,
so nothing sent during the initial load is lost. A re-read that fails is swallowed, not surfaced — the
timeline on screen is still the last good one.

**Caveat:** a re-read only ever reads the newest page (`_pageSize = 50`, capped server-side at its own
maximum). A burst of more than 50 messages while the stream was down could leave a gap in the middle of
the timeline; scrolling back with `loadOlder()` re-reads across any such gap because it re-fetches and
re-merges rather than trusting what's already cached.

## Sending is optimistic

`send(content)` immediately appends a `ChatMessage` with a local id
(`'local-${uuid.v4()}'`) and `MessageStatus.sending`, then posts to the server. When the server
responds:

- **Success** — the optimistic entry is removed from `pending` and the server's real copy (real id,
  real timestamp) is merged into `messages`. Merging on id is what keeps an event or re-read that
  already picked up the same message from showing it twice.
- **The echo** — the server also pushes our own message back as `message.created`, and it can arrive
  *before* the send's response. When it does, it replaces the first pending message still sending with
  the same text (`_withoutEchoOf`), so the message never shows twice; the response then finds nothing
  left to remove and merges on id, a no-op.
- **Failure** — the entry stays in `pending`, now marked `MessageStatus.failed`, with `retry(localId)`
  and `discard(localId)` available — the typed text is never thrown away on a failed send.

## Deletion tombstones

A deleted message still arrives from the server, with `content == null` and `deleted == true` (see the
server's [Messages doc](../../RaindropServer/docs/messages.md#deletion-is-a-tombstone)). The client
renders it as "message deleted" in place. **Dropping it instead would misrepresent the conversation and
break the paging cursor**, which may point at that exact row.

## Deleting a message

`ChatController.delete(messageId)` calls `TextMessagesApi.delete` and merges the tombstone the server
answers with. It is **not optimistic** — the server decides who may delete what, so the message stays as it
is until the server says yes — and it throws the server's `ApiException` (`missing_permission`, …) for the
view to show. The `message.deleted` event that follows carries the same tombstone and merges on id.

**Who is offered a delete** is `canDeleteMessage` in
[`message.dart`](../lib/features/chat/models/message.dart), two independent rules that mirror the server's:

- **your own message: always** — no permission is consulted, so a member whose roles grant almost
  nothing can still take back what they said;
- **somebody else's: only with `manage_messages`** in the channel (`Channel.canManageMessages`; having created
  the channel does not count).

Never on a message that is already a tombstone, or one that has not reached the server (still sending, or
failed — those are discarded, not deleted). The server checks all of it again regardless.

In [`message_row.dart`](../lib/features/chat/widgets/message_row.dart): on desktop the row's hover toolbar
has a delete button; on touch a long press opens the message's actions ("Copy text", and "Delete message"
when allowed) — a bottom sheet on a phone, a popover where the finger pressed on a tablet
([`showAdaptiveSheet`](native-feel-per-platform.md#sheets-popovers-and-dialogs)). Both confirm with `showAdaptiveConfirm` — the server keeps a copy of a deleted message for
its owner (see the server's [deleted-message archive](../../RaindropServer/docs/messages.md#the-deleted-message-archive)),
so the dialog says so rather than promising the message is gone. Selecting text is a long press on touch
and a right-click on desktop — the gestures the row uses — so message text is `SelectableText` only on
desktop; on touch it is plain `Text` and the sheet's "Copy text" replaces selecting.

**Tombstones win when merging.** `mergeMessages` (same file as `ChatMessage`) replaces a known id with the
incoming copy — except that a copy which is *not* deleted never overwrites one that is. A message never
becomes readable again, and without that a re-read that began before a delete and finished after it would
put back text the server has already destroyed.

## History paging

History pages backwards through the server's opaque cursor: pass `nextCursor` back as `Before`
untouched — **never parse it client-side**. A page can also be cut short by the server's size budget, so
follow the cursors rather than counting messages. `ChatView` exposes this as a "Load earlier messages" row
at the top of the message list, wired to `ChatController.loadOlder()`.

### Reading newer messages, and jumping

Opening a notification has to show a message that may be older than the newest page. The server reads a
page *around* a message (`aroundMessageId`) and forwards from a cursor (`after`), both announced by
`history.around.v1`; a page also carries `newerCursor`, and `TextMessagesApi.history` takes the new
arguments.

- `ChatController.jumpTo(messageId)` makes sure the message is in the timeline. It first reads up to
  three pages back, which keeps the timeline whole, and if that is not enough and the server has
  `history.around.v1`, it replaces the timeline with the stretch around the message. Whatever was being
  sent stays in `pending`. It answers whether the message is there now.
- `loadNewer()` fetches the page after `newerCursor`, and when it reaches the present
  (`newerCursor` is null again) it re-reads the newest page, so the timeline follows the channel live
  again.
- `jumpToPresent()` throws a detached timeline away and reads the newest page afresh.

`ChatView` shows a detached timeline with a **Load newer messages** row at the bottom, which scrolling
to the bottom also triggers, and a **Jump to present** button.

## Reading, and jumping

The chat pane is also where [notifications](notifications.md) learn that
something was read, and where one that was opened lands.

- **Marking read.** The person is *reading* a channel when it is a text channel on screen, the app is in
  front, the list is at its newest message and the timeline is not detached. Then `ChatView` sets
  `readingChannelProvider`, so a message arriving there raises no notification, and 700 ms after the
  newest message changes it calls `NotificationStateController.markChannelRead`. The debounce keeps a
  burst, or a fast scroll past the bottom, from sending a call per message. Nothing is sent when the
  channel is already read.
- **Opening at a message.** A tapped notification sets `pendingJumpProvider` (server, channel and
  message). `ChatView` takes it when it shows that channel, calls `jumpTo`, scrolls until the message's
  row is built and in view, and highlights it for **two seconds** (`_MessageRow.highlighted`). A
  notification with no message opens the channel at its newest. A message that cannot be found, on a
  server without `history.around.v1`, leaves the channel at its newest instead.

## Resolving author names

A message carries only its author's UUID. `userLookupProvider`
([`user_lookup.dart`](../lib/features/servers/controllers/user_lookup.dart)) resolves it to a display name, using
Riverpod's per-argument caching as the cache itself — one request per distinct author, however many
messages they wrote.

## Related

- [Channels](channels.md) — where a channel's `canSendMessages` disables the composer up front, and
  where `canManageMessages` comes from.
- [End-to-end encryption](crypto.md#searching) — the search index in the encrypted store.
- [Network layer](network-layer.md) — `TextMessagesApi`'s exact request/response shapes.
- [Wire format](wire-format.md) — protobuf, outside and inside the encryption.

## Grouping and days

Messages by one person within five minutes of each other are one group: only the first shows the picture,
name and time (`continuesPrevious` in [`message_grouping.dart`](../lib/features/chat/models/message_grouping.dart)).
A reply, another day, or a message whose author is wrong or that is `unproven` starts a new one. A grouped
message's time shows under the pointer on a desktop and at the top of the long-press sheet on touch. The date stands above the first
message of each day (`startsDay`), drawn inside that message's own list item: opening a channel at a message
counts on one item per message.
