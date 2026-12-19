// A signed-in app with made-up people in it, and nothing behind it: no server,
// no keys, no storage. For looking at the design and for laying it out at sizes
// (layout_test.dart, screenshots_test.dart).
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:raindrop_client/core/crypto/message_payload.dart';
import 'package:raindrop_client/core/layout/layout_controller.dart';
import 'package:raindrop_client/core/layout/layout_scope.dart';
import 'package:raindrop_client/core/models/server_profile.dart';
import 'package:raindrop_client/core/network/channels_api.dart';
import 'package:raindrop_client/core/network/e2ee_api.dart';
import 'package:raindrop_client/core/network/notifications_api.dart';
import 'package:raindrop_client/core/network/raindrop_channel.dart';
import 'package:raindrop_client/core/network/roles_api.dart';
import 'package:raindrop_client/core/network/users_api.dart';
import 'package:raindrop_client/core/network/voice_api.dart';
import 'package:raindrop_client/core/crypto/crypto_engine.dart';
import 'package:raindrop_client/core/voice/voice_engine.dart';
import 'package:raindrop_client/core/storage/app_prefs.dart';
import 'package:raindrop_client/core/theme/theme_controller.dart';
import 'package:raindrop_client/core/theme/theme_definition.dart';
import 'package:raindrop_client/features/channels/controllers/channels_controller.dart';
import 'package:raindrop_client/features/channels/controllers/selected_channel_controller.dart';
import 'package:raindrop_client/features/channels/models/channel.dart';
import 'package:raindrop_client/features/chat/controllers/chat_controller.dart';
import 'package:raindrop_client/features/chat/controllers/pins.dart';
import 'package:raindrop_client/features/chat/controllers/typing.dart';
import 'package:raindrop_client/features/chat/models/message.dart';
import 'package:raindrop_client/features/chat/models/message_updates.dart';
import 'package:raindrop_client/features/chat/widgets/disappearing.dart';
import 'package:raindrop_client/features/home/layout/main_layout.dart';
import 'package:raindrop_client/features/home/screens/home_shell.dart';
import 'package:raindrop_client/features/members/controllers/members_controller.dart';
import 'package:raindrop_client/features/members/controllers/profiles.dart';
import 'package:raindrop_client/features/members/controllers/reports_controller.dart';
import 'package:raindrop_client/features/members/models/member.dart';
import 'package:raindrop_client/features/notifications/controllers/notification_state.dart';
import 'package:raindrop_client/features/search/widgets/message_search_panel.dart';
import 'package:raindrop_client/features/security/controllers/device_setup_controller.dart';
import 'package:raindrop_client/features/security/controllers/identity_changes.dart';
import 'package:raindrop_client/features/security/controllers/recovery_watch.dart';
import 'package:raindrop_client/features/servers/controllers/server_permissions.dart';
import 'package:raindrop_client/features/servers/controllers/servers_controller.dart';
import 'package:raindrop_client/features/servers/controllers/session_controller.dart';
import 'package:raindrop_client/features/servers/controllers/user_lookup.dart';
import 'package:raindrop_client/features/voice/controllers/voice_call_controller.dart';
import 'package:raindrop_client/features/voice/controllers/voice_roster_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _people = {
  'user-0-andrei': 'andrei',
  'user-0-mara': 'mara',
  'user-0-ion': 'ion',
  'user-0-ilinca': 'ilinca',
  'user-0-tudor': 'tudor',
  'user-0-stefan': 'Ștefan',
  'user-0-zoe': 'zoe',
};

const _servers = [
  ServerProfile(
    id: 's1',
    host: 'rain.example',
    port: 5001,
    displayName: 'Casa noastră',
  ),
  ServerProfile(
    id: 's2',
    host: 'two.example',
    port: 5001,
    displayName: 'Weekend climbers',
  ),
  ServerProfile(
    id: 's3',
    host: 'three.example',
    port: 5001,
    displayName: 'Band',
  ),
];

Channel _text(String id, String name, {String? topic, String? category}) =>
    Channel(
      id: id,
      name: name,
      type: ChannelType.text,
      topic: topic,
      categoryId: category,
      canSendMessages: true,
      canRename: true,
      canDelete: true,
      canManageMessages: true,
      canAttachFiles: true,
    );

final _channels = [
  _text('general', 'general', topic: 'Anything that fits nowhere else'),
  _text('photos', 'photos'),
  _text('server-notes', 'server-notes'),
  const Channel(
    id: 'lounge',
    name: 'Lounge',
    type: ChannelType.voice,
    canConnect: true,
    canSpeak: true,
    canRename: true,
    canDelete: true,
  ),
  const Channel(
    id: 'focus',
    name: 'Quiet work',
    type: ChannelType.voice,
    canConnect: true,
    canSpeak: true,
  ),
  _text('trips', 'trips', category: 'c1'),
  _text('recipes', 'recipes', category: 'c1'),
  const Channel(
    id: 'dm',
    name: '',
    type: ChannelType.text,
    canSendMessages: true,
    participantIds: ['user-0-andrei', 'user-0-ilinca'],
  ),
];

class _Servers extends ServersController {
  @override
  List<ServerProfile> build() => _servers;
}

class _ActiveServer extends ActiveServerIdController {
  @override
  String? build() => 's1';
}

class _NoNetwork implements RaindropChannel {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('${invocation.memberName}');
}

class _Session extends ServerSessionController {
  @override
  Future<ServerSession?> build(String serverId) async => ServerSession(
    profile: _servers.firstWhere((s) => s.id == serverId),
    client: _NoNetwork(),
    token: '',
    currentUser: UserProfile(
      userId: 'user-0-andrei',
      username: 'andrei',
      state: 'active',
      createdAtUtc: DateTime.utc(2026),
    ),
  );
}

class _Channels extends ChannelsController {
  @override
  Future<List<Channel>> build(String arg) async => _channels;
}

class _Selected extends SelectedChannelController {
  _Selected(this.id);

  final String id;

  @override
  String? build() => id;
}

class _Members extends MembersController {
  @override
  Future<List<Member>> build(String arg) async => [
    for (final (index, MapEntry(:key, :value)) in _people.entries.indexed)
      Member(
        id: key,
        username: value,
        presence: index < 4 ? PresenceStatus.online : PresenceStatus.offline,
      ),
  ];
}

ChatUpdate _reaction(String message, String by, String emoji) => ChatUpdate(
  id: '$message$by$emoji',
  messageId: message,
  authorId: by,
  sentAt: DateTime.utc(2026, 12, 15, 17),
  kind: ChatUpdateKind.reaction,
  body: emoji,
);

ChatMessage _say(
  String id,
  String by,
  DateTime at,
  String text, {
  String? replyTo,
  List<ChatUpdate>? updates,
  List<MessageMention> mentions = const [],
  MessageStatus status = MessageStatus.sent,
  List<ChatAttachment> attachments = const [],
  MessageSecurity security = MessageSecurity.encrypted,
}) => ChatMessage(
  id: id,
  authorId: by,
  content: security == MessageSecurity.undecryptable ? null : text,
  sentAt: at,
  replyTo: replyTo,
  updates: updates,
  mentions: mentions,
  status: status,
  attachments: attachments,
  security: security,
);

List<ChatMessage> sampleMessages() {
  DateTime at(int day, int hour, int minute) =>
      DateTime(2026, 12, day, hour, minute).toUtc();
  return [
    _say(
      'm0',
      'user-0-ion',
      at(14, 21, 40),
      '',
      security: MessageSecurity.undecryptable,
    ),
    _say('m1', 'user-0-ilinca', at(14, 21, 52), 'Who still has the spare key?'),
    _say(
      'm2',
      'user-0-mara',
      at(15, 18, 2),
      'The server is back up.',
      updates: [
        _reaction('m2', 'user-0-ion', '+1'),
        _reaction('m2', 'user-0-andrei', '+1'),
      ],
    ),
    _say(
      'm3',
      'user-0-mara',
      at(15, 18, 3),
      'I moved everything to the new disk, so uploads should be quick again. '
          'If a photo from last week will not open, tell me which one and I '
          'will look for it on the old one before I wipe it.',
    ),
    _say(
      'm4',
      'user-0-mara',
      at(15, 18, 4),
      'Voice works too.',
      updates: [
        ChatUpdate(
          id: 'e1',
          messageId: 'm4',
          authorId: 'user-0-mara',
          sentAt: at(15, 18, 5),
          kind: ChatUpdateKind.edit,
          body: 'Voice works too, I tried it with Ștefan.',
        ),
      ],
    ),
    _say(
      'm5',
      'user-0-andrei',
      at(15, 18, 6),
      'Amazing, thank you!',
      replyTo: 'm2',
    ),
    _say(
      'm6',
      'user-0-ilinca',
      at(15, 18, 20),
      '@andrei are you home later? I found the key.',
      mentions: const [
        MessageMention(userId: 'user-0-andrei', start: 0, length: 7),
      ],
    ),
    _say('m7', 'user-0-andrei', at(15, 18, 22), 'From seven, yes'),
    _say(
      'm8',
      'user-0-andrei',
      at(15, 18, 22),
      'Ring twice, the bell is tired',
      status: MessageStatus.failed,
    ),
  ];
}

class _Chat extends ChatController {
  @override
  Future<ChatTimeline> build(ChatScope arg) async => arg.channelId == 'photos'
      ? const ChatTimeline(messages: [])
      : ChatTimeline(
          messages: [
            for (final m in sampleMessages())
              if (m.status == MessageStatus.sent) m,
          ],
          pending: [
            for (final m in sampleMessages())
              if (m.status != MessageStatus.sent) m,
          ],
        );
}

class _Typing extends TypingController {
  @override
  List<String> build(ChatScope arg) => const ['user-0-mara'];
}

class _Notifications extends NotificationStateController {
  @override
  ServerNotifications build(String arg) => ServerNotifications(
    supported: true,
    channels: {
      'server-notes': _unread('server-notes'),
      'dm': _unread('dm'),
      'recipes': ChannelNotificationState(
        channelId: 'recipes',
        readUpTo: const MessagePosition(seconds: 1, nanos: 0, messageId: 'w'),
        mute: const Mute(),
      ),
    },
  );

  static ChannelNotificationState _unread(String id) =>
      ChannelNotificationState(
        channelId: id,
        latest: const MessagePosition(seconds: 2, nanos: 0, messageId: 'x'),
        readUpTo: const MessagePosition(seconds: 1, nanos: 0, messageId: 'w'),
      );
}

VoiceParticipant _inCall(
  String userId, {
  bool muted = false,
  bool sharing = false,
}) => VoiceParticipant(
  channelId: 'lounge',
  userId: userId,
  selfMute: muted,
  selfDeaf: false,
  serverMute: false,
  suppressed: false,
  connected: true,
  joinedAtUtc: DateTime.utc(2026),
  screenShareOn: sharing,
);

class _Roster extends VoiceRosterController {
  @override
  Future<VoiceRoster> build(String arg) async => VoiceRoster(
    available: true,
    transport: 'livekit',
    maximumParticipants: 25,
    maximumCameraPublishers: 6,
    maximumScreenShares: 2,
    byChannel: {
      'lounge': [
        _inCall('user-0-mara'),
        _inCall('user-0-ilinca', muted: true),
        _inCall('user-0-ion', sharing: true),
        _inCall('user-0-andrei'),
      ],
    },
  );
}

class _Call extends VoiceCallController {
  _Call(this.inCall);

  final bool inCall;

  @override
  VoiceCallState build() => inCall
      ? const VoiceCallState(
          serverId: 's1',
          channelId: 'lounge',
          status: VoiceCallStatus.connected,
          speaking: {'user-0-mara'},
          encryption: VoiceEncryption.active,
          videoAvailable: true,
          screenSharingAvailable: true,
          screenShares: {'user-0-ion'},
        )
      : const VoiceCallState();
}

/// Loads the typeface and the icons, which tests otherwise draw as boxes.
Future<void> loadFonts() async {
  final manifest =
      jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
  for (final entry in manifest.cast<Map<String, dynamic>>()) {
    final loader = FontLoader(entry['family'] as String);
    for (final font in (entry['fonts'] as List).cast<Map<String, dynamic>>()) {
      loader.addFont(rootBundle.load(font['asset'] as String));
    }
    await loader.load();
  }
}

/// The app's main view, or [home] in its place, signed in as `andrei`.
Future<Widget> sampleApp({
  required AppThemeDefinition theme,
  required List<AppThemeDefinition> themes,
  Widget? home,
  String channelId = 'general',
  bool inCall = false,
  double textScale = 1,
  bool reduceMotion = false,
}) async {
  SharedPreferences.setMockInitialValues(const {});
  final prefs = AppPrefs(await SharedPreferences.getInstance());
  return ProviderScope(
    overrides: [
      appPrefsProvider.overrideWithValue(prefs),
      builtInThemesProvider.overrideWithValue(themes),
      layoutRulesProvider.overrideWithValue(mainLayoutRules),
      initialLayoutProvider.overrideWithValue(null),
      serversControllerProvider.overrideWith(_Servers.new),
      activeServerIdProvider.overrideWith(_ActiveServer.new),
      serverSessionProvider.overrideWith(_Session.new),
      serverInfoProvider.overrideWith(
        (ref, _) async => const ServerInfo(
          protocolVersion: '1',
          capabilities: [channelLayoutCapability],
        ),
      ),
      serverPermissionsProvider.overrideWith(_Permissions.new),
      openReportCountProvider.overrideWith(
        (ref, _) => (count: 3, hasMore: false),
      ),
      channelsProvider.overrideWith(_Channels.new),
      channelCategoriesProvider.overrideWith(
        (ref, _) => const [
          CategorySummary(categoryId: 'c1', name: 'Out and about', position: 0),
        ],
      ),
      selectedChannelIdProvider.overrideWith(() => _Selected(channelId)),
      membersProvider.overrideWith(_Members.new),
      userLookupProvider.overrideWith(
        (ref, who) async => PublicUserProfile(
          userId: who.userId,
          username: _people[who.userId] ?? who.userId,
          state: 'active',
        ),
      ),
      memberProfileProvider.overrideWith((ref, _) => null),
      chatProvider.overrideWith(_Chat.new),
      typingProvider.overrideWith(_Typing.new),
      pinsSupportedProvider.overrideWith((ref, _) => true),
      pinnedIdsProvider.overrideWith((ref, _) => {'m3'}),
      disappearingSupportedProvider.overrideWith((ref, _) => true),
      repliesProvider.overrideWith((ref, _) => true),
      messageUpdatesProvider.overrideWith((ref, _) => true),
      searchableServerProvider.overrideWithValue('s1'),
      canSearchProvider.overrideWith((ref, _) => true),
      notificationStateProvider.overrideWith(_Notifications.new),
      voiceRosterProvider.overrideWith(_Roster.new),
      voiceCallProvider.overrideWith(() => _Call(inCall)),
      deviceSetupProvider.overrideWith(_Setup.new),
      pendingRecoveriesProvider.overrideWith(_Recoveries.new),
      pendingIdentityChangesProvider.overrideWith(_IdentityChanges.new),
    ],
    child: MaterialApp.router(
      debugShowCheckedModeBanner: false,
      theme: theme.toThemeData(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(textScale),
          disableAnimations: reduceMotion,
        ),
        child: child!,
      ),
      routerConfig: GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) =>
                home ??
                LayoutScope(
                  config: mainDefaultLayout,
                  buttons: mainLayoutButtons,
                  child: const MainView(),
                ),
          ),
        ],
      ),
    ),
  );
}

class _Setup extends DeviceSetupController {
  @override
  Future<DeviceSetupState> build(String arg) async =>
      const DeviceSetupUnsupported();
}

class _Recoveries extends RecoveryWatch {
  @override
  Future<List<PendingRecovery>> build(String arg) async => const [];
}

class _IdentityChanges extends PendingIdentityChanges {
  @override
  Future<List<PendingIdentityChange>> build(String arg) async => const [];
}

class _Permissions extends ServerPermissionsController {
  @override
  Future<MyRoles?> build(String arg) async => const MyRoles(
    userId: 'user-0-andrei',
    permissions: ['create_channels', 'rename_channels'],
  );
}
