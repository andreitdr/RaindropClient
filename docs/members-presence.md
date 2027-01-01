# Members

Who is on a server, what they go by, and looking after them. The code is in
[`core/members`](../crates/raindrop_core/src/members), and the list in
[`members.rs`](../crates/raindrop_app/src/server/members.rs). The server's side is
[here](../../RaindropServer/docs/members.md).

## The list

It is read once and follows the [events](live-updates.md). Whoever is there comes first, each group by name whatever the
capitals, with the number of people in its heading. Others are dimmed and not hidden. A press on a member opens their card.
On Apple a line belongs to its group as well as to its member, because SwiftUI's lazy stack does not draw a line again that
moves from one group to another.

**Presence is a state** and is set, never toggled: the server says "online" again when a second device comes. A state that
this version does not know counts as offline, which claims nothing about anybody. A member is online while their app has a
stream open and answers, so one that was killed reads as offline about a minute later. The person themselves is only shown
as online where they [opened the server](live-updates.md#the-stream).

The list is beside the conversation where the window has room for all panes, and otherwise behind the *Members* button
([layout](layout.md)). Under 680 px it is pulled in from the right.

## Usernames

3 to 32 characters: letters, digits and `_ . -`, a letter or digit at either end, never two separators in a row. The server
decides, and its refusal shows in the dialog. Changing only capitals is allowed. The old name is free for anybody at once,
and the dialog says so.

## Profiles

A picture and a line about oneself, on each server (`members.profiles.v1`). Usernames stay the only names. The code is
[`profiles.rs`](../crates/raindrop_core/src/members/profiles.rs).

- **The picture** is the middle of what was chosen, 256 pixels square, as a JPEG of 60 KiB at most. Where and when it was
  taken does not go along.
- **The server cannot read it.** It is sealed under a key made from the person's root and the server's own key, so all of
  their devices have the same one.
- **Others learn the key from the person's messages.** Until somebody has read one, they see the first letter of the name.
- Profiles are only in memory, and fetched again at each start.

There is no new key when somebody is blocked: whoever once read a message goes on seeing changes to the profile.

## A member's card

Their picture and line, *Message* and *Block* ([direct messages](channels.md#direct-messages)), their
[roles](roles.md#giving-a-role), and for those who may:

- **Kick…**, for an hour, a day or seven days, or **Ban…**. The server decides who may be removed, and refuses for an owner
  or somebody with more rights.
- **Removed members and invites**, in the server's settings, lists who is out, with *Let back in*, and the invites that can
  still be used, with *Withdraw*. A new invite is good for a week and any number of people. Its code is shown once, as the
  server keeps only its hash.

What the person sees who was removed is in
[servers and sessions](servers-and-sessions.md#when-only-the-person-can-help).

## Reported messages

For a server's administrators, in its settings (`moderation.reports.v1`). How somebody reports is in
[messages](messages-chat.md#what-can-be-done-to-a-message).

- Open and closed reports, the newest first, kept current as others deal with them. A flag beside the server's name counts
  the open ones, as "50+" while there are more to read.
- Each shows who wrote it and where, the text, the reason, and who reported it.
- **Resolve…** and **Dismiss…** close it, with a note if one likes, and **Reopen** takes that back. *Jump to message*,
  *Delete message…*, *Kick author…* and *Ban author…* are there for those who may. None of them closes the report by
  itself: a question asks whether it is dealt with.
- **Files** are not fetched before *Show files* is pressed. They are shown like any other, with the same
  [check](attachments.md#what-a-file-really-is), under made-up names, since nothing proves what they were called. A week
  after the report is closed they cannot be opened any more.
