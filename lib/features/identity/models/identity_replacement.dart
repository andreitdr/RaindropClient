import 'dart:convert';
import 'dart:typed_data';

import '../../../core/storage/identity_store.dart';

/// Where replacing the person's identity stands on one server.
enum ReplacementStatus {
  /// Not yet: the server has not been reached, or wants a code first.
  pending,

  /// The new identity has the account; the old one is shut out.
  done,

  /// The server is too old to replace an identity on. This device goes on
  /// signing in there with the old one, and so does a stolen device.
  unsupported,

  /// The server refused: the account's recovery authority belongs to other
  /// words, an earlier set or one a stolen device put there first.
  refused,
}

/// A replacement of the person's identity in progress, kept in the keystore
/// until every server has been seen to. [IdentityReplacement.next] is this
/// device's identity from the moment this is written; what is left of the old
/// one is only what the servers still to come need.
class IdentityReplacement {
  const IdentityReplacement({
    required this.next,
    required this.servers,
    this.words = const [],
    this.oldRoot,
    this.oldAuthenticator,
    this.backupCodes = const [],
    this.unenrolled = const {},
  });

  final ClientIdentity next;

  /// By account id (`ServerProfile.id`).
  final Map<String, ReplacementStatus> servers;

  /// The old recovery words: what approves the new identity.
  final List<String> words;

  /// The old root, when it is known: for giving an account an authority it
  /// never had, and for opening the old profile. Replacing needs the words
  /// alone.
  final Uint8List? oldRoot;

  /// The old authenticator's secret, when this device held it, so that no
  /// code has to be typed for each server.
  final Uint8List? oldAuthenticator;

  /// For the new authenticator, enrolled with it on each server.
  final List<String> backupCodes;

  /// The accounts the server has replaced the identity on but that still lack
  /// the new authenticator, because enrolling it there failed. The
  /// [backupCodes] stay for them, even when no server is pending.
  final Set<String> unenrolled;

  bool get isFinished => !servers.containsValue(ReplacementStatus.pending);

  bool isPendingOn(String serverId) =>
      servers[serverId] == ReplacementStatus.pending;

  bool isUnenrolledOn(String serverId) => unenrolled.contains(serverId);

  /// Who this device was, for a server that stays with the old identity.
  ClientIdentity get previous => ClientIdentity(
    root: oldRoot ?? next.root,
    recoverySeed: next.recoverySeed,
    authenticatorSecret: oldAuthenticator,
  );

  /// This with [serverId] at [status], and [enrolled] saying whether the new
  /// authenticator is on it. Once nothing is pending, everything secret of
  /// the old identity is dropped; the backup codes stay while a server lacks
  /// the authenticator.
  IdentityReplacement withStatus(
    String serverId,
    ReplacementStatus status, {
    bool enrolled = true,
  }) => _with(
    {...servers, serverId: status},
    {...unenrolled}
      ..remove(serverId)
      ..addAll([if (!enrolled) serverId]),
  );

  /// This with the new authenticator on [serverId] after all, or no longer
  /// to be put there.
  IdentityReplacement withEnrolled(String serverId) =>
      _with(servers, {...unenrolled}..remove(serverId));

  /// This without [serverId], which the person took off this device.
  IdentityReplacement without(String serverId) =>
      _with({...servers}..remove(serverId), {...unenrolled}..remove(serverId));

  /// This with [serverId] to be tried again with [other] words.
  IdentityReplacement withWords(String serverId, String other) =>
      IdentityReplacement(
        next: next,
        servers: {...servers, serverId: ReplacementStatus.pending},
        words: {other, ...words}.toList(),
        oldRoot: oldRoot,
        oldAuthenticator: oldAuthenticator,
        backupCodes: backupCodes,
        unenrolled: {...unenrolled}..remove(serverId),
      );

  IdentityReplacement _with(
    Map<String, ReplacementStatus> servers,
    Set<String> unenrolled,
  ) {
    final finished = !servers.containsValue(ReplacementStatus.pending);
    return IdentityReplacement(
      next: next,
      servers: servers,
      words: finished ? const [] : words,
      oldRoot: finished ? null : oldRoot,
      oldAuthenticator: finished ? null : oldAuthenticator,
      backupCodes: finished && unenrolled.isEmpty ? const [] : backupCodes,
      unenrolled: unenrolled,
    );
  }

  String encode() => jsonEncode({
    'v': 1,
    'next': {
      'root': base64.encode(next.root),
      'seed': base64.encode(next.recoverySeed),
      'seedUpdatedAt': next.recoveryUpdatedAtMs,
      'recipient': _encode(next.recoveryRecipient),
      'authenticator': _encode(next.authenticatorSecret),
    },
    'servers': {for (final e in servers.entries) e.key: e.value.name},
    'words': words,
    'oldRoot': _encode(oldRoot),
    'oldAuthenticator': _encode(oldAuthenticator),
    'backupCodes': backupCodes,
    'unenrolled': unenrolled.toList(),
  });

  static IdentityReplacement decode(String text) {
    final json = jsonDecode(text) as Map<String, dynamic>;
    final next = json['next'] as Map<String, dynamic>;
    return IdentityReplacement(
      next: ClientIdentity(
        root: base64.decode(next['root'] as String),
        recoverySeed: base64.decode(next['seed'] as String),
        recoveryUpdatedAtMs: next['seedUpdatedAt'] as int? ?? 0,
        recoveryRecipient: _decode(next['recipient']),
        authenticatorSecret: _decode(next['authenticator']),
      ),
      servers: {
        for (final e in (json['servers'] as Map<String, dynamic>).entries)
          e.key: ReplacementStatus.values.byName(e.value as String),
      },
      words: (json['words'] as List).cast<String>(),
      oldRoot: _decode(json['oldRoot']),
      oldAuthenticator: _decode(json['oldAuthenticator']),
      backupCodes: (json['backupCodes'] as List).cast<String>(),
      unenrolled: {...((json['unenrolled'] as List?)?.cast<String>() ?? [])},
    );
  }

  static String? _encode(Uint8List? value) =>
      value == null ? null : base64.encode(value);

  static Uint8List? _decode(Object? value) =>
      value == null ? null : base64.decode(value as String);
}
