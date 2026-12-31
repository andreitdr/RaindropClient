// Certificates made as a test runs, so that none of them expires: ones a server
// makes itself, as Raindrop's do, and ones from an authority that the system of
// this test trusts, as it does Let's Encrypt's.
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:pointycastle/export.dart';
import 'package:raindrop_client/core/network/server_trust.dart';

/// A P-256 key pair.
class TestKey {
  TestKey() {
    final random = FortunaRandom()
      ..seed(
        KeyParameter(
          Uint8List.fromList(List.generate(32, (_) => _random.nextInt(256))),
        ),
      );
    final generator = ECKeyGenerator()
      ..init(ParametersWithRandom(ECKeyGeneratorParameters(_curve), random));
    _pair = generator.generateKeyPair();
  }

  static final _random = Random.secure();
  static final _curve = ECCurve_secp256r1();

  late final AsymmetricKeyPair<ECPublicKey, ECPrivateKey> _pair;

  /// The uncompressed point, as a server sends its identity key.
  Uint8List get publicKey => _pair.publicKey.Q!.getEncoded(false);

  Uint8List get _private => _fixed(_pair.privateKey.d!);

  ECSignature _sign(List<int> message) =>
      (ECDSASigner(SHA256Digest(), HMac(SHA256Digest(), 64))
                ..init(true, PrivateKeyParameter(_pair.privateKey)))
              .generateSignature(Uint8List.fromList(message))
          as ECSignature;

  /// What a server with this identity key signs [certificate] with.
  Uint8List vouchFor(TestCertificate certificate) {
    final signature = _sign(
      utf8.encode(ServerTrust.bindingContext + certificate.fingerprint),
    );
    return Uint8List.fromList([..._fixed(signature.r), ..._fixed(signature.s)]);
  }

  static Uint8List _fixed(BigInt value) {
    final hex = value.toRadixString(16).padLeft(64, '0');
    return Uint8List.fromList([
      for (var i = 0; i < 64; i += 2)
        int.parse(hex.substring(i, i + 2), radix: 16),
    ]);
  }
}

/// A certificate for `localhost`, with its key.
class TestCertificate {
  TestCertificate._(this.der, this.key);

  /// One its server made itself, which no system trusts.
  factory TestCertificate.selfSigned() {
    final key = TestKey();
    return _issue(subject: 'Raindrop', key: key, issuer: 'Raindrop', by: key);
  }

  final Uint8List der;
  final TestKey key;

  /// As the client writes it.
  String get fingerprint => crypto.sha256.convert(der).toString();

  Uint8List get pem => _pem('CERTIFICATE', der);

  Uint8List get privateKeyPem => _pem(
    'PRIVATE KEY',
    _sequence([
      _integer([0]),
      _keyType,
      _tlv(
        0x04,
        _sequence([
          _integer([1]),
          _tlv(0x04, key._private),
        ]),
      ),
    ]),
  );
}

/// An authority whose certificates the system trusts, once [trust] was called.
class TestAuthority {
  final _key = TestKey();
  late final _certificate = _issue(
    subject: _name,
    key: _key,
    issuer: _name,
    by: _key,
    authority: true,
  );

  static const _name = 'Test Authority';

  /// Has this isolate trust it as it does the system's own authorities.
  void trust() => SecurityContext.defaultContext.setTrustedCertificatesBytes(
    _certificate.pem,
  );

  TestCertificate issue() =>
      _issue(subject: 'localhost', key: TestKey(), issuer: _name, by: _key);
}

TestCertificate _issue({
  required String subject,
  required TestKey key,
  required String issuer,
  required TestKey by,
  bool authority = false,
}) {
  final now = DateTime.now().toUtc();
  final body = _sequence([
    _tlv(0xa0, _integer([2])),
    _integer([1, for (var i = 0; i < 8; i++) TestKey._random.nextInt(256)]),
    _signatureType,
    _nameOf(issuer),
    _sequence([
      _time(now.subtract(const Duration(days: 1))),
      _time(now.add(const Duration(days: 90))),
    ]),
    _nameOf(subject),
    _sequence([_keyType, _bits(key.publicKey)]),
    _tlv(
      0xa3,
      _sequence([
        if (authority)
          _extension(
            [0x55, 0x1d, 0x13],
            _sequence([
              _tlv(0x01, [0xff]),
            ]),
          )
        else ...[
          _extension([
            0x55,
            0x1d,
            0x11,
          ], _sequence([_tlv(0x82, ascii.encode('localhost'))])),
          // For servers.
          _extension(
            [0x55, 0x1d, 0x25],
            _sequence([
              _tlv(0x06, [0x2b, 6, 1, 5, 5, 7, 3, 1]),
            ]),
          ),
        ],
      ]),
    ),
  ]);
  final signature = by._sign(body);
  return TestCertificate._(
    _sequence([
      body,
      _signatureType,
      _bits(
        _sequence([
          _integer(TestKey._fixed(signature.r)),
          _integer(TestKey._fixed(signature.s)),
        ]),
      ),
    ]),
    key,
  );
}

// ── DER ──

/// ecPublicKey on P-256.
final _keyType = _sequence([
  _tlv(0x06, [0x2a, 0x86, 0x48, 0xce, 0x3d, 2, 1]),
  _tlv(0x06, [0x2a, 0x86, 0x48, 0xce, 0x3d, 3, 1, 7]),
]);

/// ecdsa-with-SHA256.
final _signatureType = _sequence([
  _tlv(0x06, [0x2a, 0x86, 0x48, 0xce, 0x3d, 4, 3, 2]),
]);

Uint8List _tlv(int tag, List<int> content) {
  final length = content.length;
  return Uint8List.fromList([
    tag,
    if (length < 0x80)
      length
    else if (length < 0x100) ...[
      0x81,
      length,
    ] else ...[
      0x82,
      length >> 8,
      length & 0xff,
    ],
    ...content,
  ]);
}

Uint8List _sequence(List<List<int>> parts) =>
    _tlv(0x30, [for (final part in parts) ...part]);

/// A positive one, in the fewest bytes that say so.
Uint8List _integer(List<int> value) {
  final digits = value.skipWhile((byte) => byte == 0).toList();
  return _tlv(0x02, [if (digits.isEmpty || digits.first > 0x7f) 0, ...digits]);
}

Uint8List _bits(List<int> content) => _tlv(0x03, [0, ...content]);

Uint8List _nameOf(String commonName) => _sequence([
  _tlv(
    0x31,
    _sequence([
      _tlv(0x06, [0x55, 4, 3]),
      _tlv(0x0c, utf8.encode(commonName)),
    ]),
  ),
]);

Uint8List _time(DateTime time) {
  String two(int value) => value.toString().padLeft(2, '0');
  return _tlv(
    0x17,
    ascii.encode(
      '${two(time.year % 100)}${two(time.month)}${two(time.day)}'
      '${two(time.hour)}${two(time.minute)}${two(time.second)}Z',
    ),
  );
}

Uint8List _extension(List<int> id, Uint8List value) =>
    _sequence([_tlv(0x06, id), _tlv(0x04, value)]);

Uint8List _pem(String label, List<int> der) => ascii.encode(
  '-----BEGIN $label-----\n${base64.encode(der)}\n-----END $label-----\n',
);
