// Replacing an identity after a device is stolen while unlocked, against a
// live RaindropServer with the real Rust core: an owner and a thief who share
// a root, a contact, and the owner's other device.
//
//   RAINDROP_TEST_SERVER=localhost:5097 flutter test test/integration/identity_replacement_test.dart
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/core/crypto/crypto_engine.dart';
import 'package:raindrop_client/core/crypto/identity_crypto.dart';
import 'package:raindrop_client/core/crypto/message_payload.dart';
import 'package:raindrop_client/core/crypto/mls_crypto_engine.dart';
import 'package:raindrop_client/core/crypto/totp.dart';
import 'package:raindrop_client/core/models/server_profile.dart';
import 'package:raindrop_client/core/network/api_exception.dart';
import 'package:raindrop_client/core/network/channels_api.dart';
import 'package:raindrop_client/core/network/e2ee_api.dart';
import 'package:raindrop_client/core/network/members_api.dart';
import 'package:raindrop_client/core/network/raindrop_channel.dart';
import 'package:raindrop_client/core/network/text_messages_api.dart';
import 'package:raindrop_client/core/network/users_api.dart';
import 'package:raindrop_client/core/storage/app_prefs.dart';
import 'package:raindrop_client/core/storage/identity_store.dart';
import 'package:raindrop_client/core/storage/secure_store.dart';
import 'package:raindrop_client/core/theme/theme_controller.dart';
import 'package:raindrop_client/features/identity/controllers/cloud_backup.dart';
import 'package:raindrop_client/features/identity/controllers/identity_replacement.dart';
import 'package:raindrop_client/features/identity/controllers/vault_sync.dart';
import 'package:raindrop_client/features/identity/device_sign_in.dart';
import 'package:raindrop_client/features/identity/identity_replacer.dart';
import 'package:raindrop_client/features/identity/models/identity_replacement.dart';
import 'package:raindrop_client/features/identity/models/vault.dart';
import 'package:raindrop_client/features/identity/recovery_authority.dart';
import 'package:raindrop_client/features/members/models/member_profile.dart';
import 'package:raindrop_client/features/security/controllers/channel_groups.dart';
import 'package:raindrop_client/features/security/controllers/device_setup_controller.dart';
import 'package:raindrop_client/features/servers/controllers/session_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import 'support/sign_up.dart';

typedef _Person = ({ClientIdentity identity, String words});

Matcher _refusedWith(String code) =>
    throwsA(isA<ApiException>().having((e) => e.code, 'code', code));

/// Loses the answer to the first replacement the server accepts.
class _LosesAnswer extends UsersApi {
  _LosesAnswer(super.channel);

  bool lost = false;

  @override
  Future<SessionResult> completeAuth({
    required String userId,
    required String deviceId,
    required Uint8List nonce,
    required Uint8List signature,
    Uint8List? certificate,
    String? username,
    String? authenticatorCode,
    String? claimCode,
    String? inviteCode,
    ({Uint8List signature, RecoveryAuthority next})? replacement,
  }) async {
    final result = await super.completeAuth(
      userId: userId,
      deviceId: deviceId,
      nonce: nonce,
      signature: signature,
      certificate: certificate,
      username: username,
      authenticatorCode: authenticatorCode,
      claimCode: claimCode,
      inviteCode: inviteCode,
      replacement: replacement,
    );
    if (replacement != null && !lost) {
      lost = true;
      throw const ApiException(0, 'network_error', 'the answer was lost');
    }
    return result;
  }
}

void main() {
  late Directory dir;
  late RaindropChannel client;
  late UsersApi users;
  late E2eeApi api;
  late MembersApi members;
  late TextMessagesApi messages;
  late ChannelsApi channels;
  late ServerInfo info;
  late Uint8List serverKey;

  setUpAll(() async {
    if (integrationSkip != null) return;
    await loadCrypto();
    final parts = testServer!.split(':');
    client = RaindropChannel.forServer(
      host: parts[0],
      port: int.parse(parts[1]),
    );
    users = UsersApi(client);
    api = E2eeApi(client);
    members = MembersApi(client);
    messages = TextMessagesApi(client);
    channels = ChannelsApi(client);
    info = await users.serverInfo();
    serverKey = info.identityKey!;
    dir = Directory.systemTemp.createTempSync('raindrop_replacement');
  });
  tearDownAll(() {
    if (integrationSkip == null) dir.deleteSync(recursive: true);
  });

  var stores = 0;
  Future<MlsCryptoEngine> engine() => MlsCryptoEngine.open(
    path: '${dir.path}/device-${stores++}.db',
    key: Uint8List(32)..fillRange(0, 32, stores),
  );

  Future<_Person> person({bool authenticator = false}) async {
    final recovery = await IdentityCrypto.newRecoveryKey();
    return (
      identity: ClientIdentity(
        root: await IdentityCrypto.newRoot(),
        recoverySeed: recovery.seed,
        recoveryRecipient: recovery.recipient,
        authenticatorSecret: authenticator ? Totp.newSecret() : null,
      ),
      words: recovery.words,
    );
  }

  Future<SessionResult> signIn(
    MlsCryptoEngine device,
    ClientIdentity identity, {
    String? accountId,
    String? username,
  }) => signInWithDevice(
    api: users,
    engine: device,
    identity: identity,
    serverKey: serverKey,
    accountId: accountId,
    username: username,
  );

  Future<void> guard(
    MlsCryptoEngine device,
    ClientIdentity identity,
    String token,
  ) async => ensureRecoveryAuthority(
    api: api,
    token: token,
    capabilities: info.capabilities,
    identity: identity,
    device: (await device.device())!,
    serverKey: serverKey,
  );

  Future<void> enroll(String token, Uint8List secret) =>
      api.enrollAuthenticator(token, secret: secret, code: Totp.code(secret));

  IdentityReplacement replacing(
    String accountId,
    _Person old,
    _Person next, {
    String? words,
    bool knowsRoot = true,
  }) => IdentityReplacement(
    next: next.identity,
    servers: {accountId: ReplacementStatus.pending},
    words: [words ?? old.words],
    oldRoot: knowsRoot ? old.identity.root : null,
    oldAuthenticator: old.identity.authenticatorSecret,
    backupCodes: Totp.newBackupCodes(),
  );

  Future<({ReplacementStatus status, SessionResult? session, bool enrolled})>
  replace(
    MlsCryptoEngine device,
    IdentityReplacement replacement, {
    UsersApi? through,
  }) => replaceIdentityOnServer(
    users: through ?? users,
    e2ee: api,
    members: members,
    engine: device,
    replacement: replacement,
    serverKey: serverKey,
    accountId: replacement.servers.keys.single,
  );

  Future<ChannelGroups> groups(MlsCryptoEngine device, String token) async {
    final keys = (await device.device())!;
    final made = ChannelGroups(
      engine: device,
      api: api,
      token: token,
      self: DeviceRef(userId: keys.userId, deviceId: keys.deviceId),
    );
    await made.topUpKeyPackages();
    return made;
  }

  test(
    'the owner keeps the account, the thief loses it, and everybody else '
    'carries on',
    () async {
      final alice = await person(authenticator: true);
      final phone = await engine();
      final username = freshName('alice');
      final before = await signIn(phone, alice.identity, username: username);
      final accountId = before.user.userId;
      await guard(phone, alice.identity, before.token);
      await enroll(before.token, alice.identity.authenticatorSecret!);
      await members.setProfile(
        before.token,
        await IdentityCrypto.sealProfile(
          key: await IdentityCrypto.profileKey(alice.identity.root, serverKey),
          userId: accountId,
          plaintext: const MemberProfile(about: 'Here for the rain.').encode(),
        ),
      );

      // Her laptop, and the tablet that is stolen unlocked: all paired.
      final laptop = await engine();
      final laptopBefore = await signIn(laptop, alice.identity);
      final tablet = await engine();
      final stolen = await signIn(tablet, alice.identity);

      final bobDevice = await engine();
      final bob = await signUp(users, bobDevice, username: freshName('bob'));

      final aliceGroups = await groups(phone, before.token);
      final laptopGroups = await groups(laptop, laptopBefore.token);
      final bobGroups = await groups(bobDevice, bob.token);
      final channel = (await channels.openDirect(
        before.token,
        userId: bob.user.userId,
      )).channelId;

      Future<({ChannelMessage message, Uint8List sealed})> send(
        ChannelGroups from,
        String token,
        String text,
      ) async {
        final sealed = await from.encrypt(
          channel,
          MessagePayload.text(
            text,
            clientMessageId: const Uuid().v4(),
          ).encode(),
        );
        return (
          message: await messages.sendEncrypted(
            token,
            channelId: channel,
            message: sealed,
          ),
          sealed: sealed,
        );
      }

      await aliceGroups.ensureJoined(channel);
      await laptopGroups.ensureJoined(channel);
      await bobGroups.ensureJoined(channel);
      await send(aliceGroups, before.token, 'before');

      // A channel nobody touches until the end, with the stolen tablet in it.
      final carolDevice = await engine();
      final carol = await signUp(
        users,
        carolDevice,
        username: freshName('carol'),
      );
      final quiet = (await channels.openDirect(
        before.token,
        userId: carol.user.userId,
      )).channelId;
      final tabletGroups = await groups(tablet, stolen.token);
      await aliceGroups.ensureJoined(quiet);
      await tabletGroups.ensureJoined(quiet);

      final next = await person(authenticator: true);
      final replacement = replacing(accountId, alice, next);
      final outcome = await replace(phone, replacement);
      expect(outcome.status, ReplacementStatus.done);
      final after = outcome.session!;
      expect(after.user.userId, accountId);
      expect(after.user.username, username);

      // The thief: the session is over, the device is off the account, and
      // the old root makes no new one.
      await expectLater(
        users.me(stolen.token),
        _refusedWith('invalid_session'),
      );
      await expectLater(
        signIn(tablet, alice.identity),
        _refusedWith('identity_mismatch'),
      );
      await expectLater(
        signIn(await engine(), alice.identity),
        _refusedWith('identity_mismatch'),
      );

      // What the account carries over.
      expect((await api.authenticatorStatus(after.token)).enabled, isTrue);
      final profile = (await members.profiles(after.token, [accountId])).single;
      expect(
        MemberProfile.tryDecode(
          await IdentityCrypto.openProfile(
            key: await IdentityCrypto.profileKey(next.identity.root, serverKey),
            userId: accountId,
            blob: profile.sealed,
          ),
        )!.about,
        'Here for the rain.',
      );

      // Her phone gets back into the channel by itself, with none of her old
      // devices left in it.
      final newGroups = await groups(phone, after.token);
      await newGroups.ensureJoined(channel);
      final group = groupIdForChannel(
        channel,
        await api.groupGeneration(after.token, channel),
      );
      expect(await phone.retiredMembers(group), isEmpty);
      expect(
        (await phone.members(group)).where((m) => m.userId == accountId),
        hasLength(1),
      );

      // Bob is told, with the server's reason, and nothing is accepted for him.
      final listed = (await api.listDevices(bob.token, [accountId])).single;
      expect(listed.identityResetReason, IdentityResetReason.recoveryWords);
      expect(listed.identityResetAt, isNotNull);
      try {
        await bobGroups.catchUp(channel);
        await bobGroups.ensureJoined(channel);
      } on CryptoException catch (e) {
        expect(e.kind, CryptoErrorKind.identityChanged);
      }
      final change = (await bobGroups.pendingIdentityChanges()).single;
      expect(change.userId, accountId);
      expect(change.presentedKey, listed.identityKey);
      await bobGroups.acceptChangedIdentity(accountId, change.presentedKey);

      Future<void> carries(
        ChannelGroups from,
        String fromToken,
        ChannelGroups to,
        String text,
      ) async {
        await from.ensureJoined(channel);
        await to.ensureJoined(channel);
        final sent = await send(from, fromToken, text);
        await to.catchUp(channel);
        final read = await to.decrypt(
          channelId: channel,
          messageId: sent.message.messageId,
          sentAt: sent.message.sentAtUtc,
          ciphertext: sent.sealed,
          epoch: sent.message.epoch!,
          authorId: sent.message.authorId,
          senderDeviceId: sent.message.senderDeviceId,
        );
        expect(MessagePayload.tryDecode(read!)!.body, text);
      }

      await carries(newGroups, after.token, bobGroups, 'it is still me');
      await carries(bobGroups, bob.token, newGroups, 'I know');

      // A phone paired only now knows nothing of the old key: its owner is
      // still not asked about it, and the tablet is out before it can send.
      final newPhone = await engine();
      final paired = await signIn(
        newPhone,
        next.identity,
        accountId: accountId,
      );
      final pairedGroups = await groups(newPhone, paired.token);
      await pairedGroups.ensureJoined(quiet);
      expect(await pairedGroups.pendingIdentityChanges(), isEmpty);
      final quietGroup = groupIdForChannel(
        quiet,
        await api.groupGeneration(paired.token, quiet),
      );
      expect(await newPhone.retiredMembers(quietGroup), isEmpty);
      expect(
        (await newPhone.members(quietGroup))
            .where((m) => m.userId == accountId),
        hasLength(1),
      );

      // The laptop is out too, until it is paired again: then it has the new
      // root, and its store with everything in it is the same one.
      await expectLater(
        signIn(laptop, alice.identity),
        _refusedWith('identity_mismatch'),
      );
      final again = await signIn(laptop, next.identity, accountId: accountId);
      expect(again.user.userId, accountId);
      expect(
        (await laptop.device())!.userIdentityKey,
        (await phone.device())!.userIdentityKey,
      );
    },
    skip: integrationSkip,
    timeout: const Timeout(Duration(minutes: 3)),
  );

  test('a lost answer is settled by the next try', () async {
    final alice = await person();
    final phone = await engine();
    final before = await signIn(
      phone,
      alice.identity,
      username: freshName('lost'),
    );
    await guard(phone, alice.identity, before.token);
    final replacement = replacing(before.user.userId, alice, await person());

    await expectLater(
      replace(phone, replacement, through: _LosesAnswer(client)),
      _refusedWith('network_error'),
    );
    final outcome = await replace(phone, replacement);
    expect(outcome.status, ReplacementStatus.done);
    // Doing it once more, as after a close before it was written down, is
    // only a sign-in.
    expect((await replace(phone, replacement)).status, ReplacementStatus.done);
  }, skip: integrationSkip);

  test('an account with no authority gets one on the way', () async {
    final alice = await person();
    final phone = await engine();
    final before = await signIn(
      phone,
      alice.identity,
      username: freshName('none'),
    );
    final outcome = await replace(
      phone,
      replacing(before.user.userId, alice, await person()),
    );
    expect(outcome.status, ReplacementStatus.done);
  }, skip: integrationSkip);

  test(
    'a thief who changed the authenticator and threw the owner out does '
    'not keep them out',
    () async {
      final alice = await person(authenticator: true);
      final phone = await engine();
      final before = await signIn(
        phone,
        alice.identity,
        username: freshName('thrown'),
      );
      final accountId = before.user.userId;
      await guard(phone, alice.identity, before.token);
      await enroll(before.token, alice.identity.authenticatorSecret!);

      final thief = await engine();
      final stolen = await signIn(thief, alice.identity);
      await enroll(stolen.token, Totp.newSecret());
      await api.revokeDevice(stolen.token, (await phone.device())!.deviceId);

      final next = await person(authenticator: true);
      final outcome = await replace(phone, replacing(accountId, alice, next));
      expect(outcome.status, ReplacementStatus.done);
      await expectLater(
        users.me(stolen.token),
        _refusedWith('invalid_session'),
      );
    },
    skip: integrationSkip,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  // No code here: for 30 days after an account's first authenticator the
  // server takes the words alone, since a thief may be who set it up. That a
  // code is asked for otherwise is the server's own test, which can move the
  // clock.
  test('with no device left the words are enough, even without the old '
      'root', () async {
    final alice = await person();
    final phone = await engine();
    final before = await signIn(
      phone,
      alice.identity,
      username: freshName('bare'),
    );
    await guard(phone, alice.identity, before.token);

    final fresh = await engine();
    final outcome = await replace(
      fresh,
      replacing(before.user.userId, alice, await person(), knowsRoot: false),
    );
    expect(outcome.status, ReplacementStatus.done);
    await expectLater(users.me(before.token), _refusedWith('invalid_session'));
  }, skip: integrationSkip);

  test('words that do not guard the account are refused, and change '
      'nothing', () async {
    final alice = await person();
    final phone = await engine();
    final before = await signIn(
      phone,
      alice.identity,
      username: freshName('wrong'),
    );
    await guard(phone, alice.identity, before.token);
    final other = await person();
    final outcome = await replace(
      phone,
      replacing(before.user.userId, alice, await person(), words: other.words),
    );
    expect(outcome.status, ReplacementStatus.refused);
    expect(
      (await signIn(phone, alice.identity)).user.userId,
      before.user.userId,
    );
  }, skip: integrationSkip);

  test('new recovery words take over from the old ones', () async {
    final alice = await person(authenticator: true);
    final phone = await engine();
    final before = await signIn(
      phone,
      alice.identity,
      username: freshName('words'),
    );
    await enroll(before.token, alice.identity.authenticatorSecret!);
    await guard(phone, alice.identity, before.token);

    final recovery = await IdentityCrypto.newRecoveryKey();
    final renewed = alice.identity.copyWith(
      recoverySeed: recovery.seed,
      recoveryRecipient: recovery.recipient,
    );
    final device = (await phone.device())!;
    Future<bool?> older() => ensureRecoveryAuthority(
      api: api,
      token: before.token,
      capabilities: info.capabilities,
      identity: renewed,
      device: device,
      serverKey: serverKey,
    );
    Future<bool> rotate(String oldWords) => rotateRecoveryAuthority(
      api: api,
      token: before.token,
      identity: renewed,
      device: device,
      serverKey: serverKey,
      oldWords: oldWords,
    );

    expect(await older(), isTrue);
    expect(await rotate((await person()).words), isFalse);
    expect(await older(), isTrue);

    expect(await rotate(alice.words), isTrue);
    expect(await older(), isFalse);
    // As after a lost answer.
    expect(await rotate(alice.words), isTrue);

    // The old words replace nothing any more; the new ones do.
    final accountId = before.user.userId;
    final thief = await engine();
    expect(
      (await replace(
        thief,
        replacing(accountId, alice, await person()),
      )).status,
      ReplacementStatus.refused,
    );
    final again = await replace(
      phone,
      replacing(accountId, (
        identity: renewed,
        words: recovery.words,
      ), await person(authenticator: true)),
    );
    expect(again.status, ReplacementStatus.done);
  }, skip: integrationSkip);

  test('the person\'s other devices stop using the old words', () async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    final prefs = AppPrefs(await SharedPreferences.getInstance());
    final alice = await person();
    final laptop = await engine();
    final session = await signIn(
      laptop,
      alice.identity,
      username: freshName('other'),
    );
    final accountId = session.user.userId;
    final parts = testServer!.split(':');
    prefs.setServerProfilesJson([
      ServerProfile(
        id: accountId,
        host: parts[0],
        port: int.parse(parts[1]),
        displayName: 'Home',
      ).toJson(),
    ]);
    const secure = SecureStore();
    await secure.pinFingerprint(accountId, client.pinner.observedFingerprint!);
    await secure.pinIdentityKey(accountId, serverKey);
    await secure.saveSessionToken(accountId, session.token);
    await const IdentityStore().write(alice.identity);

    // The phone made new words and has been here since.
    final recovery = await IdentityCrypto.newRecoveryKey();
    final root = alice.identity.root;
    await api.putVault(
      session.token,
      lookupId: await IdentityCrypto.lookupId(recovery.seed, serverKey),
      sealedRoot: await IdentityCrypto.sealRoot(
        seed: recovery.seed,
        serverKey: serverKey,
        root: root,
      ),
      vault: await IdentityCrypto.sealVault(
        root: root,
        serverKey: serverKey,
        plaintext: const Vault().withRecovery(recovery.seed, 5).toBytes(),
      ),
    );

    final container = ProviderContainer(
      overrides: [
        appPrefsProvider.overrideWithValue(prefs),
        cloudBackupStoreProvider.overrideWithValue(null),
        cryptoEngineProvider(accountId).overrideWith((ref) => laptop),
      ],
    );
    addTearDown(() async {
      await Future<void>.delayed(const Duration(seconds: 2));
      container.dispose();
    });
    container.listen(deviceSetupProvider(accountId), (_, _) {});
    await container.read(deviceSetupProvider(accountId).future);
    final live = (await container.read(
      serverSessionProvider(accountId).future,
    ))!;
    await container.read(vaultProvider.notifier).sync(live);

    final identity = (await const IdentityStore().read())!;
    expect(identity.recoverySeed, recovery.seed);
    expect(identity.recoveryRecipient, isNull);
    expect(identity.recoveryUpdatedAtMs, 5);
    expect(prefs.identityVaultJson.containsKey('recovery'), isFalse);
    expect(
      jsonEncode(prefs.identityVaultJson),
      isNot(contains(base64.encode(recovery.seed))),
    );
    // It wrote its own name into the vault, still under the new words.
    final stored = await api.sealedRoot(
      await IdentityCrypto.lookupId(recovery.seed, serverKey),
    );
    final vault = Vault.tryFromBytes(
      await IdentityCrypto.openVault(
        root: root,
        serverKey: serverKey,
        blob: stored.vault!,
      ),
    )!;
    expect(vault.devices, isNotEmpty);
    expect(vault.recoverySeed, recovery.seed);
    expect(vault.recoveryUpdatedAtMs, 5);
    await expectLater(
      api.sealedRoot(
        await IdentityCrypto.lookupId(alice.identity.recoverySeed, serverKey),
      ),
      _refusedWith('vault_not_found'),
    );
  }, skip: integrationSkip);

  test('the app does it when a server\'s session opens', () async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    final prefs = AppPrefs(await SharedPreferences.getInstance());
    final alice = await person();
    final phone = await engine();
    final before = await signIn(
      phone,
      alice.identity,
      username: freshName('app'),
    );
    final accountId = before.user.userId;
    final parts = testServer!.split(':');
    prefs.setServerProfilesJson([
      ServerProfile(
        id: accountId,
        host: parts[0],
        port: int.parse(parts[1]),
        displayName: 'Home',
      ).toJson(),
    ]);
    const secure = SecureStore();
    await secure.pinFingerprint(accountId, client.pinner.observedFingerprint!);
    await secure.pinIdentityKey(accountId, serverKey);
    await secure.saveSessionToken(accountId, before.token);
    await const IdentityStore().write(alice.identity);

    final container = ProviderContainer(
      overrides: [
        appPrefsProvider.overrideWithValue(prefs),
        cloudBackupStoreProvider.overrideWithValue(null),
        cryptoEngineProvider(accountId).overrideWith((ref) => phone),
      ],
    );
    // What a ready device does next (vault, authenticator) runs unawaited and
    // reads its providers as it goes.
    addTearDown(() async {
      await Future<void>.delayed(const Duration(seconds: 2));
      container.dispose();
    });
    container.listen(deviceSetupProvider(accountId), (_, _) {});
    expect(
      await container.read(deviceSetupProvider(accountId).future),
      isA<DeviceSetupReady>(),
    );

    final next = await person(authenticator: true);
    await container
        .read(identityReplacementProvider.notifier)
        .begin(
          words: alice.words,
          next: next.identity,
          backupCodes: Totp.newBackupCodes(),
          oldRoot: alice.identity.root,
        );
    final session = await container.read(
      serverSessionProvider(accountId).future,
    );
    expect(session!.token, isNot(before.token));
    final ended = await container.read(identityReplacementProvider.future);
    expect(ended!.servers, {accountId: ReplacementStatus.done});
    expect(ended.words, isEmpty);
    expect(
      await container.read(deviceSetupProvider(accountId).future),
      isA<DeviceSetupReady>(),
    );

    // As if the authenticator had not gone in with the replacement: the codes
    // that were written down get there the next time this device is set up.
    final codes = Totp.newBackupCodes();
    await const IdentityStore().saveReplacement(
      IdentityReplacement(
        next: next.identity,
        servers: {accountId: ReplacementStatus.done},
        backupCodes: codes,
        unenrolled: {accountId},
      ).encode(),
    );
    container.invalidate(identityReplacementProvider);
    container.invalidate(deviceSetupProvider(accountId));
    await container.read(deviceSetupProvider(accountId).future);
    IdentityReplacement? journal;
    for (var i = 0; i < 100; i++) {
      journal = await container.read(identityReplacementProvider.future);
      if (journal!.unenrolled.isEmpty) break;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    expect(journal!.unenrolled, isEmpty);
    expect(journal.backupCodes, isEmpty);
    final withCode = await signInWithDevice(
      api: users,
      engine: await engine(),
      identity: ClientIdentity(
        root: next.identity.root,
        recoverySeed: next.identity.recoverySeed,
      ),
      serverKey: serverKey,
      accountId: accountId,
      typedCode: codes.first,
    );
    expect(withCode.user.userId, accountId);

    // The vault follows, under the new root and the new words.
    await container.read(vaultProvider.notifier).sync(session);
    final sealed = await api.sealedRoot(
      await IdentityCrypto.lookupId(next.identity.recoverySeed, serverKey),
    );
    expect(
      await IdentityCrypto.openRoot(
        seed: next.identity.recoverySeed,
        serverKey: serverKey,
        blob: sealed.sealedRoot,
      ),
      next.identity.root,
    );
  }, skip: integrationSkip);
}
