import 'dart:convert';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

import '../storage/secure_store.dart';
import 'api_exception.dart';
import 'raindrop_channel.dart';
import 'tls_pinning.dart';
import 'users_api.dart';

/// Pins a server's long-lived identity key alongside its certificate, and
/// uses it to follow a certificate change the owner made on purpose.
///
/// A pinned certificate on its own leaves an owner no way to renew or replace
/// it without every client refusing to connect. So the server also keeps a
/// P-256 identity key and signs the fingerprint of whatever certificate it
/// presents (`RaindropServer/Security/ServerIdentityKey.cs`). Once that key is
/// pinned, a new certificate is accepted only when the pinned key vouches for
/// the exact certificate the TLS handshake presented. Anything else is still a
/// [ApiException.certificateMismatch].
class ServerTrust {
  const ServerTrust._();

  /// Prefixed to what the server signs; must match
  /// `ServerIdentityKey.TlsBindingContext`.
  static const bindingContext = 'raindrop/tls-binding/v1\n';

  /// Whether [publicKey] (an uncompressed P-256 point) signed [fingerprint]
  /// with [signature] (64 bytes, `r‖s`, ECDSA-SHA256).
  static bool verifyTlsBinding({
    required Uint8List publicKey,
    required String fingerprint,
    required Uint8List signature,
  }) {
    if (publicKey.length != 65 || publicKey[0] != 0x04) return false;
    if (signature.length != 64) return false;

    try {
      final domain = ECCurve_secp256r1();
      final point = domain.curve.decodePoint(publicKey);
      final verifier = ECDSASigner(SHA256Digest())
        ..init(false, PublicKeyParameter(ECPublicKey(point, domain)));

      final message = Uint8List.fromList(
        utf8.encode(bindingContext + CertificatePinner.normalize(fingerprint)),
      );
      return verifier.verifySignature(
        message,
        ECSignature(
          _unsigned(signature.sublist(0, 32)),
          _unsigned(signature.sublist(32)),
        ),
      );
    } catch (_) {
      // A point off the curve or any other malformed input is a failed
      // check, never a crash in the middle of connecting.
      return false;
    }
  }

  /// Checks what a server said about itself against the certificate the
  /// handshake actually presented: the advertised fingerprint must be that
  /// certificate's, and the advertised identity key must have signed it.
  /// A server that predates identity keys passes as long as the fingerprint
  /// matches.
  static bool isConsistent(ServerInfo info, String presentedFingerprint) {
    final advertised = info.tlsFingerprint;
    if (advertised == null ||
        !CertificatePinner.matches(advertised, presentedFingerprint)) {
      return false;
    }

    final key = info.identityKey;
    final signature = info.tlsBindingSignature;
    if (key == null || signature == null) return true;

    return verifyTlsBinding(
      publicKey: key,
      fingerprint: presentedFingerprint,
      signature: signature,
    );
  }

  /// Throws [ApiException.certificateMismatch] when what a server says about
  /// itself does not fit the certificate [pinner]'s first connection to it was
  /// presented. That certificate was taken on trust, so this is the least it
  /// has to do. One the system trusts needs no such vouching, and may be that of
  /// a proxy in front of the server.
  static void checkFirstContact(ServerInfo info, CertificatePinner pinner) {
    final presented = pinner.observedFingerprint;
    if (presented == null ||
        !(pinner.systemTrusts || isConsistent(info, presented))) {
      throw ApiException.certificateMismatch();
    }
  }

  /// Called after a pinned connection failed its certificate check. Asks the
  /// server who it is over a connection that accepts any certificate, sends
  /// nothing but that one unauthenticated request, and trusts the new
  /// certificate only if the identity key pinned for [serverId] signed it.
  ///
  /// Returns the new fingerprint (already pinned in [store]) or throws
  /// [ApiException.certificateMismatch].
  static Future<String> followCertificateChange({
    required String serverId,
    required String host,
    required int port,
    SecureStore store = const SecureStore(),
  }) async {
    final pinnedKey = await store.pinnedIdentityKey(serverId);

    // Nothing to vouch for a new certificate: this is exactly the case pinning
    // exists to refuse.
    if (pinnedKey == null) throw ApiException.certificateMismatch();

    final probe = RaindropChannel.firstContact(host: host, port: port);
    try {
      final info = await UsersApi(probe).serverInfo();
      final presented = probe.pinner.observedFingerprint;
      if (presented == null || !_vouches(pinnedKey, info, presented)) {
        throw ApiException.certificateMismatch();
      }

      await store.pinFingerprint(serverId, presented);
      return presented;
    } finally {
      await probe.close();
    }
  }

  /// Brings [serverId]'s pins up to what an accepted connection to it showed,
  /// whether [pinner] or the system accepted the certificate:
  ///
  /// - with no certificate pinned, the one presented is. That is a first
  ///   connection, or a server added by a build that did not pin certificates
  ///   the system trusts;
  /// - a certificate the system trusts that has taken the pinned one's place is
  ///   pinned instead when the pinned identity key signed it. The old one is
  ///   then no longer accepted for having been pinned;
  /// - with no identity key pinned, the server's is, if it signed the
  ///   certificate the server speaks of.
  ///
  /// [ask] fetches what the server says about itself, over that connection. It
  /// is not called when there is nothing to do. Returns whether a pin was
  /// missing and now is there.
  static Future<bool> settlePins({
    required String serverId,
    required CertificatePinner pinner,
    required Future<ServerInfo> Function() ask,
    SecureStore store = const SecureStore(),
  }) async {
    final pinned = await store.pinnedFingerprint(serverId);
    final pinnedKey = await store.pinnedIdentityKey(serverId);
    final before = pinner.observedFingerprint;
    if (pinned != null &&
        pinnedKey != null &&
        (before == null || CertificatePinner.matches(pinned, before))) {
      return false;
    }

    final info = await ask();
    final presented = pinner.observedFingerprint;
    if (presented == null) return false;

    var added = false;
    if (pinned == null) {
      await store.pinFingerprint(serverId, presented);
      added = true;
    } else if (pinnedKey != null &&
        !CertificatePinner.matches(pinned, presented) &&
        _vouches(pinnedKey, info, presented)) {
      await store.pinFingerprint(serverId, presented);
      pinner.pin(presented);
    }

    final key = info.identityKey;
    // The system vouches for the connection, so the key is the server's even
    // when a proxy in front of it presents another certificate.
    final signed = pinner.systemTrusts ? info.tlsFingerprint : presented;
    if (pinnedKey == null &&
        key != null &&
        signed != null &&
        _vouches(key, info, signed)) {
      await store.pinIdentityKey(serverId, key);
      added = true;
    }
    return added;
  }

  /// Whether the server [info] is of has the identity key [key], and signed
  /// [fingerprint] with it as its own certificate's.
  static bool _vouches(Uint8List key, ServerInfo info, String fingerprint) {
    final own = info.identityKey;
    return own != null &&
        _equal(own, key) &&
        info.tlsBindingSignature != null &&
        isConsistent(info, fingerprint);
  }

  static BigInt _unsigned(Uint8List bytes) {
    var result = BigInt.zero;
    for (final b in bytes) {
      result = (result << 8) | BigInt.from(b);
    }
    return result;
  }

  static bool _equal(Uint8List a, Uint8List b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }
}
