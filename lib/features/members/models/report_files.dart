import 'package:mime/mime.dart';

import '../../../core/crypto/attachment_cipher.dart';
import '../../../core/crypto/message_payload.dart';
import '../../../core/network/text_messages_api.dart';
import '../../chat/models/message.dart';

/// The files of [report] as the chat's own previews show them, each fetched
/// through the report ([ChatAttachment.reportId]) rather than its channel.
///
/// Nothing proves what the author called a file, so a reporter could make a
/// name up: they are numbered instead, with the type and size the server
/// stored. One without a key has no descriptor, and shows as not available.
List<ChatAttachment> reportAttachments(MessageReport report) {
  final attachments = <ChatAttachment>[];
  for (final (index, file) in report.files.indexed) {
    if (file.isThumbnail) continue;
    final number = attachments.length + 1;
    final name = file.extension.isEmpty
        ? 'Reported file $number'
        : 'Reported file $number.${file.extension}';
    final mimeType = lookupMimeType(name) ?? 'application/octet-stream';
    final size = attachmentPlaintextLength(file.ciphertextSize);
    // A file's preview follows it, as in the message.
    final next = report.files.elementAtOrNull(index + 1);
    final preview = next != null && next.isThumbnail ? next : null;
    attachments.add(
      ChatAttachment(
        name: name,
        size: size,
        mimeType: mimeType,
        reportId: report.reportId,
        descriptor: switch (file.key) {
          null => null,
          final key => AttachmentDescriptor(
            attachmentId: file.attachmentId,
            key: key,
            name: name,
            mimeType: mimeType,
            size: size,
            ciphertextSha256: file.ciphertextSha256,
            thumbnail: switch (preview?.key) {
              null => null,
              final previewKey => ThumbnailDescriptor(
                attachmentId: preview!.attachmentId,
                key: previewKey,
                ciphertextSha256: preview.ciphertextSha256,
              ),
            },
          ),
        },
        serverRef: MessageAttachmentRef(
          attachmentId: file.attachmentId,
          kind: file.kind,
          extension: file.extension,
          ciphertextSize: file.ciphertextSize,
          ciphertextSha256: file.ciphertextSha256,
        ),
      ),
    );
  }
  return attachments;
}
