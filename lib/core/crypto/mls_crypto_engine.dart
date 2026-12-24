import 'dart:typed_data';

import 'bridge/api/session.dart' as rust;
import 'crypto_engine.dart';
import 'synced_store.dart';

/// [CryptoEngine] over the Rust core (`RaindropCrypto/crates/raindrop_crypto`,
/// OpenMLS underneath), reached through the generated bridge in `bridge/`.
/// The only file outside `bridge/` that imports it.
class MlsCryptoEngine implements CryptoEngine, SyncedStore {
  MlsCryptoEngine._(this._session);

  final rust.CryptoSession _session;

  /// Opens (creating on first use) the encrypted store at [path] with the
  /// 32-byte [key]. Throws [CryptoException] with
  /// [CryptoErrorKind.storeLocked] for a wrong key.
  static Future<MlsCryptoEngine> open({
    required String path,
    required Uint8List key,
  }) => _guard(() async {
    return MlsCryptoEngine._(
      await rust.CryptoSession.open(path: path, key: key),
    );
  });

  bool _disposed = false;

  /// Releases the native session and closes the store. The engine must not
  /// be used afterwards. Safe to call more than once.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _session.dispose();
  }

  // ── Identity ──

  @override
  Future<DeviceKeys?> device() => _guard(() async {
    final device = await _session.device();
    return device == null ? null : _device(device);
  });

  @override
  Future<DeviceKeys> createIdentity({
    required String userId,
    required String deviceId,
  }) => _guard(
    () async => _device(
      await _session.createIdentity(userId: userId, deviceId: deviceId),
    ),
  );

  /// This device's identity on the server whose identity key is [serverKey],
  /// derived from the person's [root] secret: the account id and identity
  /// key are the ones every other device of theirs derives, the device key
  /// is new, and the device certifies itself. `userId` in the result is the
  /// account to register or sign in to.
  ///
  /// [userId], when given, is the account to certify for instead of the one
  /// the root derives: an account the server's owner let this identity
  /// reclaim keeps its old id. Giving the derived id changes nothing.
  Future<DeviceKeys> createIdentityFromRoot({
    required Uint8List root,
    required Uint8List serverKey,
    required String deviceId,
    String? userId,
  }) => _guard(
    () async => _device(
      userId == null
          ? await _session.createIdentityFromRoot(
              root: root,
              serverKey: serverKey,
              deviceId: deviceId,
            )
          : await _session.createIdentityFromRootFor(
              root: root,
              serverKey: serverKey,
              userId: userId,
              deviceId: deviceId,
            ),
    ),
  );

  /// Signs the server's sign-in challenge — its identity key and its nonce —
  /// with this device's key. This is the whole credential: there is no
  /// password.
  Future<Uint8List> signAuthChallenge({
    required Uint8List serverKey,
    required Uint8List nonce,
  }) => _guard(
    () => _session.signAuthChallenge(serverKey: serverKey, nonce: nonce),
  );

  /// Prepares a new identity for this device beside the one it has, derived
  /// from [root] for the account [userId]. It goes on being who it was until
  /// [commitStagedIdentity]. Asking again for the same account and root
  /// returns what was staged before, so an answer that got lost can be
  /// followed up with the key the server may already know.
  Future<DeviceKeys> stageIdentityFromRoot({
    required Uint8List root,
    required Uint8List serverKey,
    required String userId,
    required String deviceId,
  }) => _guard(
    () async => _device(
      await _session.stageIdentityFromRootFor(
        root: root,
        serverKey: serverKey,
        userId: userId,
        deviceId: deviceId,
      ),
    ),
  );

  /// [signAuthChallenge], as the staged identity.
  Future<Uint8List> signAuthChallengeStaged({
    required Uint8List serverKey,
    required Uint8List nonce,
  }) => _guard(
    () => _session.signAuthChallengeStaged(serverKey: serverKey, nonce: nonce),
  );

  /// Makes the staged identity this device's own, once the server accepted
  /// it. Messages and trusted keys stay; every group has to be joined again.
  Future<DeviceKeys> commitStagedIdentity() =>
      _guard(() async => _device(await _session.commitStagedIdentity()));

  @override
  Future<List<int>> retiredMembers(Uint8List groupId) =>
      _guard(() => _session.retiredMembers(groupId: groupId));

  /// Every identity this device pinned, for the person's vault.
  Future<List<PinnedUser>> exportPins() => _guard(
    () async => [
      for (final pin in await _session.exportPins())
        PinnedUser(
          userId: pin.userId,
          identityKey: pin.identityKey,
          verified: pin.verified,
        ),
    ],
  );

  /// Takes pins from the vault. A user this device already pinned is left
  /// as it is: a vault can add trust, never replace a key held here.
  Future<void> importPins(List<PinnedUser> pins) => _guard(
    () => _session.importPins(
      pins: [
        for (final pin in pins)
          rust.PinnedIdentity(
            userId: pin.userId,
            identityKey: pin.identityKey,
            verified: pin.verified,
            firstSeenUnix: 0,
          ),
      ],
    ),
  );

  @override
  Future<Uint8List> signSessionChallenge(Uint8List nonce) =>
      _guard(() => _session.signSessionChallenge(nonce: nonce));

  @override
  Future<Uint8List> signMessageAttestation(Uint8List canonical) =>
      _guard(() => _session.signMessageAttestation(canonical: canonical));

  @override
  Future<Uint8List> signMessageAttestationV2(Uint8List canonical) =>
      _guard(() => _session.signMessageAttestationV2(canonical: canonical));

  @override
  Future<bool> verifyMessageAttestation({
    required Uint8List certificate,
    required Uint8List canonical,
    required Uint8List signature,
    required bool withFiles,
  }) => _guard(
    () => rust.verifyMessageAttestation(
      certificate: certificate,
      canonical: canonical,
      signature: signature,
      withFiles: withFiles,
    ),
  );

  @override
  Future<PinnedUser?> pinnedUser(String userId) => _guard(() async {
    final pinned = await _session.pinnedIdentity(userId: userId);
    return pinned == null
        ? null
        : PinnedUser(
            userId: pinned.userId,
            identityKey: pinned.identityKey,
            verified: pinned.verified,
          );
  });

  @override
  Future<void> acceptChangedIdentity(String userId, Uint8List identityKey) =>
      _guard(
        () => _session.acceptChangedIdentity(
          userId: userId,
          identityKey: identityKey,
        ),
      );

  @override
  Future<List<PendingIdentityChange>> pendingIdentityChanges() => _guard(
    () async => [
      for (final change in await _session.pendingIdentityChanges())
        PendingIdentityChange(
          userId: change.userId,
          pinnedKey: change.pinnedKey,
          presentedKey: change.presentedKey,
          heldMessages: change.heldMessages,
          heldGroupIds: change.heldGroupIds,
          leftGroupIds: change.leftGroupIds,
        ),
    ],
  );

  @override
  Future<void> markVerified(String userId, Uint8List identityKey) => _guard(
    () => _session.markVerified(userId: userId, identityKey: identityKey),
  );

  // ── Key packages and groups ──

  @override
  Future<List<Uint8List>> generateKeyPackages(
    int count, {
    bool lastResort = false,
  }) => _guard(
    () => _session.generateKeyPackages(count: count, lastResort: lastResort),
  );

  @override
  Future<void> createGroup(Uint8List groupId) =>
      _guard(() => _session.createGroup(groupId: groupId));

  @override
  Future<bool> hasGroup(Uint8List groupId) =>
      _guard(() => _session.hasGroup(groupId: groupId));

  @override
  Future<int> epoch(Uint8List groupId) =>
      _guard(() async => (await _session.epoch(groupId: groupId)).toInt());

  @override
  Future<List<GroupMemberInfo>> members(Uint8List groupId) => _guard(
    () async =>
        (await _session.members(groupId: groupId)).map(_member).toList(),
  );

  @override
  Future<Uint8List> groupInfo(Uint8List groupId) =>
      _guard(() => _session.groupInfo(groupId: groupId));

  @override
  Future<GroupCommit> addMembers(
    Uint8List groupId,
    List<Uint8List> keyPackages,
  ) => _guard(
    () async => _commit(
      await _session.addMembers(groupId: groupId, keyPackages: keyPackages),
    ),
  );

  @override
  Future<GroupCommit> removeMembers(Uint8List groupId, List<int> leafIndices) =>
      _guard(
        () async => _commit(
          await _session.removeMembers(
            groupId: groupId,
            leafIndices: leafIndices,
          ),
        ),
      );

  @override
  Future<GroupCommit> selfUpdate(Uint8List groupId) =>
      _guard(() async => _commit(await _session.selfUpdate(groupId: groupId)));

  @override
  Future<({Uint8List groupId, GroupCommit commit})> joinByExternalCommit(
    Uint8List expectedGroupId,
    Uint8List groupInfo,
  ) => _guard(() async {
    final join = await _session.joinByExternalCommit(
      expectedGroupId: expectedGroupId,
      groupInfo: groupInfo,
    );
    return (groupId: join.groupId, commit: _commit(join.pending));
  });

  @override
  Future<Uint8List> joinFromWelcome(Uint8List welcome) =>
      _guard(() => _session.joinFromWelcome(welcome: welcome));

  @override
  Future<int> mergePendingCommit(Uint8List groupId) => _guard(
    () async => (await _session.mergePendingCommit(groupId: groupId)).toInt(),
  );

  @override
  Future<void> discardPendingCommit(Uint8List groupId) =>
      _guard(() => _session.discardPendingCommit(groupId: groupId));

  @override
  Future<void> resetGroup(Uint8List groupId) =>
      _guard(() => _session.resetGroup(groupId: groupId));

  @override
  Future<void> deleteGroup(Uint8List groupId) =>
      _guard(() => _session.deleteGroup(groupId: groupId));

  // ── Messages ──

  @override
  Future<Uint8List> encrypt(Uint8List groupId, Uint8List payload) =>
      _guard(() => _session.encrypt(groupId: groupId, payload: payload));

  @override
  Future<GroupEvent> process(Uint8List message) => _guard(() async {
    final m = await _session.process(message: message);
    final epoch = m.epoch.toInt();
    return switch (m.kind) {
      rust.ProcessedKind.application => GroupApplicationMessage(
        m.groupId,
        epoch,
        sender: _member(m.sender!),
        payload: m.payload!,
      ),
      rust.ProcessedKind.commit => GroupMembershipChanged(
        m.groupId,
        epoch,
        added: m.added.map(_member).toList(),
        removed: m.removed.map(_member).toList(),
        removedSelf: m.removedSelf,
      ),
      rust.ProcessedKind.proposal => GroupProposalReceived(m.groupId),
      rust.ProcessedKind.ownMessage => GroupOwnMessage(m.groupId, epoch),
    };
  });

  @override
  Future<DecryptedMessage?> receiveMessage({
    required String messageId,
    required DateTime sentAt,
    required Uint8List message,
  }) => _guard(() async {
    final cached = await _session.receiveMessage(
      messageId: messageId,
      sentAtUnixMs: sentAt.millisecondsSinceEpoch,
      message: message,
    );
    return cached == null ? null : _cached(cached);
  });

  @override
  Future<void> rememberSent({
    required Uint8List groupId,
    required String messageId,
    required DateTime sentAt,
    required Uint8List message,
    required Uint8List payload,
  }) => _guard(
    () => _session.rememberSent(
      groupId: groupId,
      messageId: messageId,
      sentAtUnixMs: sentAt.millisecondsSinceEpoch,
      message: message,
      payload: payload,
    ),
  );

  @override
  Future<List<DecryptedMessage>> cachedMessages(
    Uint8List groupId, {
    DateTime? before,
    int limit = 50,
  }) => _guard(() async {
    final messages = await _session.cachedMessages(
      groupId: groupId,
      beforeUnixMs: before?.millisecondsSinceEpoch,
      limit: limit,
    );
    return messages.map(_cached).toList();
  });

  @override
  Future<DateTime?> lastReceived(Uint8List groupId) => _guard(() async {
    final at = await _session.lastReceived(groupId: groupId);
    return at == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(at.toInt(), isUtc: true);
  });

  @override
  Future<void> forgetMessage(Uint8List groupId, String messageId) => _guard(
    () => _session.forgetMessage(groupId: groupId, messageId: messageId),
  );

  @override
  Future<void> setMessageExpiry(
    Uint8List groupId,
    String messageId,
    DateTime expiresAt,
  ) => _guard(
    () => _session.setMessageExpiry(
      groupId: groupId,
      messageId: messageId,
      expiresAtUnixMs: expiresAt.millisecondsSinceEpoch,
    ),
  );

  @override
  Future<int> forgetExpiredMessages(DateTime now) => _guard(
    () => _session.forgetExpiredMessages(nowUnixMs: now.millisecondsSinceEpoch),
  );

  @override
  Future<int> forgetMessagesSentBefore(DateTime cutoff) => _guard(
    () => _session.forgetMessagesSentBefore(
      sentBeforeUnixMs: cutoff.millisecondsSinceEpoch,
    ),
  );

  @override
  Future<bool> hasMessages() => _guard(_session.hasMessages);

  @override
  Future<bool> rememberProfileKey(String userId, Uint8List key) =>
      _guard(() => _session.rememberProfileKey(userId: userId, key: key));

  @override
  Future<Uint8List?> profileKey(String userId) =>
      _guard(() => _session.profileKey(userId: userId));

  @override
  Future<List<DecryptedMessage>> searchPending({int limit = 200}) => _guard(
    () async =>
        (await _session.searchPending(limit: limit)).map(_cached).toList(),
  );

  @override
  Future<void> indexForSearch(List<SearchEntry> entries) => _guard(
    () => _session.indexForSearch(
      entries: [
        for (final entry in entries)
          rust.SearchEntry(
            groupId: entry.message.groupId,
            messageId: entry.message.messageId,
            text: entry.text,
            files: entry.files.join('\n'),
            editOf: entry.editOf,
          ),
      ],
    ),
  );

  @override
  Future<List<SearchHit>> search(
    String query, {
    required List<String> channelIds,
    int limit = 50,
    int offset = 0,
  }) => _guard(() async {
    final hits = await _session.search(
      query: query,
      channels: [for (final id in channelIds) groupIdForChannel(id)],
      limit: limit,
      offset: offset,
    );
    return [
      for (final hit in hits)
        if (channelIdForGroup(hit.groupId) case final channelId?)
          SearchHit(
            channelId: channelId,
            messageId: hit.messageId,
            authorId: hit.senderUserId,
            sentAt: DateTime.fromMillisecondsSinceEpoch(
              hit.sentAtUnixMs.toInt(),
              isUtc: true,
            ),
            snippet: hit.snippet,
          ),
    ];
  });

  @override
  Future<Uint8List> exportSecret(
    Uint8List groupId, {
    required String label,
    required Uint8List context,
    int length = 32,
  }) => _guard(
    () => _session.exportSecret(
      groupId: groupId,
      label: label,
      context: context,
      length: length,
    ),
  );

  // ── The person's other devices ──

  @override
  Future<Uint8List> syncStoreId() => _guard(_session.syncStoreId);

  @override
  Future<int> syncHead() =>
      _guard(() async => (await _session.syncHead()).toInt());

  @override
  Future<int> syncReceived(Uint8List peerKey, Uint8List storeId) => _guard(
    () async => (await _session.syncReceived(
      peerKey: peerKey,
      storeId: storeId,
    )).toInt(),
  );

  @override
  Future<void> syncRestart() => _guard(_session.syncRestart);

  @override
  Future<({Uint8List bytes, bool more})> syncOffer(int after, DateTime now) =>
      _guard(() async {
        final offer = await _session.syncOffer(
          after: after,
          nowUnixMs: now.millisecondsSinceEpoch,
        );
        return (bytes: offer.bytes, more: offer.more);
      });

  @override
  Future<Uint8List?> syncWant(Uint8List offer, SyncLimits limits) => _guard(
    () => _session.syncWant(
      offer: offer,
      nowUnixMs: limits.now.millisecondsSinceEpoch,
      keepSinceUnixMs: limits.keepSince?.millisecondsSinceEpoch,
    ),
  );

  @override
  Future<Uint8List> syncRecords(Uint8List want) =>
      _guard(() => _session.syncRecords(want: want));

  @override
  Future<SyncOutcome> syncApply(
    Uint8List peerKey,
    Uint8List offer,
    Uint8List? records,
    SyncLimits limits,
  ) => _guard(() async {
    final applied = await _session.syncApply(
      peerKey: peerKey,
      offer: offer,
      records: records,
      nowUnixMs: limits.now.millisecondsSinceEpoch,
      keepSinceUnixMs: limits.keepSince?.millisecondsSinceEpoch,
    );
    return SyncOutcome(
      messages: applied.messages,
      forgotten: applied.forgotten,
      people: applied.people,
      channelIds: {
        for (final group in applied.groupIds) ?channelIdForGroup(group),
      },
      received: applied.received.toInt(),
      more: applied.more,
    );
  });

  // ── Translation ──

  static DeviceKeys _device(rust.DeviceIdentity d) => DeviceKeys(
    userId: d.userId,
    deviceId: d.deviceId,
    userIdentityKey: d.userIdentityKey,
    deviceSignatureKey: d.deviceSignatureKey,
    certificate: d.certificate,
  );

  static GroupCommit _commit(rust.PendingCommit p) => GroupCommit(
    commit: p.commit,
    welcome: p.welcome,
    epochAfter: p.epochAfter.toInt(),
  );

  static GroupMemberInfo _member(rust.GroupMember m) => GroupMemberInfo(
    leafIndex: m.leafIndex,
    userId: m.userId,
    deviceId: m.deviceId,
  );

  static DecryptedMessage _cached(rust.CachedMessage m) => DecryptedMessage(
    groupId: m.groupId,
    messageId: m.messageId,
    senderUserId: m.senderUserId,
    senderDeviceId: m.senderDeviceId,
    epoch: m.epoch.toInt(),
    sentAt: DateTime.fromMillisecondsSinceEpoch(
      m.sentAtUnixMs.toInt(),
      isUtc: true,
    ),
    payload: m.payload,
    senderCertificate: m.senderCertificate,
  );

  /// Runs [call], turning the bridge's error type into [CryptoException] so
  /// nothing above this file sees a generated type.
  static Future<T> _guard<T>(Future<T> Function() call) => guardCrypto(call);
}

/// Runs a call into the Rust core, turning its failure type into the app's
/// [CryptoException]. Shared with `identity_crypto.dart`.
Future<T> guardCrypto<T>(Future<T> Function() call) async {
  {
    try {
      return await call();
    } on rust.CryptoFailure catch (e) {
      throw CryptoException(
        switch (e.kind) {
          rust.CryptoFailureKind.storeLocked => CryptoErrorKind.storeLocked,
          rust.CryptoFailureKind.identityChanged =>
            CryptoErrorKind.identityChanged,
          rust.CryptoFailureKind.backupLocked => CryptoErrorKind.backupLocked,
          rust.CryptoFailureKind.verification => CryptoErrorKind.verification,
          rust.CryptoFailureKind.notFound => CryptoErrorKind.notFound,
          rust.CryptoFailureKind.malformed => CryptoErrorKind.malformed,
          rust.CryptoFailureKind.resyncRequired =>
            CryptoErrorKind.resyncRequired,
          rust.CryptoFailureKind.other => CryptoErrorKind.other,
        },
        e.message,
        userId: e.userId,
        pinnedKey: e.pinnedKey,
        presentedKey: e.presentedKey,
      );
    }
  }
}

/// The 60-digit safety number two users compare, symmetric in its arguments.
String safetyNumber({
  required String userA,
  required Uint8List keyA,
  required String userB,
  required Uint8List keyB,
}) => rust.safetyNumber(userA: userA, keyA: keyA, userB: userB, keyB: keyB);
