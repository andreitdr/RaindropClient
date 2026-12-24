import 'dart:typed_data';

import 'crypto_engine.dart';
import 'message_payload.dart';

/// Whether [payload] is something its sender could not be held to: it has no
/// attestation, or not one the server would take. Administrators could then
/// never be shown who wrote it, so nobody is shown what it says.
///
/// Every version of this app attests what it sends, so this is the work of
/// another one. Only what shows words or files needs an attestation: a
/// reaction is one character and has none, and a kind this build does not know
/// shows nothing. A new way of attesting therefore needs a new
/// [MessagePayload.type], or this build would hide it.
///
/// [senderDeviceId] and [certificate] are what the encryption proves, and
/// [statedDeviceId] is who the server says sent it: a report is checked
/// against that device, so another one's attestation is no good. Without a
/// [certificate] (a message from before they were kept, whose sender's device
/// is gone) an attestation cannot be checked, and is given the benefit of the
/// doubt.
Future<bool> isUnproven(
  CryptoEngine engine,
  MessagePayload payload, {
  required String channelId,
  required String senderDeviceId,
  required String? statedDeviceId,
  required Uint8List? certificate,
}) async {
  switch (payload.type) {
    case MessagePayload.textType:
    case MessagePayload.filesType:
    case MessagePayload.editType:
      break;
    default:
      return false;
  }
  final attestation = payload.attestation;
  if (attestation == null) return true;
  // Files are signed only in a message of files, so any other that carries some
  // would show what nothing proves.
  if (payload.files.isNotEmpty && !payload.attestsFiles) return true;
  if (statedDeviceId != null && statedDeviceId != senderDeviceId) return true;
  // Signed in lower case, which two languages can make of an odd id
  // differently: the server might then not recompute the bytes checked here.
  if (payload.attestsFiles &&
      !payload.attestedFiles.every((f) => _uuid.hasMatch(f.attachmentId))) {
    return true;
  }
  if (certificate == null) return false;
  return !await engine.verifyMessageAttestation(
    certificate: certificate,
    canonical: payload.attestationBytes(channelId),
    signature: attestation,
    withFiles: payload.attestsFiles,
  );
}

final _uuid = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
);
