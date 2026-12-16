// This is a generated file - do not edit.
//
// Generated from raindrop/v1/devices.proto.

// @dart = 3.3

// ignore_for_file: annotate_overrides, camel_case_types, comment_references
// ignore_for_file: constant_identifier_names
// ignore_for_file: curly_braces_in_flow_control_structures
// ignore_for_file: deprecated_member_use_from_same_package, library_prefixes
// ignore_for_file: non_constant_identifier_names, prefer_relative_imports

import 'dart:core' as $core;

import 'package:protobuf/protobuf.dart' as $pb;

/// Why an account's identity key changed.
class IdentityResetReason extends $pb.ProtobufEnum {
  /// Unknown, or an older server.
  static const IdentityResetReason IDENTITY_RESET_REASON_UNSPECIFIED =
      IdentityResetReason._(
          0, _omitEnumNames ? '' : 'IDENTITY_RESET_REASON_UNSPECIFIED');

  /// The server's owner let a new identity take the account over (a claim code).
  static const IdentityResetReason IDENTITY_RESET_REASON_CLAIMED =
      IdentityResetReason._(
          1, _omitEnumNames ? '' : 'IDENTITY_RESET_REASON_CLAIMED');

  /// The person replaced it with their recovery words.
  static const IdentityResetReason IDENTITY_RESET_REASON_RECOVERY_WORDS =
      IdentityResetReason._(
          2, _omitEnumNames ? '' : 'IDENTITY_RESET_REASON_RECOVERY_WORDS');

  static const $core.List<IdentityResetReason> values = <IdentityResetReason>[
    IDENTITY_RESET_REASON_UNSPECIFIED,
    IDENTITY_RESET_REASON_CLAIMED,
    IDENTITY_RESET_REASON_RECOVERY_WORDS,
  ];

  static final $core.List<IdentityResetReason?> _byValue =
      $pb.ProtobufEnum.$_initByValueList(values, 2);
  static IdentityResetReason? valueOf($core.int value) =>
      value < 0 || value >= _byValue.length ? null : _byValue[value];

  const IdentityResetReason._(super.value, super.name);
}

const $core.bool _omitEnumNames =
    $core.bool.fromEnvironment('protobuf.omit_enum_names');
