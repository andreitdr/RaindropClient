import 'dart:typed_data';

import '../../core/crypto/crypto_engine.dart';
import '../../core/network/api_exception.dart';
import 'models/vault.dart';

/// What the recovery words, and nothing else, say about an account on one
/// server: the account, and whatever of the old root and vault could be read.
typedef StolenAccount = ({Uint8List? root, Vault? vault, String account});

/// Finds the account the 24 words belong to on one server, for someone with
/// no device left whose device was stolen.
///
/// Whoever holds the words and the root can overwrite both blobs the server
/// keeps under the person's lookup id, so the sealed root and the vault are
/// hints, never proof: junk or a vault naming another account must not decide
/// anything. The recovery authority cannot be replaced, so it is asked first
/// and its account wins. Only a server with no authority for these words
/// (`authority_not_found`) falls back to the vault's account for this server
/// ([serverKey] is its `host:port`), then to the one [deriveAccount] gives for
/// the root. Network failures surface as they come.
///
/// Throws `vault_not_found` when nothing knows these words.
Future<StolenAccount> findStolenAccount({
  required String serverKey,
  required Future<({Uint8List sealedRoot, Uint8List? vault})> Function()
  sealedRoot,
  required Future<String> Function() authorityAccount,
  required Future<Uint8List> Function(Uint8List blob) openRoot,
  required Future<Vault?> Function(Uint8List root, Uint8List? sealedVault)
  openVault,
  required Future<String> Function(Uint8List root) deriveAccount,
}) async {
  String? account;
  try {
    account = await authorityAccount();
  } on ApiException catch (e) {
    if (e.code != 'authority_not_found') rethrow;
  }

  Uint8List? root;
  Vault? vault;
  try {
    final sealed = await sealedRoot();
    try {
      root = await openRoot(sealed.sealedRoot);
      vault = await openVault(root, sealed.vault);
    } on CryptoException {
      // Overwritten or sealed under something else: no root, no vault.
      root = null;
      vault = null;
    }
  } on ApiException catch (e) {
    if (e.code != 'vault_not_found') rethrow;
  }

  account ??= vault?.servers[serverKey]?.accountId;
  if (account == null && root != null) account = await deriveAccount(root);
  if (account == null) throw const ApiException(0, 'vault_not_found', '');
  return (root: root, vault: vault, account: account);
}

/// The servers of a vault found on the way to replacing a stolen identity,
/// other than the one the person typed, as far as they can be trusted: the
/// copy is one the stolen device could have changed.
///
/// [choose] shows the person the other servers, the ones the copy calls
/// removed too (the mark may be the thief's, and the account is still there),
/// and gives back the keys (`host:port`) they kept, or null when they
/// cancelled, which gives null here and nothing else. A removed one that is
/// kept is written as not removed, and newer, so that the replacement reaches
/// it; one that is not kept is left out like any other. Those kept are then asked for their own account
/// ([authorityAccount], each within [timeout], all at once): a found account
/// replaces the vault's, and a server that has none for these words, does not
/// answer, or answers with another identity ([authorityAccount] throws or
/// gives null) keeps its entry as it was.
Future<Vault?> vetStolenVault({
  required Vault vault,
  required String serverKey,
  required Future<Set<String>?> Function(List<VaultServer> others) choose,
  required Future<String?> Function(VaultServer server) authorityAccount,
  Duration timeout = const Duration(seconds: 8),
}) async {
  final others = vault.servers.values.where((s) => s.key != serverKey).toList();
  var kept = vault;
  if (others.isNotEmpty) {
    final chosen = await choose(others);
    if (chosen == null) return null;
    final dropped = {
      for (final s in others)
        if (!chosen.contains(s.key)) s.key,
    };
    kept = Vault(
      servers: {
        for (final e in vault.servers.entries)
          if (!dropped.contains(e.key))
            e.key: e.value.removed
                ? e.value.copyWith(
                    removed: false,
                    updatedAtMs: timeAfter(e.value.updatedAtMs),
                  )
                : e.value,
      },
      devices: vault.devices,
      authenticatorId: vault.authenticatorId,
      authenticatorUpdatedAtMs: vault.authenticatorUpdatedAtMs,
    );
  }

  final asked = kept.servers.values.where((s) => s.key != serverKey).toList();
  final accounts = await Future.wait(
    asked.map((server) async {
      try {
        return await authorityAccount(server).timeout(timeout);
      } on Object {
        return null;
      }
    }),
  );
  for (var i = 0; i < asked.length; i++) {
    final account = accounts[i];
    final server = asked[i];
    if (account == null || account == server.accountId) continue;
    kept = kept.withServer(
      VaultServer(
        host: server.host,
        port: server.port,
        displayName: server.displayName,
        fingerprint: server.fingerprint,
        identityKey: server.identityKey,
        updatedAtMs: timeAfter(server.updatedAtMs),
        accountId: account,
      ),
    );
  }
  return kept;
}
