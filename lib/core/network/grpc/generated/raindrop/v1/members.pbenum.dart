// This is a generated file - do not edit.
//
// Generated from raindrop/v1/members.proto.

// @dart = 3.3

// ignore_for_file: annotate_overrides, camel_case_types, comment_references
// ignore_for_file: constant_identifier_names
// ignore_for_file: curly_braces_in_flow_control_structures
// ignore_for_file: deprecated_member_use_from_same_package, library_prefixes
// ignore_for_file: non_constant_identifier_names, prefer_relative_imports

import 'dart:core' as $core;

import 'package:protobuf/protobuf.dart' as $pb;

/// How a member was removed. A closed set: an unknown value decodes to UNSPECIFIED.
class RemovalKind extends $pb.ProtobufEnum {
  static const RemovalKind REMOVAL_KIND_UNSPECIFIED =
      RemovalKind._(0, _omitEnumNames ? '' : 'REMOVAL_KIND_UNSPECIFIED');

  /// Out until a time the moderator chose.
  static const RemovalKind REMOVAL_KIND_KICK =
      RemovalKind._(1, _omitEnumNames ? '' : 'REMOVAL_KIND_KICK');

  /// Out until somebody lifts it.
  static const RemovalKind REMOVAL_KIND_BAN =
      RemovalKind._(2, _omitEnumNames ? '' : 'REMOVAL_KIND_BAN');

  static const $core.List<RemovalKind> values = <RemovalKind>[
    REMOVAL_KIND_UNSPECIFIED,
    REMOVAL_KIND_KICK,
    REMOVAL_KIND_BAN,
  ];

  static final $core.List<RemovalKind?> _byValue =
      $pb.ProtobufEnum.$_initByValueList(values, 2);
  static RemovalKind? valueOf($core.int value) =>
      value < 0 || value >= _byValue.length ? null : _byValue[value];

  const RemovalKind._(super.value, super.name);
}

/// Whether a member is around right now. Derived from their sessions and event streams, never stored.
/// Clients sort by their own copy of the display order (online first), not by these numbers, and treat
/// a value they do not know as offline.
class Presence extends $pb.ProtobufEnum {
  static const Presence PRESENCE_UNSPECIFIED =
      Presence._(0, _omitEnumNames ? '' : 'PRESENCE_UNSPECIFIED');
  static const Presence PRESENCE_ONLINE =
      Presence._(1, _omitEnumNames ? '' : 'PRESENCE_ONLINE');
  static const Presence PRESENCE_OFFLINE =
      Presence._(2, _omitEnumNames ? '' : 'PRESENCE_OFFLINE');

  static const $core.List<Presence> values = <Presence>[
    PRESENCE_UNSPECIFIED,
    PRESENCE_ONLINE,
    PRESENCE_OFFLINE,
  ];

  static final $core.List<Presence?> _byValue =
      $pb.ProtobufEnum.$_initByValueList(values, 2);
  static Presence? valueOf($core.int value) =>
      value < 0 || value >= _byValue.length ? null : _byValue[value];

  const Presence._(super.value, super.name);
}

const $core.bool _omitEnumNames =
    $core.bool.fromEnvironment('protobuf.omit_enum_names');
