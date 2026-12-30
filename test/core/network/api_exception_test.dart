import 'package:fixnum/fixnum.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grpc/grpc.dart';
import 'package:protobuf/protobuf.dart';
import 'package:protobuf/well_known_types/google/protobuf/duration.pb.dart'
    as wkt;
import 'package:raindrop_client/core/network/api_exception.dart';
import 'package:raindrop_client/core/network/raindrop_channel.dart';

/// A message of any shape, standing in for the `google.rpc` detail types
/// package:grpc decodes a status's trailer into (its own copies, which it
/// does not export) — matched, as the client matches them, by name and field
/// number.
class _Detail extends GeneratedMessage {
  _Detail(this._info);

  final BuilderInfo _info;

  @override
  BuilderInfo get info_ => _info;

  @override
  _Detail createEmptyInstance() => _Detail(_info);

  @override
  _Detail clone() => _Detail(_info)..mergeFromMessage(this);
}

const _rpc = PackageName('google.rpc');

_Detail _errorInfo(String reason, {Map<String, String> metadata = const {}}) {
  final info = BuilderInfo('ErrorInfo', package: _rpc)
    ..aOS(1, 'reason')
    ..aOS(2, 'domain')
    ..m<String, String>(
      3,
      'metadata',
      entryClassName: 'ErrorInfo.MetadataEntry',
      keyFieldType: PbFieldType.OS,
      valueFieldType: PbFieldType.OS,
      packageName: _rpc,
    );
  final message = _Detail(info)
    ..setField(1, reason)
    ..setField(2, ApiException.errorDomain);
  (message.getField(3) as Map<String, String>).addAll(metadata);
  return message;
}

_Detail _retryInfo(Duration delay) {
  final info = BuilderInfo('RetryInfo', package: _rpc)
    ..aOM<wkt.Duration>(1, 'retryDelay', subBuilder: wkt.Duration.new);
  return _Detail(info)..setField(
    1,
    wkt.Duration(
      seconds: Int64(delay.inSeconds),
      nanos: (delay.inMicroseconds % 1000000) * 1000,
    ),
  );
}

void main() {
  final channel = RaindropChannel.firstContact(host: 'localhost', port: 1);
  tearDownAll(channel.close);

  test('a rate-limited refusal carries how long the server asked to wait', () {
    final error = channel.translate(
      GrpcError.custom(
        StatusCode.resourceExhausted,
        'You are doing that too often.',
        [
          _errorInfo('rate_limited'),
          _retryInfo(const Duration(seconds: 7, milliseconds: 500)),
        ],
      ),
    );

    expect(error.code, 'rate_limited');
    expect(error.isRateLimited, isTrue);
    expect(error.retryAfter, const Duration(seconds: 7, milliseconds: 500));
  });

  test(
    'a refusal without a RetryInfo has no wait, and its metadata is read',
    () {
      final error = channel.translate(
        GrpcError.custom(StatusCode.permissionDenied, 'Removed.', [
          _errorInfo('banned', metadata: {'until': '2026-12-06T12:00:00Z'}),
        ]),
      );

      expect(error.code, 'banned');
      expect(error.retryAfter, isNull);
      expect(error.metadata, {'until': '2026-12-06T12:00:00Z'});
    },
  );
}
