/// The rules a username must satisfy, mirroring `UsernamePolicy` in
/// `RaindropServer/Users/UsernamePolicy.cs`.
///
/// This exists only so the username dialog can say what is wrong before a
/// round trip. The server stays the authority — it also enforces uniqueness,
/// which no client can — and whatever it answers is shown as-is.
const kUsernameMinLength = 3;
const kUsernameMaxLength = 32;

/// Why [username] is not an acceptable username, or null when it is. It is
/// judged trimmed, as the server does.
String? validateUsername(String? username) {
  final trimmed = username?.trim() ?? '';
  if (trimmed.isEmpty) return 'A username is required.';

  if (trimmed.length < kUsernameMinLength ||
      trimmed.length > kUsernameMaxLength) {
    return 'A username must be between $kUsernameMinLength and '
        '$kUsernameMaxLength characters long.';
  }

  if (!_allowed.hasMatch(trimmed)) {
    return 'A username may only contain letters, digits, and the '
        'characters _ . -';
  }

  if (!_alphanumeric.hasMatch(trimmed[0]) ||
      !_alphanumeric.hasMatch(trimmed[trimmed.length - 1])) {
    return 'A username must start and end with a letter or a digit.';
  }

  if (_twoSeparators.hasMatch(trimmed)) {
    return 'A username may not contain two separators in a row.';
  }

  return null;
}

final _allowed = RegExp(r'^[A-Za-z0-9_.\-]+$');
final _alphanumeric = RegExp(r'^[A-Za-z0-9]$');
final _twoSeparators = RegExp(r'[_.\-]{2}');
