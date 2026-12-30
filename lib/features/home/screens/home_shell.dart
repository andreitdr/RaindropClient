import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/layout/layout_controller.dart';
import '../../../core/layout/layout_row.dart';
import '../../../core/layout/layout_scope.dart';
import '../../../core/layout/layout_slot.dart';
import '../../../core/models/server_profile.dart';
import '../../../core/network/e2ee_api.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/adaptive.dart';
import '../../../core/widgets/pane_sheet.dart';
import '../../../core/widgets/panel.dart';
import '../../channels/controllers/channels_controller.dart';
import '../../channels/controllers/selected_channel_controller.dart';
import '../../channels/models/channel.dart';
import '../../channels/widgets/channel_sidebar.dart';
import '../../chat/widgets/chat_view.dart';
import '../../security/controllers/device_setup_controller.dart';
import '../../security/controllers/recovery_watch.dart';
import '../../security/widgets/encryption_setup_pane.dart';
import '../../security/widgets/recovery_alert.dart';
import '../../identity/controllers/identity_controller.dart';
import '../../identity/screens/identity_unreadable_screen.dart';
import '../../identity/screens/welcome_screen.dart';
import '../../identity/widgets/device_sync_widgets.dart';
import '../../identity/widgets/lock_gate.dart';
import '../../identity/widgets/vault_questions.dart';
import '../../members/controllers/members_controller.dart';
import '../../members/widgets/member_list.dart';
import '../../onboarding/screens/connect_server_screen.dart';
import '../../servers/widgets/sign_in_pane.dart';
import '../../servers/controllers/servers_controller.dart';
import '../../servers/controllers/session_controller.dart';
import '../../servers/widgets/server_rail.dart';
import '../../servers/widgets/server_unreachable_pane.dart';
import '../../voice/controllers/voice_call_controller.dart';
import '../../voice/widgets/voice_channel_view.dart';
import '../../voice/widgets/voice_controls.dart';
import '../layout/main_layout.dart';
import '../layout/main_layout_ids.dart';

/// The app's main window once at least one server is connected: a
/// responsive row of panes (server rail, channel list, chat, optional member
/// list) that collapses to a single pane with a drawer on narrow/mobile
/// widths. The conversation is a sheet ([PaneSheet]) on the ground the other
/// panes share.
///
/// The row's order, widths and toolbar buttons come from the saved layout
/// (`layoutConfigProvider`); see [MainView].
class HomeShell extends ConsumerWidget {
  const HomeShell({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Nothing is shown, and nothing signs in, before this device has the
    // person's identity and they have unlocked it.
    final identity = ref.watch(identityProvider);
    if (identity.isLoading && !identity.hasValue) {
      return const Scaffold(body: Center(child: AdaptiveActivityIndicator()));
    }
    // Not the welcome screen: making an identity there would replace the one
    // that could not be read.
    if (identity.hasError && !identity.hasValue) {
      return IdentityUnreadableScreen(error: identity.error!);
    }
    if (identity.valueOrNull == null) return const WelcomeScreen();

    return LockGate(
      child: LayoutScope(
        config: ref.watch(layoutConfigProvider),
        buttons: mainLayoutButtons,
        child: const HistoryArriving(child: VaultQuestions(child: MainView())),
      ),
    );
  }
}

/// The main view itself, arranged by the nearest [LayoutScope]: the saved
/// layout under [HomeShell], or the draft in the layout editor, which shows
/// this same view as its live preview.
class MainView extends ConsumerWidget {
  const MainView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final servers = ref.watch(serversControllerProvider);
    if (servers.isEmpty) return const ConnectServerScreen();

    final activeId = ref.watch(activeServerIdProvider) ?? servers.first.id;
    final sessionAsync = ref.watch(serverSessionProvider(activeId));

    final profile = servers.firstWhere(
      (s) => s.id == activeId,
      orElse: () => servers.first,
    );

    return sessionAsync.when(
      loading: () =>
          const Scaffold(body: Center(child: AdaptiveActivityIndicator())),
      // Kept in the usual layout, rail included, so another server can still
      // be picked — or this one removed — while this one is unreachable.
      error: (err, _) => _SignedOutLayout(
        profile: profile,
        content: ServerUnreachablePane(profile: profile, error: err),
      ),
      data: (session) {
        if (session == null) {
          return _SignedOutLayout(
            profile: profile,
            content: SignInPane(profile: profile),
          );
        }
        return _ShellLayout(session: session);
      },
    );
  }
}

/// The shell as it looks with no usable session for the active server: the
/// server rail stays in place so the app always opens on its usual layout,
/// and [content] — the login form, or why the server could not be reached —
/// takes the chat pane.
class _SignedOutLayout extends StatelessWidget {
  const _SignedOutLayout({required this.profile, required this.content});

  final ServerProfile profile;
  final Widget content;

  @override
  Widget build(BuildContext context) {
    // In the layout editor the panes this state has no content for still
    // show, as placeholders, so they can be arranged too.
    final editing = LayoutScope.isEditing(context);
    return Scaffold(
      body: LayoutRow(
        paneBuilder: (context, pane) => switch (pane.id) {
          MainPanes.servers => ServerRail(activeServerId: profile.id),
          MainPanes.content => PaneSheet(child: content),
          _ when editing && mainPaneLabels.containsKey(pane.id) =>
            PanePlaceholder(label: mainPaneLabels[pane.id]!),
          _ => null,
        },
      ),
    );
  }
}

/// A pane the layout editor has nothing live to show in: its name, on the
/// pane's usual colour.
class PanePlaceholder extends StatelessWidget {
  const PanePlaceholder({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Panel(
      color: context.surfaces.sidebar,
      child: Center(
        child: Text(
          label,
          style: theme.textTheme.titleMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

class _ShellLayout extends ConsumerStatefulWidget {
  const _ShellLayout({required this.session});

  final ServerSession session;

  @override
  ConsumerState<_ShellLayout> createState() => _ShellLayoutState();
}

class _ShellLayoutState extends ConsumerState<_ShellLayout> {
  final _scaffoldKey = GlobalKey<ScaffoldState>();

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final serverId = session.profile.id;
    final channels = ref.watch(channelsProvider(serverId)).valueOrNull;
    // The stored selection is only ever a user's *choice* — it can point at
    // another server's channel, or one that has since been deleted — so the
    // channel to render is resolved against what this server actually has.
    final channel = resolveChannel(
      channels ?? const [],
      ref.watch(selectedChannelIdProvider),
    );

    // This device's encryption setup. While it cannot take part yet, the
    // setup pane takes the chat pane.
    final setup = ref.watch(deviceSetupProvider(serverId)).valueOrNull;

    // The layout editor shows this view too, over the real one: only the
    // real one reacts, so nothing is shown twice.
    final scope = LayoutScope.maybeOf(context)!;
    final editing = scope.editing != null;
    if (!editing) {
      // A call that ended without this client hanging up says why, once.
      ref.listen(voiceCallProvider.select((call) => call.notice), (_, notice) {
        if (notice == null) return;
        ScaffoldMessenger.maybeOf(context)
            ?.showSnackBar(SnackBar(content: Text(notice)));
        ref.read(voiceCallProvider.notifier).dismissNotice();
      });
      // A device waiting to join the person's account without an
      // authenticator code: asked about at once, on whichever server.
      ref.listen(
        pendingRecoveriesProvider(serverId),
        (_, waits) => askAboutRecoveries(context, ref, [
          for (final recovery in waits.valueOrNull ?? const <PendingRecovery>[])
            (server: session.profile, recovery: recovery),
        ]),
      );
    }
    final membersRevealed = ref.watch(
      revealedPanesProvider.select((s) => s.contains(MainPanes.members)),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final isNarrow = width < 680;

        // The member list shows when the chat keeps at least
        // kMinContentWidth beside it; otherwise it folds behind the Members
        // button (wherever the layout put it). The editor always shows it.
        final layout = scope.config;
        final members = layout.pane(MainPanes.members);
        final othersWidth = layout.panes
            .where(
              (p) =>
                  p.visible &&
                  p.id != MainPanes.members &&
                  mainPaneLabels.containsKey(p.id),
            )
            .fold(0.0, (sum, p) => sum + (p.width ?? 0));
        // A member list hidden in the layout never folds: there is nothing
        // for the button to show.
        final membersOn = members != null && members.visible;
        final membersFit =
            !membersOn ||
            width - othersWidth - (members.width ?? 0) >= kMinContentWidth;
        // Under the narrow layout the member list is never in the row: it is
        // the right-hand drawer, which the same button opens.
        final collapsed = {
          if (!editing && membersOn && (isNarrow || !membersFit))
            MainPanes.members,
        };

        final menuButton = isNarrow
            ? IconButton(
                icon: const Icon(Icons.menu),
                onPressed: () => _scaffoldKey.currentState?.openDrawer(),
              )
            : null;

        const trailingActions = <Widget>[LayoutSlot(MainSlots.topBar)];

        final Widget channelPane = switch (channel) {
          null => _NoChannelSelected(
            loading: channels == null,
            onlyDirect: channels?.isNotEmpty ?? false,
            leading: menuButton,
            trailingActions: trailingActions,
          ),
          Channel(type: ChannelType.voice) => VoiceChannelView(
            serverId: serverId,
            channel: channel,
            leading: menuButton,
            trailingActions: trailingActions,
          ),
          _ => ChatView(
            serverId: serverId,
            channel: channel,
            leading: menuButton,
            trailingActions: trailingActions,
          ),
        };

        final Widget chat = switch (setup) {
          DeviceSetupReplaced() => EncryptionSetupPane(
            serverId: serverId,
            state: setup,
            leading: menuButton,
          ),
          _ => channelPane,
        };

        if (isNarrow) {
          // The member list is the right-hand drawer here — opened by the
          // Members button or a swipe in from the right edge — unless the
          // layout hides it, as the wide layout would.
          final drawerWidth = (width * 0.85).clamp(0.0, 320.0);
          final membersDrawer = collapsed.contains(MainPanes.members)
              ? Drawer(
                  width: drawerWidth,
                  child: MemberList(
                    serverId: serverId,
                    currentUserId: session.currentUser.userId,
                    width: drawerWidth,
                    inEndDrawer: true,
                  ),
                )
              : null;
          return scope.withCollapsed(
            collapsed,
            child: _KeepRosterWarm(
              serverId: membersDrawer == null ? null : serverId,
              child: Scaffold(
                key: _scaffoldKey,
                // On a phone the sheet is the whole screen.
                backgroundColor: context.surfaces.chat,
                endDrawer: membersDrawer,
                drawer: Drawer(
                  // As wide as on the desktop, short of the whole screen: a
                  // strip of the chat stays visible to tap the drawer shut.
                  width: math.min(76 + kChannelsDefaultWidth, width - 56),
                  child: Row(
                    children: [
                      ServerRail(activeServerId: session.profile.id),
                      ChannelSidebar(
                        server: session.profile,
                        currentUser: session.currentUser,
                      ),
                    ],
                  ),
                ),
                // The sidebar — and the call controls in it — lives in the
                // drawer here, so a call in progress gets a bar of its own.
                body: SafeArea(
                  child: Column(
                    children: [
                      const VoiceConnectionBar(compact: true),
                      Expanded(child: chat),
                    ],
                  ),
                ),
              ),
            ),
          );
        }

        return scope.withCollapsed(
          collapsed,
          child: Scaffold(
            body: LayoutRow(
              omit: {
                if (collapsed.contains(MainPanes.members) && !membersRevealed)
                  MainPanes.members,
              },
              paneBuilder: (context, pane) => switch (pane.id) {
                MainPanes.servers => ServerRail(
                  activeServerId: session.profile.id,
                ),
                MainPanes.channels => ChannelSidebar(
                  server: session.profile,
                  currentUser: session.currentUser,
                  width: pane.width!,
                ),
                MainPanes.content => PaneSheet(child: chat),
                MainPanes.members => MemberList(
                  serverId: serverId,
                  currentUserId: session.currentUser.userId,
                  width: pane.width!,
                ),
                _ => null,
              },
            ),
          ),
        );
      },
    );
  }
}

/// Keeps [serverId]'s roster loaded and following the event stream while
/// [child] is on screen, without rebuilding anything when it changes.
///
/// The narrow layout's member list lives in a drawer, which exists only while
/// it is open; [membersProvider] is auto-disposing, so without this every
/// open would start from a spinner and read the whole roster again. Null
/// keeps nothing alive (the layout hides the member list).
class _KeepRosterWarm extends ConsumerWidget {
  const _KeepRosterWarm({required this.serverId, required this.child});

  final String? serverId;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = serverId;
    if (id != null) ref.listen(membersProvider(id), (_, _) {});
    return child;
  }
}

/// What the chat pane shows before there is a channel to show: the server's
/// channel list is still loading, or it came back empty.
class _NoChannelSelected extends StatelessWidget {
  const _NoChannelSelected({
    required this.loading,
    this.onlyDirect = false,
    this.leading,
    this.trailingActions = const [],
  });

  final bool loading;

  /// The server has no channels, only direct messages, which are not opened
  /// until chosen.
  final bool onlyDirect;
  final Widget? leading;
  final List<Widget> trailingActions;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      children: [
        SafeArea(
          bottom: false,
          left: false,
          right: false,
          child: SizedBox(
            height: 52,
            child: Row(
              children: [
                ?leading,
                const Spacer(),
                ...trailingActions,
                const SizedBox(width: 8),
              ],
            ),
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: Center(
            child: loading
                ? const AdaptiveActivityIndicator()
                : Padding(
                    padding: const EdgeInsets.all(32),
                    child: Text(
                      onlyDirect
                          ? 'There are no channels on this server yet. Your '
                                'direct messages are in the list.'
                          : 'There are no channels on this server yet.',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodyMedium
                          ?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                  ),
          ),
        ),
      ],
    );
  }
}
