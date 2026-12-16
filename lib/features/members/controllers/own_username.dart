import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_exception.dart';
import '../../servers/controllers/session_controller.dart';
import '../../servers/controllers/user_lookup.dart';
import 'members_controller.dart';

/// The signed-in person's username on a server as it is now, or null when
/// not signed in there.
///
/// `ServerSession.currentUser` has the name as it was when the session
/// opened. Replacing the session to update it would rebuild everything that
/// follows the session (chat, the call, channel groups, the event stream),
/// so a rename, from here or from another device, is read through
/// [userLookupProvider] instead.
final ownUsernameProvider =
    NotifierProvider.family<OwnUsernameController, String?, String>(
      OwnUsernameController.new,
    );

class OwnUsernameController extends FamilyNotifier<String?, String> {
  /// What [change] last set, for when the name cannot be looked up again
  /// afterwards: the session's own copy is out of date by then.
  String? _changedTo;

  @override
  String? build(String serverId) {
    final user = ref
        .watch(serverSessionProvider(serverId))
        .valueOrNull
        ?.currentUser;
    if (user == null) {
      _changedTo = null;
      return null;
    }
    final lookedUp = ref.watch(
      userLookupProvider((serverId: serverId, userId: user.userId))
          .select((found) => found.valueOrNull?.username),
    );
    return lookedUp ?? _changedTo ?? user.username;
  }

  /// By value: every lookup reads the same name into a new string, which the
  /// default, comparing by identity, would take for a change.
  @override
  bool updateShouldNotify(String? previous, String? next) => previous != next;

  /// Claims [username] instead of the current one
  /// (`UserService.ChangeUsername`). Throws the [ApiException] when the
  /// server refuses it.
  Future<void> change(String username) async {
    final session = ref.read(serverSessionProvider(arg)).valueOrNull;
    if (session == null) {
      throw const ApiException(
        0,
        'signed_out',
        'You are not signed in to this server.',
      );
    }
    final user = await session.usersApi.changeUsername(session.token, username);
    _changedTo = user.username;
    state = user.username;

    // `member.renamed` does this too, but only while the stream is up.
    ref
      ..invalidate(userLookupProvider((serverId: arg, userId: user.userId)))
      ..invalidate(membersProvider(arg));
  }
}
