// Finding the account for "a device of mine was stolen" when a thief holding
// the words may have overwritten the sealed root and the vault.
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/core/crypto/crypto_engine.dart';
import 'package:raindrop_client/core/network/api_exception.dart';
import 'package:raindrop_client/features/identity/models/vault.dart';
import 'package:raindrop_client/features/identity/stolen_account.dart';

const _key = 'home.example:5001';
const _owner = 'owner-account';

ApiException _refusal(String code) => ApiException(5, code, code);

Vault _vaultNaming(String account) => const Vault().withServer(
  VaultServer(
    host: 'home.example',
    port: 5001,
    displayName: 'home',
    fingerprint: 'fp',
    identityKey: Uint8List(32),
    updatedAtMs: 1,
    accountId: account,
  ),
);

Future<StolenAccount> _find({
  Future<String> Function()? authority,
  Future<({Uint8List sealedRoot, Uint8List? vault})> Function()? sealed,
  Future<Uint8List> Function(Uint8List)? openRoot,
  Future<Vault?> Function(Uint8List, Uint8List?)? openVault,
}) => findStolenAccount(
  serverKey: _key,
  sealedRoot:
      sealed ?? () async => (sealedRoot: Uint8List(4), vault: Uint8List(4)),
  authorityAccount: authority ?? () async => _owner,
  openRoot: openRoot ?? (blob) async => Uint8List.fromList([1, 2, 3]),
  openVault: openVault ?? (root, sealed) async => null,
  deriveAccount: (root) async => 'derived-account',
);

void main() {
  _vetting();
  test('a junk sealed root still goes on with the authority account', () async {
    final found = await _find(
      openRoot: (_) async =>
          throw const CryptoException(CryptoErrorKind.backupLocked, 'junk'),
    );
    expect(found.account, _owner);
    expect(found.root, isNull);
    expect(found.vault, isNull);
  });

  test('a vault naming another account does not win', () async {
    final found = await _find(
      openVault: (_, _) async => _vaultNaming('thief-account'),
    );
    expect(found.account, _owner);
    expect(found.vault, isNotNull);
  });

  test('without an authority the vault, then the root, name it', () async {
    Future<String> none() async => throw _refusal('authority_not_found');
    final fromVault = await _find(
      authority: none,
      openVault: (_, _) async => _vaultNaming('vault-account'),
    );
    expect(fromVault.account, 'vault-account');
    final fromRoot = await _find(authority: none);
    expect(fromRoot.account, 'derived-account');
  });

  test('words nothing knows are vault_not_found', () async {
    await expectLater(
      _find(
        authority: () async => throw _refusal('authority_not_found'),
        sealed: () async => throw _refusal('vault_not_found'),
      ),
      throwsA(
        isA<ApiException>().having((e) => e.code, 'code', 'vault_not_found'),
      ),
    );
  });

  test('a junk root and no authority is vault_not_found too', () async {
    await expectLater(
      _find(
        authority: () async => throw _refusal('authority_not_found'),
        openRoot: (_) async =>
            throw const CryptoException(CryptoErrorKind.malformed, 'junk'),
      ),
      throwsA(
        isA<ApiException>().having((e) => e.code, 'code', 'vault_not_found'),
      ),
    );
  });

  test('network errors still surface', () async {
    await expectLater(
      _find(authority: () async => throw _refusal('unavailable')),
      throwsA(isA<ApiException>().having((e) => e.code, 'code', 'unavailable')),
    );
    await expectLater(
      _find(sealed: () async => throw _refusal('unavailable')),
      throwsA(isA<ApiException>().having((e) => e.code, 'code', 'unavailable')),
    );
  });
}

VaultServer _server(String host, {String? account}) => VaultServer(
  host: host,
  port: 5001,
  displayName: host,
  fingerprint: 'fp',
  identityKey: Uint8List(32),
  updatedAtMs: 1,
  accountId: account,
);

void _vetting() {
  final vault = const Vault()
      .withServer(_server('home.example', account: _owner))
      .withServer(_server('mine.example', account: 'forged'))
      .withServer(_server('thief.example', account: 'thief'))
      .withServer(_server('offline.example', account: 'kept-as-is'));

  Future<Vault?> vet({
    required Set<String>? chosen,
    required Future<String?> Function(VaultServer) account,
  }) => vetStolenVault(
    vault: vault,
    serverKey: _key,
    choose: (_) async => chosen,
    authorityAccount: account,
    timeout: const Duration(milliseconds: 200),
  );

  test('an unticked server is gone from the vault', () async {
    final result = await vet(
      chosen: {'mine.example:5001', 'offline.example:5001'},
      account: (_) async => null,
    );
    expect(result!.servers.keys.toSet(), {
      _key,
      'mine.example:5001',
      'offline.example:5001',
    });
  });

  test('a forged account id is corrected by the server itself', () async {
    final result = await vet(
      chosen: {'mine.example:5001', 'thief.example:5001'},
      account: (s) async => s.host == 'mine.example' ? 'real' : null,
    );
    expect(result!.servers['mine.example:5001']!.accountId, 'real');
    expect(result.servers['thief.example:5001']!.accountId, 'thief');
    expect(result.servers[_key]!.accountId, _owner);
  });

  test('an offline server keeps its entry', () async {
    final result = await vet(
      chosen: {'offline.example:5001', 'mine.example:5001'},
      account: (s) async {
        if (s.host == 'offline.example') {
          await Future<void>.delayed(const Duration(seconds: 5));
        }
        if (s.host == 'mine.example') throw _refusal('unavailable');
        return 'late';
      },
    );
    expect(result!.servers['offline.example:5001']!.accountId, 'kept-as-is');
    expect(result.servers['mine.example:5001']!.accountId, 'forged');
  });

  test('a server the copy calls removed is offered, marked as such', () async {
    final withRemoved = vault.withServer(
      _server(
        'gone.example',
        account: 'gone',
      ).copyWith(removed: true, updatedAtMs: 5),
    );
    List<VaultServer>? offered;
    await vetStolenVault(
      vault: withRemoved,
      serverKey: _key,
      choose: (others) async {
        offered = others;
        return null;
      },
      authorityAccount: (_) async => null,
    );
    expect(offered!.map((s) => s.host), contains('gone.example'));
    expect(
      offered!.singleWhere((s) => s.host == 'gone.example').removed,
      isTrue,
    );
    expect(offered!.where((s) => s.host != 'gone.example'), hasLength(3));
  });

  test('keeping a removed server clears the mark, and it is newer', () async {
    final removed = _server(
      'gone.example',
      account: 'gone',
    ).copyWith(removed: true, updatedAtMs: 5);
    final withRemoved = vault.withServer(removed);
    final kept = await vetStolenVault(
      vault: withRemoved,
      serverKey: _key,
      choose: (_) async => {'gone.example:5001', 'mine.example:5001'},
      authorityAccount: (_) async => null,
    );
    final entry = kept!.servers['gone.example:5001']!;
    expect(entry.removed, isFalse);
    expect(entry.updatedAtMs, greaterThan(5));
    expect(entry.accountId, 'gone');
    expect(entry.fingerprint, removed.fingerprint, reason: 'pins are as read');
    expect(kept.activeServers.map((s) => s.host), contains('gone.example'));

    final dropped = await vetStolenVault(
      vault: withRemoved,
      serverKey: _key,
      choose: (_) async => {'mine.example:5001'},
      authorityAccount: (_) async => null,
    );
    expect(dropped!.servers.keys, isNot(contains('gone.example:5001')));
  });

  test('what is written over an entry timed ahead is newer', () async {
    // The thief's, as far ahead as a time may be.
    final ahead = DateTime.now().millisecondsSinceEpoch + 23 * 60 * 60 * 1000;
    final forged = const Vault()
        .withServer(
          _server(
            'mine.example',
            account: 'forged',
          ).copyWith(updatedAtMs: ahead),
        )
        .withServer(
          _server('gone.example').copyWith(removed: true, updatedAtMs: ahead),
        );
    final vetted = await vetStolenVault(
      vault: forged,
      serverKey: _key,
      choose: (_) async => {'mine.example:5001', 'gone.example:5001'},
      authorityAccount: (s) async => s.host == 'mine.example' ? 'real' : null,
    );
    // Also once the thief's copy comes back from another server.
    for (final merged in [vetted!.merge(forged), forged.merge(vetted)]) {
      expect(merged.servers['mine.example:5001']!.accountId, 'real');
      expect(merged.servers['gone.example:5001']!.removed, isFalse);
    }
  });

  test('cancelling goes nowhere', () async {
    var asked = false;
    final result = await vet(
      chosen: null,
      account: (_) async {
        asked = true;
        return 'x';
      },
    );
    expect(result, isNull);
    expect(asked, isFalse);
  });

  test('with no other server nobody is asked', () async {
    final alone = const Vault().withServer(_server('home.example'));
    final result = await vetStolenVault(
      vault: alone,
      serverKey: _key,
      choose: (_) async => fail('nothing to choose'),
      authorityAccount: (_) async => fail('nothing to ask'),
    );
    expect(result!.servers.keys, [_key]);
  });
}
