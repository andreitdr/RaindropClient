// This is a generated file - do not edit.
//
// Generated from raindrop/v1/text.proto.

// @dart = 3.3

// ignore_for_file: annotate_overrides, camel_case_types, comment_references
// ignore_for_file: constant_identifier_names
// ignore_for_file: curly_braces_in_flow_control_structures
// ignore_for_file: deprecated_member_use_from_same_package, library_prefixes
// ignore_for_file: non_constant_identifier_names, prefer_relative_imports

import 'dart:core' as $core;

import 'package:protobuf/protobuf.dart' as $pb;

/// Where a report stands. A closed set: a value this build does not know decodes to UNSPECIFIED, which
/// reads as open.
class ReportStatus extends $pb.ProtobufEnum {
  static const ReportStatus REPORT_STATUS_UNSPECIFIED =
      ReportStatus._(0, _omitEnumNames ? '' : 'REPORT_STATUS_UNSPECIFIED');

  /// Nobody has dealt with it yet.
  static const ReportStatus REPORT_STATUS_OPEN =
      ReportStatus._(1, _omitEnumNames ? '' : 'REPORT_STATUS_OPEN');

  /// An administrator acted on it.
  static const ReportStatus REPORT_STATUS_RESOLVED =
      ReportStatus._(2, _omitEnumNames ? '' : 'REPORT_STATUS_RESOLVED');

  /// An administrator decided it needed nothing.
  static const ReportStatus REPORT_STATUS_DISMISSED =
      ReportStatus._(3, _omitEnumNames ? '' : 'REPORT_STATUS_DISMISSED');

  static const $core.List<ReportStatus> values = <ReportStatus>[
    REPORT_STATUS_UNSPECIFIED,
    REPORT_STATUS_OPEN,
    REPORT_STATUS_RESOLVED,
    REPORT_STATUS_DISMISSED,
  ];

  static final $core.List<ReportStatus?> _byValue =
      $pb.ProtobufEnum.$_initByValueList(values, 3);
  static ReportStatus? valueOf($core.int value) =>
      value < 0 || value >= _byValue.length ? null : _byValue[value];

  const ReportStatus._(super.value, super.name);
}

const $core.bool _omitEnumNames =
    $core.bool.fromEnvironment('protobuf.omit_enum_names');
