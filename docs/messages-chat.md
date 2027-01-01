# Messages

A text channel's conversation: how it stays current, how messages are encrypted and checked, and what can be done to one.

| Where | What |
|---|---|
| [`core/chat`](../crates/raindrop_core/src/chat) | One conversation: the timeline, sending, edits and reactions, pins, typing, search |
| [`core/messages`](../crates/raindrop_core/src/messages) | What is in a message, and `groups/`: this device's side of each channel's encryption |
| [`app/chat`](../crates/raindrop_app/src/chat) | What the UIs draw: the rows, the composer, the panels for search, pins and edits |

The server's side is [here](../../RaindropServer/docs/messages.md).

## The timeline

**What arrives is pushed.** An event carries the whole message, and is merged by its id like one from a page. After every
reconnect the newest page is read again, and while the stream is down every three seconds. A page has 50.

**What is sent shows at once**, with an id of its own. The server's answer or its echo, whichever comes first, takes its
place. A message that did not get there stays, with *Retry* and *Discard*. What was typed is never thrown away.

**Older messages** are read through the server's cursor, which is passed back untouched. The server may cut a page short,
so the cursor counts and not the number of messages.

**Jumping** to a message, from a notification, a search or a pin, reads up to three pages back first, which keeps the
timeline whole. If that is not enough, it is replaced by the stretch around the message (`history.around.v1`). It does not
reach the present then: new messages are not added, and *Load newer messages* and *Jump to present* lead back. The
message is highlighted for two seconds.

**Reading** is when the app is in front, nothing covers the conversation and its newest message is in view, for 700 ms. The
channel then counts as read ([notifications](notifications.md)).

**Rows.** Messages by one person within five minutes are one group, and the first shows who and when. A reply or another
day starts a new one. The day stands above its first message.

## Encryption

Messages are encrypted for the devices of the channel's members, with MLS (the server's
[docs](../../RaindropServer/docs/messages.md#end-to-end-encryption), and [RaindropCrypto](../../RaindropCrypto/docs/README.md)).
`Groups` does this device's part for every channel of a server, one step at a time, from the moment the server is open.
Otherwise somebody who had opened nothing could not be added to a new group, and could not read the first message sent to
them.

### Messages are read oldest first

A key is deleted once it was used, so a message that is skipped can never be read. Reading the newest page first would
lose the rest. So `Groups` reads each message as it arrives, whichever channel is open. After a reconnect it reads what
was missed, oldest first, each message before the change that takes its key away, and nothing newer before that. It goes
back to the last message that this device read itself. One from another of the person's devices does not count, as it may
be newer than some that are still to be read.

Edits and reactions use up keys too, so they are read in the same order.

Others may be ahead of it. A notification opens the message it is about, in a task of its own, and after a phone has woken
up hundreds of those run at once, in any order. So before `Groups` opens anything for anybody, it first reads all that the
stream has already brought. A message that is newer still makes it read up on the channel first. What could not be read for
a fault of the disk is not passed over either, but read another time.

### Sending

1. The text goes into a [payload](wire-format.md#inside-an-encrypted-message), and that is encrypted in the channel's
   group.
2. It is kept here, as a device cannot decrypt what it sent.
3. When the group has moved on (`stale_epoch`), this device catches up and encrypts once more.
4. After 7 days or 500 messages it changes its own keys in the group, once a day at most
   ([`rotation.rs`](../crates/raindrop_core/src/messages/rotation.rs)). Otherwise a device would encrypt under the same
   ones for good.

### How a message reads

| It is | It shows |
|---|---|
| Decrypted here | The message |
| From before this device joined, or damaged | A lock: "Encrypted before this device joined — it cannot be read here" |
| Under a sender's changed key | "Waiting for you to confirm …'s new key", with *Review* |
| Said by the server to be from somebody else than the encryption proves | "Hidden: the server gave the wrong author for this message" |
| Not signed so that it could be reported | "Hidden: this message is not properly signed, so it could not be reported" |
| From before the server had encryption | The message, with an open lock |
| Of a kind this version does not know | "This message needs a newer version of Raindrop" |

A message from before this device joined is filled in when another of the person's devices has it
([device sync](device-sync.md)). The conversation stays where it is then.

**Every message is signed inside its encryption** by the device that sent it: over the channel, its id, its time, its
text, and the files. That is what makes a report proof. So a message that is not, or whose signature does not fit the
sender, is not shown, not searched, and cannot be answered
([`proof.rs`](../crates/raindrop_core/src/messages/proof.rs)).

### A changed key

When somebody's identity key changes, their messages are held until the person has decided. A banner says so, and its
dialog shows both safety numbers and what else there is to judge by
([`evidence.rs`](../crates/raindrop_core/src/messages/evidence.rs)). Nothing is ever accepted for the person.

### Keeping the group right

`Groups` follows the changes of others, adds devices that belong in it and removes those that do not, with a random delay,
so that not everybody does the same at once. It keeps 20 to 50 key packages on the server, for others to add this device
with. A group that cannot be followed is reported, and the server starts a new one, which everybody joins. The messages
that were read stay.

A deleted message is erased here too, with its edits.

## What can be done to a message

On a computer a toolbar shows over the row. On a phone a long press opens the actions, with six quick reactions on top.

**Edits and reactions** are messages of their own that hang on another. They set no unread mark and send no push, and the
server cannot tell one from the other.

- An edit counts only when the author of the message made it, by what the encryption proves, and it names that message
  inside. So the server cannot let somebody else edit, or move an edit elsewhere.
- A reaction is one character as people see it.
- "(edited)" opens what it said before. The arrow up in an empty composer edits the last message.

**A reply** is an ordinary message that names another inside its encryption. The server knows nothing of it.

**Deleting** one's own message is always possible. Somebody else's takes `manage_messages`. The server decides, so the
message stays until it says yes. What remains says "Message deleted" in its place, and a copy without that never takes its
place again. The dialog says where copies remain: with the server's owner for a message from before encryption, and with
nobody for an encrypted one, unless somebody reported it.

**Reporting** shows the text to the server's administrators, and says so, with a reason if the person likes. A message's
files are shown too, where the server can (`moderation.report_files.v1`). The server checks the signature before it takes
the report.

**Pins** are for everybody to find a message again (`messages.pins.v1`), by whoever looks after messages, 50 in a channel.
The server knows which is pinned and never what it says.

## Writing

**Mentions** are inside the encryption, by member and place. The server is told nothing, so a push cannot say "mentioned
you", and there is no `@everyone`. Typing `@` offers up to six members, those who are there first. A mention shows the
name that member goes by now, not what was typed.

**Typing** is told every four seconds at most and shown for six ([settings](settings.md#chat) can turn it off).

**What is written and not sent** is kept for each channel while the app runs.

## Disappearing messages

A channel can have its messages go after a day, a week or four weeks (`messages.disappearing.v1`). In a direct channel
both can say so, elsewhere whoever looks after messages. It counts for messages sent from then on, each with its own time.
The dialog says that people can still copy one.

Nobody is told when a message goes. Each device goes by its own clock: the conversation leaves it out, and the
[janitor](../crates/raindrop_core/src/messages/janitor.rs) erases it from the store within a minute. It also erases what
is older than the person keeps ([settings](settings.md#chat)).

## Searching

The server cannot read messages, so search runs here, over what this device has read, in the encrypted store
([`search.rs`](../crates/raindrop_core/src/chat/search.rs)). What was read since is indexed right before each search, so
nothing runs in between.

- Every word has to match a word or its beginning, whatever its case or accents. Names of files count too. The newest is
  first.
- What was deleted or edited away is not found.
- Cmd+F or Ctrl+F opens it, in this channel or in all.
- A message that was deleted while this device was away is still found until its page is seen again.
