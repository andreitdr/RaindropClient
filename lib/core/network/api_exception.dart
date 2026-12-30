import 'package:fixnum/fixnum.dart';
import 'package:grpc/grpc.dart';
import 'package:protobuf/protobuf.dart';

/// Thrown for every failure that reaches API-calling code: a refusal from the
/// server, a transport failure, or a client-side TLS pin mismatch. UI code
/// branches on [code] — the server's error code (`username_taken`,
/// `invalid_credentials`, …, every one listed in RaindropProto's
/// `docs/errors.md`), or one of this client's own (`certificate_mismatch`,
/// `network_error`) — and shows [message], which the server writes for people.
class ApiException implements Exception {
  const ApiException(
    this.statusCode,
    this.code,
    this.message, {
    this.retryAfter,
    this.metadata = const {},
  });

  /// The gRPC status code ([StatusCode]), or 0 for a failure that never
  /// reached the server. For logs and the odd generic decision only: [code]
  /// is the contract.
  final int statusCode;
  final String code;
  final String message;

  /// How long the server asked the caller to wait before trying again — sent
  /// with `rate_limited` as a `google.rpc.RetryInfo` — or null when it did
  /// not say.
  final Duration? retryAfter;

  /// The refusal's `ErrorInfo.metadata`: machine-readable facts beyond [code],
  /// such as `until` on a kick.
  final Map<String, String> metadata;

  /// The server refused because the caller is calling too often; [retryAfter]
  /// says for how long, when it said.
  bool get isRateLimited => code == 'rate_limited';

  /// The `ErrorInfo.domain` every Raindrop refusal carries.
  static const errorDomain = 'raindrop';

  /// The Raindrop error code in [error]'s `grpc-status-details-bin` trailer —
  /// the `reason` of a `google.rpc.ErrorInfo` from [errorDomain] — or null
  /// when the failure carries none.
  ///
  /// Read by type name and field number rather than through `ErrorInfo`
  /// itself: package:grpc decodes the trailer with its own copy of
  /// `error_details.proto`, which it does not export.
  static String? reasonOf(GrpcError error) {
    for (final detail in error.details ?? const []) {
      if (detail.info_.qualifiedMessageName != 'google.rpc.ErrorInfo') continue;
      final reason = detail.getFieldOrNull(1); // reason
      final domain = detail.getFieldOrNull(2); // domain
      if (domain == errorDomain && reason is String && reason.isNotEmpty) {
        return reason;
      }
    }
    return null;
  }

  /// The delay in [error]'s `google.rpc.RetryInfo`, or null when it has none.
  /// Read by field number for the same reason as [reasonOf].
  static Duration? retryAfterOf(GrpcError error) {
    for (final detail in error.details ?? const []) {
      if (detail.info_.qualifiedMessageName != 'google.rpc.RetryInfo') continue;
      final delay = detail.getFieldOrNull(1); // retry_delay
      if (delay is! GeneratedMessage) continue;
      final seconds = delay.getFieldOrNull(
        1,
      ); // google.protobuf.Duration.seconds
      final nanos = delay.getFieldOrNull(2); // google.protobuf.Duration.nanos
      return Duration(
        seconds: seconds is Int64 ? seconds.toInt() : 0,
        microseconds: nanos is int ? nanos ~/ 1000 : 0,
      );
    }
    return null;
  }

  /// The `metadata` of [error]'s Raindrop `ErrorInfo`, or an empty map.
  static Map<String, String> metadataOf(GrpcError error) {
    for (final detail in error.details ?? const []) {
      if (detail.info_.qualifiedMessageName != 'google.rpc.ErrorInfo') continue;
      if (detail.getFieldOrNull(2) != errorDomain) continue; // domain
      final metadata = detail.getFieldOrNull(3); // metadata
      if (metadata is Map) {
        return {
          for (final entry in metadata.entries)
            if (entry.key is String && entry.value is String)
              entry.key as String: entry.value as String,
        };
      }
    }
    return const {};
  }

  factory ApiException.certificateMismatch() => const ApiException(
    0,
    'certificate_mismatch',
    "This server's TLS certificate is not the one this device knows it by, "
        'and your system does not trust it either. It may have changed '
        'legitimately (ask the owner), or this network connection may not be '
        'trustworthy.',
  );

  factory ApiException.network(Object error) =>
      ApiException(0, 'network_error', 'Could not reach the server: $error');

  bool get isCertificateMismatch => code == 'certificate_mismatch';

  /// The server could not be reached, or did not answer in time.
  bool get isNetworkError => code == 'network_error';

  @override
  String toString() => message;
}
