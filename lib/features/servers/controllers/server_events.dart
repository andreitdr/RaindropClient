import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/event_stream.dart';
import '../../../core/network/notifications_api.dart';
import 'server_presence.dart';
import 'session_controller.dart';

/// The live event stream for one connected server, open for as long as that
/// server has a session — whether or not any pane showing it is on screen, so
/// presence and unread state have something to follow. Null when not signed
/// in there.
///
/// It counts towards presence only once the person has opened the server this
/// run ([openedServersProvider]); until then it is hidden, there for the
/// server's notifications alone.
///
/// A new session (a fresh login, a changed token) is a new stream: the old
/// one's token is gone, and the server would close it anyway.
final serverEventsProvider = Provider.family<EventStream?, String>((
  ref,
  serverId,
) {
  final session = ref.watch(serverSessionProvider(serverId)).valueOrNull;
  if (session == null) return null;

  bool opened() => ref.read(openedServersProvider).contains(serverId);
  final stream = EventStream(session.client, session.token, visible: opened())
    ..start();

  // Hiding the stream later, or showing it without reconnecting, needs a
  // server that understands it.
  unawaited(
    ref.read(serverInfoProvider(serverId).future).then((info) {
      stream.presenceSupported =
          info?.capabilities.contains(notificationsCapability) ?? false;
      stream.setVisible(opened());
    }, onError: (_) {}),
  );
  ref.listen(openedServersProvider, (_, _) => stream.setVisible(opened()));

  // The server closes the stream when the session behind it ends — logged out
  // or revoked elsewhere. Re-resolving the session is what routes the shell to
  // the reauth prompt: it re-checks the token and finds it gone.
  final statuses = stream.statusChanges.listen((status) {
    if (status == EventStreamStatus.sessionEnded) {
      ref.invalidate(serverSessionProvider(serverId));
    }
  });

  // Back from the background — a phone unlocked, a laptop woken — anything
  // could have changed while the app was not looking, even if the stream
  // survived. A fresh `ready` is every feature's cue to re-read.
  final lifecycle = AppLifecycleListener(onResume: stream.resubscribe);

  ref.onDispose(() {
    lifecycle.dispose();
    unawaited(statuses.cancel());
    unawaited(stream.close());
  });
  return stream;
});
