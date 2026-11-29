import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'servers_controller.dart';

/// The servers the person has opened since the app started, where they show
/// as online. Every other server the app follows only in the background, for
/// its notifications, on a hidden event stream: following a server is not
/// the same as being there.
///
/// Once opened, a server stays in the set for the rest of the run, which is
/// how presence behaved before the app followed servers it was not showing.
final openedServersProvider =
    NotifierProvider<OpenedServersController, Set<String>>(
      OpenedServersController.new,
    );

class OpenedServersController extends Notifier<Set<String>> {
  @override
  Set<String> build() {
    ref.listen<String?>(activeServerIdProvider, (_, next) {
      if (next != null && !state.contains(next)) state = {...state, next};
    });
    final active = ref.read(activeServerIdProvider);
    return {?active};
  }
}
