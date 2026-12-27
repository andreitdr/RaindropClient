# Messages & chat

This page covers a text channel's conversation in the client: the timeline and how it stays current, how
messages are encrypted and checked, what can be done to a message, and search.

The feature folder is [`lib/features/chat/`](../lib/features/chat/). For the server's side, see
[Messages](../../RaindropServer/docs/messages.md).

## Contents

- [The timeline](#the-timeline)
  - [Where the code is](#where-the-code-is)
  - [`ChatTimeline`](#chattimeline)
  - [Receiving is pushed](#receiving-is-pushed)
  - [Sending is optimistic](#sending-is-optimistic)
  - [History paging](#history-paging)
  - [Jumping to a message, and back](#jumping-to-a-message-and-back)
  - [Reading, and jumping](#reading-and-jumping)
  - [Resolving author names](#resolving-author-names)
  - [Grouping and days](#grouping-and-days)
- [End-to-end encryption](#end-to-end-encryption)
  - [Groups run from the start](#groups-run-from-the-start)
  - [Opening a channel](#opening-a-channel)
  - [Sending an encrypted message](#sending-an-encrypted-message)
  - [How a message reads](#how-a-message-reads)
  - [When a sender's key has changed](#when-a-senders-key-has-changed)
  - [Messages are decrypted in order](#messages-are-decrypted-in-order)
  - [Messages from another of the person's devices](#messages-from-another-of-the-persons-devices)
  - [Keeping the group in step](#keeping-the-group-in-step)
  - [Attestations](#attestations)
- [Acting on a message](#acting-on-a-message)
  - [Editing, replying and reacting](#editing-replying-and-reacting)
  - [Deleting a message](#deleting-a-message)
  - [Deletion tombstones](#deletion-tombstones)
  - [Reporting a message](#reporting-a-message)
  - [Pinned messages](#pinned-messages)
- [Writing a message](#writing-a-message)
  - [Files](#files)
  - [Mentions](#mentions)
  - [Typing](#typing)
- [Disappearing messages](#disappearing-messages)
  - [Setting and seeing the timer](#setting-and-seeing-the-timer)
  - [How messages go](#how-messages-go)
- [Searching](#searching)
  - [The index](#the-index)
  - [The query](#the-query)
  - [The panel](#the-panel)
  - [Limits](#limits)
- [Related](#related)

## The timeline

### Where the code is

[`ChatController`](../lib/features/chat/controllers/chat_controller.dart) owns one channel's timeline.
`chatProvider` is `AsyncNotifierProvider.autoDispose.family<ChatController, ChatTimeline, ChatScope>`, keyed by
a `(serverId, channelId)` pair, because the client can be signed into several servers at once and channel ids
are only unique within one. It is `autoDispose` so that leaving a channel stops listening to it: the event
subscription and any fallback poll live as long as the provider.

`TextMessagesApi` wraps `raindrop.v1.TextChannelService` (see [Network layer](network-layer.md)):

- messages: `SendEncryptedMessage`, `SendMessage`, `GetHistory`, `DeleteMessage`
- edits and reactions: `SendMessageUpdate`, `DeleteMessageUpdate`, `ListMessageUpdates`
- pins: `PinMessage`, `UnpinMessage`, `ListPins`
- typing: `NotifyTyping`
- reports: `ReportMessage`, `ListReports`, `ResolveReport`

The channel list itself comes from `ChannelsApi` (see [Channels](channels.md)).

The view is split across [`chat_view.dart`](../lib/features/chat/widgets/chat_view.dart) and, beside it,
`message_row.dart`, `message_body.dart`, `chat_composer.dart`, `message_reactions.dart`, `typing_line.dart`
and `emoji_picker.dart`.

### `ChatTimeline`

| Field | Holds |
|---|---|
| `messages` | Confirmed messages, oldest first, which is the order they are drawn in |
| `pending` | Optimistic messages still in flight or failed. Always drawn after `messages`, since they are the newest thing the person did |
| `olderCursor` | The opaque cursor for the page before `messages`, or `null` at the channel's beginning |
| `newerCursor` | The cursor for the page after. Set only while the timeline shows an older stretch of history |
| `loadingOlder`, `loadingNewer` | Whether a page is being fetched |

`.all` is `messages` followed by `pending`, which is what the chat pane draws.

`isDetached` is true while `newerCursor` is set: the timeline does not reach the present. A message that arrives
is then not added (it is picked up on the way back) and nothing polls. A change to a message already shown, such
as a deletion, still applies.

### Receiving is pushed

Messages arrive over the server's [event stream](live-updates.md). `message.created` and `message.deleted` for
this channel each carry the whole message (the tombstone, for a deletion), so either is merged on id exactly
like a page that was read. Nothing polls while the stream is live.

`_resync()` re-reads the newest page and merges it. It runs after every connect and reconnect of the stream,
because the server replays nothing. That picks up deletions too, since a deleted message comes back as a
tombstone in place. It is also the fallback poll, every three seconds (`_fallbackPollInterval`), while the
stream is down or against a server too old to have one.

Events that arrive while the first page is loading are buffered in `_early` and folded into it, so nothing sent
during the initial load is lost. A re-read that fails shows no error, because the timeline on screen is still
the last good one.

A re-read only ever reads the newest page (`_pageSize = 50`, capped by the server at its own maximum). A burst
of more than 50 messages while the stream was down could therefore leave a gap in the middle of the timeline.
Scrolling back with `loadOlder()` closes it, because that fetches and merges again and does not trust what is
already held.

### Sending is optimistic

`send(content)` at once appends a `ChatMessage` with a local id (`'local-${uuid.v4()}'`) and
`MessageStatus.sending`, then posts to the server. Three things can follow:

- **Success.** The optimistic entry leaves `pending`, and the server's copy, with its real id and timestamp, is
  merged into `messages`. Merging on id keeps an event or re-read that already picked up the message from
  showing it twice.
- **The echo.** The server also pushes our own message back as `message.created`, and that can arrive before the
  send's response. `_withoutEchoOf` then retires the pending copy with the same client message id. For a
  plaintext message it takes the first one still sending with the same text and no files. The response finds
  nothing left to remove, and its merge changes nothing.
- **Failure.** The entry stays in `pending`, marked `MessageStatus.failed`, with `retry(localId)` and
  `discard(localId)` available. What was typed is never thrown away.

Sending while the timeline is detached first jumps to the present.

### History paging

History pages backwards through the server's opaque cursor: pass `nextCursor` back as `Before` untouched, and
never parse it. A page can also be cut short by the server's size budget, so follow the cursors and do not count
messages. `ChatView` has a "Load earlier messages" row at the top of the list, wired to
`ChatController.loadOlder()`.

### Jumping to a message, and back

Opening a notification has to show a message that may be older than the newest page. The server can read a page
around a message (`aroundMessageId`) and forwards from a cursor (`after`), both announced by
`history.around.v1`. A page also carries `newerCursor`, and `TextMessagesApi.history` takes the arguments.

- `ChatController.jumpTo(messageId)` makes sure the message is in the timeline, and answers whether it is. It
  first reads up to three pages back, which keeps the timeline whole. If that is not enough and the server has
  `history.around.v1`, it replaces the timeline with the stretch around the message. Whatever was being sent
  stays in `pending`.
- `loadNewer()` fetches the page after `newerCursor`. When it reaches the present (`newerCursor` is null again)
  it re-reads the newest page, so the timeline follows the channel live again.
- `jumpToPresent()` throws a detached timeline away and reads the newest page afresh.

`ChatView` shows a detached timeline with a **Load newer messages** row at the bottom, which scrolling to the
bottom also triggers, and a **Jump to present** button.

### Reading, and jumping

The chat pane is where [notifications](notifications.md) learn that something was read, and where an opened
notification lands.

**Marking read.** The person is reading a channel when it is a text channel on screen, the app is in front, the
list is at its newest message and the timeline is not detached. `ChatView` then sets `readingChannelProvider`,
so a message arriving there raises no notification. 700 ms after the newest message changes it calls
`NotificationStateController.markChannelRead`. The delay keeps a burst, or a fast scroll past the bottom, from
sending a call per message. Nothing is sent when the channel is already read.

**Opening at a message.** A tapped notification sets `pendingJumpProvider` (server, channel and message).
`ChatView` takes it when it shows that channel, calls `jumpTo`, scrolls until the message's row is built and in
view, and highlights it for two seconds (`MessageRow.highlighted`). A notification with no message opens the
channel at its newest. So does one whose message cannot be found, on a server without `history.around.v1`.

### Resolving author names

A message carries only its author's UUID. `userLookupProvider`
([`user_lookup.dart`](../lib/features/servers/controllers/user_lookup.dart)) resolves it to a username. Riverpod's
per-argument caching is the cache: one request per distinct author, however many messages they wrote.

### Grouping and days

Messages by one person within five minutes of each other are one group, and only the first shows the picture,
name and time (`continuesPrevious` in
[`message_grouping.dart`](../lib/features/chat/models/message_grouping.dart)). A reply, another day, or a message
whose author is wrong or that is `unproven` starts a new group. A grouped message's time shows under the pointer
on a desktop and at the top of the long-press sheet on touch.

The date stands above the first message of each day (`startsDay`). It is drawn inside that message's own list
item, because opening a channel at a message counts on one item per message.

## End-to-end encryption

Messages are end-to-end encrypted (see the server's
[End-to-end encryption](../../RaindropServer/docs/messages.md#end-to-end-encryption)). `ChatController` gets the
server's `ChannelGroups` (`features/security/controllers/channel_groups.dart`, `channelGroupsProvider`). It is
null against a server without `e2ee.delivery.v1`, or before this device is set up, and messages are then
plaintext.

### Groups run from the start

`notifications_binding.dart` watches `channelGroupsProvider` for every server, so each server's groups are
running as soon as the app is, not only once a chat is opened. This device's key packages go up and Welcomes are
taken. Without this, a member who had opened nothing could not be added to a new group and could not read the
first message sent to them, most visibly a first [direct message](channels.md#direct-messages).

### Opening a channel

Opening a channel joins its MLS group before the first page is decoded (`ensureJoined`). A device that cannot
join still sees the timeline, with placeholders. Rejoining after a resync keeps the cached history, and a message
id seen again is served from the cache.

Before anything is sent, `ChannelGroups` also removes the person's own retired devices from the group: those from
before they [replaced their identity](identity.md).

### Sending an encrypted message

1. The text goes into a `MessagePayload` (`core/crypto/message_payload.dart`): version byte `0x02`, then protobuf
   `raindrop.v1.MessagePayload` with the type (an open string), body, client message id, send time and files. On
   a server with member profiles it also has the sender's `profile_key` (see
   [Profiles](members-presence.md#profiles)). Version 1 MessagePack payloads from older clients still decode; see
   [Wire format](wire-format.md#inside-an-end-to-end-encrypted-message).
2. It is encrypted in the channel's group and sent with `SendEncryptedMessage`.
3. It is kept in the local cache, because a device cannot decrypt what it sent. `rememberSent` is given the same
   ciphertext that was posted. Messages, edits and reactions all go through `_postEncrypted`.
4. On `stale_epoch` the group catches up and the message is encrypted once more.
5. The server's echo can arrive before the send returns. `ChannelGroups` keeps the plaintext of in-flight
   ciphertext for that case, so `_withoutEchoOf` still matches it.
6. In the background, this device rotates its own keys in the group once 7 days or 500 sent messages have passed
   since its last rotation in the channel, and never more than once a day. The send never waits for it. See
   [Rotating a device's own keys](crypto.md#rotating-a-devices-own-keys).

### How a message reads

`_decode` turns every `ChannelMessage` into a `ChatMessage` with a `MessageSecurity`:

| Value | Meaning | What the pane shows |
|---|---|---|
| `encrypted` | Decrypted, or read from the local cache (the only copy once the epoch keys are gone) | The message |
| `undecryptable` | Sent before this device joined, or by a newer client | A lock and "Encrypted before this device joined — it cannot be read here" |
| `awaitingIdentity` | The sender's identity key changed, and the message is held until the person accepts the new one | "Waiting for you to confirm \<name\>'s new key", with **Review** |
| `wrongAuthor` | The server says one member wrote it and the encryption proves another did (`decryptOrHeld` compares the two) | "Hidden: the server gave the wrong author for this message" |
| `unproven` | Decrypted, but it could not be reported | "Hidden: this message is not properly signed, so it could not be reported" |
| `plaintext` | Posted before the server required encryption | The message, with an open-lock marker whose tooltip says the server owner can read it |

An `undecryptable` message from before the device joined is filled in if another of the person's devices hands it
over ([Device sync](device-sync.md)). A decrypted payload of a type this build does not know is marked
`unsupported`, not undecryptable.

An `unproven` message shows no text, files, edits or mention. It cannot be answered, reacted to, copied or
reported, but it can still be deleted. It is never grouped with its neighbours, raises no mention notification,
gives no profile key and is indexed as nothing for search. `isUnproven` in
[`message_proof.dart`](../lib/core/crypto/message_proof.dart) is the one place that decides it, on each read, and
the verdict is never stored. [Attestations](#attestations) has the rules.

### When a sender's key has changed

The core holds the messages of a sender whose identity key changed until the person accepts the new key.
`IdentityChangeBanner` stands above the messages, and its dialog compares the safety numbers. Accepting reads the
channel again, so the held messages appear. Held messages are raised again after a restart
(`announcePendingIdentityChanges`, `acceptChangedIdentity`).

A message already shown can become held on a later read. This happens when it was another device's copy and the
sender's key turned out to be one this device refuses. The core drops the copy from the cache and throws
`identityChanged`. `decryptOrHeld` treats that as it would for a fresh message: it is held and the change is
announced, so the pending question appears, and `mergeMessages` replaces the copy shown.

Accepting the key also compares with the person's other devices again, which is how messages they offered under
that key come in ([A contact's changed key](device-sync.md#a-contacts-changed-key)).

### Messages are decrypted in order

Messages are decrypted in the order they were sent, whichever channel is open. MLS deletes a key once it is used,
the keys before it in that sender's chain soon after, and an epoch's keys two commits later. A message that is
skipped can never be read, and reading the newest page first would lose the rest of a long unread stretch. So
`ChannelGroups`:

- decrypts each message as `message.created` brings it, even in a channel nobody has opened;
- after a connect or reconnect, and whenever a channel is opened, first reads the missed history and decrypts it
  oldest first, each message before the commit that would take its key away;
- reads nothing newer while that history cannot be fetched.

**How far back it reads.** It goes back to the last message this device read itself (`CryptoEngine.lastReceived`),
and one minute further, up to 2,000 messages. A message another of the person's devices handed over does not count,
since it may be newer than ones this device has yet to read. The pages hold 50, because an older server cannot
send a page of over a mebibyte and a page is cut by size anyway.

**Edits and reactions** use up their sender's keys just as messages do, so they are read in the same order.
`ChannelGroups` takes an `updates` callback (`ListMessageUpdates`, on a server with `messages.updates.v1`) and
decrypts the updates it missed together with the messages it missed.

### Messages from another of the person's devices

When another device hands over messages ([Device sync](device-sync.md)), an open chat does not reload.
`ChatController` keeps, as the server sent them, the messages it shows without text because this device could not
read them, and those with an edit or reaction it could not read.

`historyArrived` looks only those up again through `_decode` and `decryptOrHeld`. It runs at most once a second
while a long history comes in, one run at a time, with one more after it if another call came meanwhile. It
replaces only those whose result changed, with `mergeMessages`. A message being sent, the older pages loaded, the
read marker, the selection and the scroll position all stay, and the server is not asked for anything.

A message deleted on the other device needs nothing here, since the server's tombstone arrives as an event or on
the next re-read. When nothing is waiting, the newest page is read again, because a copy shown may now be held. A
chat that failed to load is loaded anew.

### Keeping the group in step

`ChannelGroups` also runs everything else about the group. Every group operation runs one at a time, so two of
them never interleave on MLS state.

**Commits and Welcomes.** It catches up on commits (`e2ee.handshake`) and picks up Welcomes (`e2ee.welcome`, and
after every reconnect). A pass that makes no progress throws `group_stalled`. A commit that claims to be ours and
is not (`resyncRequired`) resets the group and rejoins, keeping the cache. A commit that fails with a network
error (a timeout, a dropped connection) stays pending, because the server may have taken it, and the next
successful sync settles it. Only a definite refusal (`epoch_conflict`, missing permissions) discards it at once.

**Key packages.** It keeps 20 to 50 on the server: when fewer than 20 are left (`e2ee.keypackages.low`) it tops
them up to 50.

**Reconciling with the roster.** On `e2ee.group.reconcile` it compares the group to the roster, after a random
delay of up to 2 s so that members do not all race. It removes any device that should not be in the group, which
is the client's check on adds it could not verify beforehand. It adds devices that should be, leaving out a user
whose identity key changed. A device revoked between reading the roster and committing is either skipped by the
key-package claim or refused as a Welcome recipient (`not_allowed_in_group`). Either way the commit is discarded
and the reconcile retries with a fresh roster, so the group is not left half-built.

**A group nobody can follow.** A commit or group info that cannot be processed is reported to the server, which
starts a new generation of the channel's group (`e2ee.group.reset`). The device creates or joins it and follows
newer generations, keeping its history.

**Forgetting.** A deleted message is erased from the local cache (`ChannelGroups.forget`) when its deletion
arrives, or when it is found deleted in the history. `forget(channelId, {id: sentAt})` also erases the cached
edits of a deleted message, which is why it is given when the message was sent. An update taken back is forgotten
by its own id.

### Attestations

Every message and edit this client sends carries an attestation inside its encrypted payload. It is the device's
Ed25519 signature over the channel, client message id, time, type and body (`MessagePayload.attestationBytes`),
and for a message with files each file's id and hash (v2). File names, mentions and the reply target are not
covered.

A `text`, `files` or `edit` payload is `unproven` when:

- it has no attestation;
- the device MLS proves is not the `senderDeviceId` the server states;
- it carries files and is not attested under v2 (a `files` message is the only kind that is);
- an attested file id is not a canonical lower-case UUID;
- the attestation does not verify against the sender's device certificate.

Sometimes no certificate is known: the message was cached before certificates were kept, and the sender's device
has left the group. An attested message is then shown as usual, and the server decides on a report. Reactions need
no attestation, and unknown types show nothing anyway.

A new way of attesting needs a new payload type, or older apps would hide its messages
([Message attestation](../../RaindropCrypto/docs/wire-contracts.md#message-attestation)). The check does not remove
text that is already in a device's search index.

## Acting on a message

On desktop, a row shows a toolbar on hover: react, reply, edit, pin or unpin, report, delete. On touch, a long
press opens the message's actions, which is a sheet from the bottom on a phone and a popover where the finger
pressed on a tablet ([`showAdaptiveSheet`](native-feel-per-platform.md#sheets-popovers-and-dialogs)). It has the
date and time at the top, six quick reactions and "More reactions", then Reply, Edit message, Copy text, Pin
message, Report message and Delete message. Each shows only what applies to that message.

Selecting text uses the same gestures as the row, a long press on touch and a right-click on desktop. Message text
is therefore `SelectableText` only on desktop, and on touch it is plain `Text`, with "Copy text" in place of
selecting.

### Editing, replying and reacting

An edit or a reaction is a **message update**. It is encrypted like a message (an MLS application message in the
channel's group, `MessagePayload` type `edit` or `reaction`) but sent with `SendMessageUpdate`, stored apart and
tied to its message. It takes no history slot, sends no push, sets no unread dot and moves no read marker. The
server cannot tell an edit from a reaction (see its
[Edits, reactions and replies](../../RaindropServer/docs/messages.md#edits-reactions-and-replies)).

A **reply** is an ordinary text or files message whose payload has `target_message_id`. The server knows nothing of
it, and an older app shows it as a normal message.

**What is offered.** Edits and reactions depend on `messageUpdatesProvider`: the server has `messages.updates.v1`
and this device can encrypt. Replies depend on `repliesProvider`: this device can encrypt, since the target travels
inside the encryption. `canUpdateMessage` says which messages can be reacted to or replied to: not one that is
deleted, still unsent or `unproven`. `canEditMessage` offers an edit only on your own encrypted message.

**Model.** In [`message_updates.dart`](../lib/features/chat/models/message_updates.dart), `ChatUpdate` is one
decrypted update and `MessageReaction` is the reactions to a message grouped by emoji. `UpdateLog` merges a history
page with the updates pushed while it was in flight, and keeps the last 1000. `ChatMessage` has `replyTo`,
`updates`, `edits`, `text` (what to show: the latest honoured edit, else the original), `edited` and `reactions`.

**Which updates count.**

- An edit is honoured only if the sender the encryption proves is the message's author, and the encrypted
  `target_message_id` is the message it is attached to. The server can then neither let someone else edit nor move
  an edit to another message.
- An `unproven` edit is ignored, so the last proven version stays. An `unproven` message shows none of its edits.
- A reaction must be exactly one grapheme, of at most 32 UTF-16 code units.
- Anything else is ignored.

**Controller.** `send(replyTo:)`, `edit(message, text)` and `toggleReaction(message, emoji)`. The last two are
optimistic, and on failure they are undone and the error is thrown. Tapping a reaction you already made takes it
back (`DeleteMessageUpdate`). The server's `message.updated` and `message.update_removed` events change the message
they are to, if it is held. History carries a message's updates, and an event's `updates` are always empty.

**On screen.** Reactions are chips under the message that toggle on tap, with a tooltip naming who reacted. A reply
shows its target in a line above, and a tap jumps there (`pendingJumpProvider`). "(edited)" opens the edit history,
where other people's versions can be reported.

**The composer** shows a reply or edit bar above the field. An Up arrow in an empty composer edits your last
message, and Esc cancels. Switching channel cancels an edit. When an edit ends, the draft that was being written
comes back. An edit cannot empty a message unless it has files: "A message cannot be empty. Delete it instead."

### Deleting a message

`ChatController.delete(messageId)` calls `TextMessagesApi.delete` and merges the tombstone the server answers with.
It is not optimistic: the server decides who may delete what, so the message stays as it is until the server says
yes. It throws the server's `ApiException` (`missing_permission`, …) for the view to show. The `message.deleted`
event that follows carries the same tombstone and merges on id.

**Who is offered a delete** is decided by `canDeleteMessage` in
[`message.dart`](../lib/features/chat/models/message.dart), with two rules that mirror the server's:

- Your own message, always. No permission is consulted, so a member whose roles grant almost nothing can still take
  back what they said.
- Somebody else's, only with `manage_messages` in the channel (`Channel.canManageMessages`). Having created the
  channel does not count.

It is never offered on a message that is already a tombstone, or on one that has not reached the server. A message
still sending or failed is discarded, not deleted. The server checks all of it again.

**The dialog.** The toolbar and the sheet, both in
[`message_row.dart`](../lib/features/chat/widgets/message_row.dart), confirm with `showAdaptiveConfirm`, which says
where copies remain:

- for a message from before encryption, the server's owner keeps a copy (see the server's
  [deleted-message archive](../../RaindropServer/docs/messages.md#the-deleted-message-archive));
- for an encrypted one, nobody keeps a copy on the server, unless somebody reported it to the administrators.

### Deletion tombstones

A deleted message still arrives from the server, with `content == null` and `deleted == true` (see
[Deletion is a tombstone](../../RaindropServer/docs/messages.md#deletion-is-a-tombstone)). The client draws it as
"message deleted" in place. Dropping it would misrepresent the conversation and break the paging cursor, which may
point at that exact row.

Tombstones win when merging. `mergeMessages`, in the same file as `ChatMessage`, replaces a known id with the
incoming copy, except that a copy which is not deleted never overwrites one that is. Without that, a re-read that
began before a delete and finished after it would put back text the server has already destroyed.

### Reporting a message

Somebody else's message that passed the [attestation](#attestations) check offers *Report message*: a flag on hover
on desktop, the long-press sheet on touch. The dialog says plainly that the text will be shown to the server's
administrators, and takes an optional reason of at most 500 characters.

For a message with files, where the server has `moderation.report_files.v1` (`reportsRevealFilesProvider`), the
dialog says text and files, and that the files are kept until a week after the report is closed. Only then does
`report(revealFiles: true)` send their keys.

`ChatController.report` sends the text, the attestation and the sender's certificate. The server verifies them
against the author's device key, or that certificate's, before accepting the report (see its
[Reporting an encrypted message](../../RaindropServer/docs/messages.md#reporting-an-encrypted-message)).
`report(message, edit:)` reports an edit instead, with that edit's attestation and `update_id`. A proven edit can be
reported even when this device cannot read the message itself.

A `files` message that names at least one file is reported as v2, with those files (`ChatMessage.payloadType`
remembers the type that was signed), and anything else as v1. Administrators read the reports in the
[reported messages](members-presence.md#reported-messages) screen.

### Pinned messages

A moderator pins a message so that everyone can find it again. This needs the capability `messages.pins.v1`
(`pinsCapability`); see the server's [Pinned messages](../../RaindropServer/docs/messages.md#pinned-messages). The
server knows which message is pinned, never what it says, so the client decrypts the pins itself.

**Pinning.** With `manage_messages` in the channel, a message's toolbar and long-press sheet offer **Pin** or
**Unpin**. A pinned message shows a pin mark beside its time. A channel holds 50, and the server answers
`too_many_pins` past that.

**State.** In [`pins.dart`](../lib/features/chat/controllers/pins.dart), `pinsProvider` (per server and channel)
holds the pins as the server gives them, still encrypted, most recently pinned first. It re-reads on `pins.updated`
and after a reconnect. `pinnedIdsProvider` is just the ids, for the timeline. `pinsSupportedProvider` says whether
the server has the capability.

**The panel.** `PinsPanel` ([`pins_panel.dart`](../lib/features/chat/widgets/pins_panel.dart)) is a dialog on wide
windows and a full screen under 680 px. It decrypts the pins through the timeline's own ordering
(`ChatController.describe`), so a pin reads as the message does. Moderators can unpin from it. Tapping a pin closes
the panel and jumps to the message through `pendingJumpProvider`. The button that opens it is the
[layout](layout.md) id `messages.pins`, shown only when the server has the capability.

## Writing a message

### Files

`ChatController.send(text, files:)` encrypts and uploads each file, with progress on the pending message, then posts
a `files` payload whose caption is the text. `_decode` turns a received one into `ChatMessage.attachments`. The echo
of our own message is matched on its client message id, which a message of files alone needs. See
[Attachments](attachments.md).

### Mentions

A mention is part of the encrypted `MessagePayload`: `repeated Mention mentions`, each with a `user_id` and where it
stands in the body (`start` and `length` in UTF-16 code units, the `@` included).

The server is deliberately told nothing of who is mentioned. The cost is that a phone's push, which the server
writes while the app is suspended, cannot say "mentioned you", and a muted channel stays quiet however many mentions
it holds. There is no `@everyone` either, because the server could not enforce who may use it. Mentions are not
covered by the attestation.

**Reading them.** `MessageMention.readAll`
([`message_payload.dart`](../lib/core/crypto/message_payload.dart)) keeps at most 50 ranges that fit the body, start
with `@` and do not overlap an earlier one. The rest are plain text.

**Finding them.** In [`mentions.dart`](../lib/features/chat/models/mentions.dart), `findMentions` matches whole
usernames after an `@`, whatever their capitals. It leaves trailing punctuation out and ignores an `@` inside an
email address. `MentionQuery` is the mention being written at the caret. `suggestMentions` gives up to 6 members
whose username starts with it, online first, never yourself.

**The composer** offers those members after an `@`, where this device can encrypt. Arrows choose, Enter or Tab or a
tap takes one, Esc dismisses. `ChatView` keeps `membersProvider` alive for this without rebuilding on every change.
A send or an edit finds its mentions in the text. An edit carries its own, apart from the message's.

**Showing them.** `message_body.dart` shows a mention as the name that user goes by now, not what the sender typed,
so a mention cannot impersonate somebody. `message_row.dart` tints a message that mentions you
(`ChatMessage.mentionsUser`). `mentions` and `textMentions` are the original's, or the latest honoured edit's.

For notifications, see [Mentions](notifications.md#mentions) in Notifications.

### Typing

[`typing.dart`](../lib/features/chat/controllers/typing.dart) announces writing with the unary
`TextChannelService.NotifyTyping` and hears it as the `typing` event (see the server's
[Typing](../../RaindropServer/docs/messages.md#typing)). The capability is `typing.v1`.

**Saying it.** `TypingNotifier.typed` is called as the person writes. It says so at most every 4 s per channel, and
only if `sendTypingProvider` is on and the server has `typing.v1`. A failed call is dropped. Sending a message
resets it. Nothing is said while editing a message.

**Hearing it.** `typingProvider` (per server and channel) lists who is writing. Each is shown for 6 s after last
heard of, a little more than the 4 s between announcements, and is gone as soon as their message arrives.
`TypingLine` ([`typing_line.dart`](../lib/features/chat/widgets/typing_line.dart)) is a line of fixed height above
the composer, so the timeline does not jump as it fills and empties.

**The choice** is `AppPrefs.sendTyping` (`chat.send_typing`, on by default), set in [Settings](settings.md#chat)
("Show when I am typing").

## Disappearing messages

A text or direct channel can make its messages disappear after 1 day, 1 week or 4 weeks. This needs the capability
`messages.disappearing.v1` (`disappearingMessagesCapability`); see the server's
[Disappearing messages](../../RaindropServer/docs/messages.md#disappearing-messages).

### Setting and seeing the timer

The channel menu has **Disappearing messages…** (`showDisappearingDialog`,
[`disappearing.dart`](../lib/features/chat/widgets/disappearing.dart)) on a server with the capability
(`disappearingSupportedProvider`). It is for a member with `manage_messages`, or either member of a direct channel
(`Channel.canSetDisappearing`), and calls `ChannelsController.setDisappearing`. The dialog says it applies to
messages sent from now on, and that people can still copy a message or take a screenshot.

While a timer is on, `DisappearingBadge` in the top bar's `status` slot shows a timer and the length
(`Channel.disappearAfter`). Whoever may change the timer can tap it to do so.

The server refuses plaintext posts while a timer is on (`encryption_required`), because deleted plaintext is
archived for the server's owner.

### How messages go

Each message has its own time. `ChannelMessage.expiresAtUtc` and `MessageUpdate.expiresAtUtc` come from the server,
which stamps them when the message is sent, so changing the timer never changes a message already sent. The server
sends no event when a message goes: each client uses its own clock.

**On screen.** `models/message.dart` has `ChatMessage.expiresAt`, `withoutExpired` and `nextExpiry`.
`ChatController` overrides its `state` setter, so every timeline it holds leaves out expired messages, with one timer
set for the next to go.

**On the device.** `ChannelGroups` records every cached message's expiry (`CryptoEngine.setMessageExpiry`) when it
decrypts or sends it, and when it catches up on missed history. `messageJanitorProvider(serverId)`
([`message_janitor.dart`](../lib/features/chat/controllers/message_janitor.dart)), watched for every server by
`notifications_binding`, runs `CryptoEngine.forgetExpiredMessages` at once and then every minute. That erases the
message and its search entry. `MessageSearch` does the same before each search.

**Keeping less.** The janitor also erases older messages (`forgetMessagesSentBefore`) when the person has chosen to
keep less. That is "Keep messages" in [Settings](settings.md#chat), and it applies to all the person's devices.

## Searching

The server cannot search encrypted messages, so search runs on the device, over the messages this device has
decrypted.

### The index

The index is in the crypto core's encrypted store, beside the message cache it is made from (see
[Searching](crypto.md#searching) in the crypto page). The core cannot read a payload, so the app does. Before each
search `MessageSearch` (`features/search/controllers/message_search.dart`) calls `catchUp`, which takes the messages
the core has queued (`searchPending`, 200 at a time), turns each into a `SearchEntry` with `searchEntryFor`, and
hands them back (`indexForSearch`) until none are left. Calls that overlap share one run, and nothing runs in the
background.

What is indexed is text and the names of files. A reaction, an `unproven` message or a payload the app cannot read
adds nothing. An edit replaces a message's text only if the same user sent both, in the same channel, and it is not
older than the edit already applied. An edit cannot empty a message.

A message taken out of the cache (a tombstone, or its channel's group deleted) leaves the index in the same step, and
a deleted edit puts the earlier text back. A word that was deleted or edited away is not found.

### The query

Every word must match a word or the start of one. Case and accents are ignored, nothing typed is search syntax, and
only the first 16 words count. Results are newest first.

### The panel

The search button (`messages.search`, `canSearchProvider`) shows only when this device is set up for encryption on
the server, since otherwise there is nothing to search. Cmd+F on Apple platforms and Ctrl+F elsewhere open it from a
chat (`ChatView._onKey`), while nothing is in front of the chat.

The panel (`features/search/widgets/message_search_panel.dart`) is a dialog on wide windows and the whole screen
under 680 px. It searches this channel or all channels (the server's visible text channels). It waits 250 ms after
typing and needs at least two characters, and "More results" adds 50 at a time. Matches are bold in the snippet.
Tapping a result opens the channel at that message through `pendingJumpProvider`, highlighted for two seconds (see
[Reading, and jumping](#reading-and-jumping)). The footer says it searches the messages this device has read and that
the server cannot search them.

### Limits

Only messages this device has decrypted are found. A message deleted while this device was away is still found until
its page is seen again, since the tombstone is what removes it. CJK text matches only from the start of a token.

`test/integration/e2ee_updates_test.dart` tests that what was read is found and that an edited-away or deleted word
is not. The core's own tests cover the rest.

## Related

- [Channels](channels.md): `canSendMessages`, which disables the composer up front, and `canManageMessages`.
- [End-to-end encryption](crypto.md): the core underneath, and the encrypted store.
- [Network layer](network-layer.md): how `TextMessagesApi` sits on the server's one connection.
- [Wire format](wire-format.md): protobuf, outside and inside the encryption.
