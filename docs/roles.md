# Roles

A role is a name and a set of permissions on one server. A member has roles, never permissions of their own, and may do
everything that any of their roles allows. The code is [`roles.rs`](../crates/raindrop_core/src/members/roles.rs), the
screens [`screens/roles.rs`](../crates/raindrop_app/src/screens/roles.rs), and the server's side is
[here](../../RaindropServer/docs/roles-and-permissions.md).

## The list of permissions comes from the server

Each version of a server knows its own permissions and names them, with a title, a line about each and a category. The
editor shows only those, never a list of this client's. So it also shows permissions that this client was never built with.
Names that the client itself asks about, such as `create_channels`, are in
[`permissions.rs`](../crates/raindrop_core/src/servers/permissions.rs).

Roles are read again on every event about them, as they change rarely and an old one is a wrong button.

## Who may change what

The client works out what the server would answer, so nothing is offered and then refused. The server checks again.

- It takes `manage_roles` to change any role. Everybody can read them.
- **Nobody hands out what they do not have.** A permission the person lacks cannot be switched, and a role that grants one is
  not theirs to change at all. A line at the top says why.
- **The owner's role** cannot be changed or deleted. Who has it can.
- **The everyone role** cannot be renamed, deleted or given. What it allows can be changed.
- A name has 64 characters at most.

Only what was changed is sent. A list of permissions that is empty is not the same as one that is absent: the first takes
all of them away.

## Giving a role

On the role, or on the member's card, which has a box for each role. Those that the person could not give or take are
greyed out.
