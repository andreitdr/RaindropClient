import 'dart:io';

import 'package:crypto/crypto.dart';

/// Implements the same trust-on-first-use model the server documents for
/// SSH-style pinning: the first connection to a server accepts whatever
/// certificate it presents and records its fingerprint; every connection
/// after that requires an exact match, matching how the server computes it
/// (`Convert.ToHexString(SHA256.HashData(certificate.RawData))` — uppercase
/// hex of the SHA-256 over the DER-encoded certificate, no separators).
///
/// A certificate the system trusts by itself (one from Let's Encrypt, say) is
/// always accepted, so its owner can renew it, and is recorded all the same:
/// a server known without a certificate would be open to anybody with one
/// they made themselves. That is why a server without a pin is held to the
/// system's trust, and only [CertificatePinner.firstContact] takes the first
/// certificate it is shown.
///
/// It opens the connection itself ([connect]) and looks at the certificate the
/// finished handshake presented. dart:io's `onBadCertificate` alone would not
/// do: it is only told of certificates the system does *not* trust.
class CertificatePinner {
  /// For a server this app knows. With no [pinnedFingerprint], one added by a
  /// build that did not pin certificates the system trusts, it accepts those
  /// alone.
  CertificatePinner({required String? pinnedFingerprint})
    : _pinned = pinnedFingerprint,
      _acceptsAny = false;

  /// For a server this app has never spoken to, whose first certificate is
  /// taken on trust. Later connections are held to that one.
  CertificatePinner.firstContact() : _acceptsAny = true;

  /// Whether a certificate that nothing vouches for is accepted while none is
  /// pinned.
  final bool _acceptsAny;

  String? _pinned;

  /// The certificate this server is held to: the one pinned for it before, or
  /// else the first one accepted. Null until then.
  String? get pinnedFingerprint => _pinned;

  /// The fingerprint of the certificate the last connection was presented,
  /// whether or not it was accepted. Null until there was one.
  String? get observedFingerprint => _observed;
  String? _observed;

  /// Whether the system trusted that certificate by itself. It may be that of
  /// a proxy in front of the server then, and not the one the server speaks of.
  bool get systemTrusts => _systemTrusts;
  bool _systemTrusts = false;

  /// Whether the last certificate was refused — how a failed connection is
  /// told apart from a pin mismatch, since the transport reports both as a
  /// failure to connect.
  bool get rejected => _rejected;
  bool _rejected = false;

  /// Holds later connections to [fingerprint].
  void pin(String fingerprint) => _pinned = fingerprint;

  /// Opens a TLS connection to [host], and closes it again with a
  /// [HandshakeException] when its certificate is not accepted. Nothing is sent
  /// over it before that is settled.
  Future<SecureSocket> connect(
    String host,
    int port, {
    required List<String> protocols,
    Duration? timeout,
  }) async {
    _rejected = false;
    var systemTrusts = true;
    final socket = await SecureSocket.connect(
      host,
      port,
      timeout: timeout,
      supportedProtocols: protocols,
      // Only called when the system does not trust the certificate. The
      // handshake goes on either way, to see which one it is.
      onBadCertificate: (_) {
        systemTrusts = false;
        return true;
      },
    );
    final certificate = socket.peerCertificate;
    if (certificate == null ||
        !_accepts(fingerprintOf(certificate), systemTrusts)) {
      socket.destroy();
      throw const HandshakeException('The certificate was not accepted.');
    }
    return socket;
  }

  bool _accepts(String presented, bool systemTrusts) {
    final pinned = _pinned;
    final accepted =
        systemTrusts ||
        (pinned == null ? _acceptsAny : matches(presented, pinned));
    _observed = presented;
    _systemTrusts = systemTrusts;
    _rejected = !accepted;
    if (accepted) _pinned ??= presented;
    return accepted;
  }

  /// [certificate]'s fingerprint, as this client writes it down.
  static String fingerprintOf(X509Certificate certificate) =>
      sha256.convert(certificate.der).toString();

  /// Whether two fingerprints are the same certificate's, however they are
  /// written.
  static bool matches(String a, String b) => normalize(a) == normalize(b);

  /// Lower-case hex with no separators, so a fingerprint copied from the
  /// server's console (colon-separated, upper case) compares equal.
  static String normalize(String fingerprint) =>
      fingerprint.toLowerCase().replaceAll(RegExp('[^0-9a-f]'), '');
}
