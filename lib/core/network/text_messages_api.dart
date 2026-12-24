/// The app's view of `raindrop.v1.TextChannelService` (RaindropProto's
/// `text.proto`) — everything that is only true of *text* channels, kept apart
/// from `channels_api.dart` the same way the server keeps `Channels/Text/`
/// apart from `Channels/`.
library;

import 'dart:typed_data';

import 'grpc/protocol.dart' as pb;
import 'grpc/wire.dart';
import 'raindrop_channel.dart';

/// Messages can be edited and reacted to on this server.
const messageUpdatesCapability = 'messages.updates.v1';

/// Members can say they are writing on this server.
const typingCapability = 'typing.v1';

/// Messages can be pinned to their channel on this server.
const pinsCapability = 'messages.pins.v1';

/// Administrators can review reports on this server: every channel's at once,
/// paged and filtered by status, and resolve or dismiss them.
const reportsCapability = 'moderation.reports.v1';

/// A report can reveal the keys of the message's files, so administrators can
/// open them, and a message of files with no caption can be reported.
const reportFilesCapability = 'moderation.report_files.v1';

/// An encrypted file a message carries, as far as the server can describe it.
/// Its name, type and key are inside the message's ciphertext.
class MessageAttachmentRef {
  const MessageAttachmentRef({
    required this.attachmentId,
    required this.kind,
    required this.extension,
    required this.ciphertextSize,
    this.ciphertextSha256,
  });

  final String attachmentId;

  /// `file`, or `thumbnail` for a preview of another file in the message.
  final String kind;

  /// The extension the sender declared to the server. Compared with the name
  /// inside the encrypted message before anything is previewed.
  final String extension;
  final int ciphertextSize;
  final Uint8List? ciphertextSha256;

  factory MessageAttachmentRef.fromProto(pb.MessageAttachment m) =>
      MessageAttachmentRef(
        attachmentId: m.attachmentId,
        kind: Wire.attachmentKind(m.kind),
        extension: m.extension_3,
        ciphertextSize: m.ciphertextSize.toInt(),
        ciphertextSha256: Wire.optionalBytes(
          m.hasCiphertextSha256(),
          m.ciphertextSha256,
        ),
      );
}

/// A message as the server stored it.
///
/// A deleted message still arrives, with [content] null and [deleted] set:
/// the row survives so the message keeps its place in the conversation and
/// its link to the author's UUID. Render it as "message deleted" rather than
/// dropping it, or paging drifts.
///
/// [authorId] is a UUID, never a username — an account can be renamed or
/// erased and the message still points at the same person. Turn it into
/// something to show with `UserService.LookupUser` (`UsersApi.lookup`).
class ChannelMessage {
  const ChannelMessage({
    required this.messageId,
    required this.channelId,
    required this.authorId,
    required this.content,
    required this.sentAtUtc,
    required this.deleted,
    this.deletedAtUtc,
    this.deletedBy,
    this.ciphertext,
    this.epoch,
    this.senderDeviceId,
    this.attachments = const [],
    this.updates = const [],
    this.expiresAtUtc,
  });

  final String messageId;
  final String channelId;
  final String authorId;
  final String? content;
  final DateTime sentAtUtc;
  final bool deleted;
  final DateTime? deletedAtUtc;
  final String? deletedBy;

  /// For an end-to-end encrypted message: the MLS ciphertext, which only the
  /// channel group's members can decrypt. [content] is null for these. Null
  /// again once the message is deleted.
  final Uint8List? ciphertext;

  /// The MLS epoch an encrypted message was sent in; null for plaintext.
  final int? epoch;

  /// Which of the author's devices sent an encrypted message.
  final String? senderDeviceId;

  /// The encrypted files the message carries; empty for none, and once it is
  /// deleted.
  final List<MessageAttachmentRef> attachments;

  /// The edits and reactions to it, oldest first. Only history carries them:
  /// always empty in an event, which says nothing about them.
  final List<MessageUpdate> updates;

  /// When it disappears, in a channel whose messages do; null when it stays.
  final DateTime? expiresAtUtc;

  /// Whether the message was end-to-end encrypted (deleted or not).
  bool get encrypted => epoch != null;

  factory ChannelMessage.fromProto(pb.ChannelMessage m) => ChannelMessage(
    messageId: m.messageId,
    channelId: m.channelId,
    authorId: m.authorId,
    content: m.hasContent() ? m.content : null,
    sentAtUtc: Wire.time(m.sentAt),
    deleted: m.deleted,
    deletedAtUtc: Wire.optionalTime(m.hasDeletedAt(), m.deletedAt),
    deletedBy: m.hasDeletedBy() ? m.deletedBy : null,
    ciphertext: Wire.optionalBytes(m.hasCiphertext(), m.ciphertext),
    epoch: m.hasEpoch() ? m.epoch.toInt() : null,
    senderDeviceId: m.hasSenderDeviceId() ? m.senderDeviceId : null,
    attachments: [
      for (final a in m.attachments) MessageAttachmentRef.fromProto(a),
    ],
    updates: [for (final u in m.updates) MessageUpdate.fromProto(u)],
    expiresAtUtc: Wire.optionalTime(m.hasExpiresAt(), m.expiresAt),
  );
}

/// A message pinned to its channel. The server knows which message, never
/// what it says.
class MessagePin {
  const MessagePin({
    required this.messageId,
    required this.channelId,
    required this.pinnedBy,
    required this.pinnedAt,
  });

  final String messageId;
  final String channelId;
  final String pinnedBy;
  final DateTime pinnedAt;

  factory MessagePin.fromProto(pb.MessagePin m) => MessagePin(
    messageId: m.messageId,
    channelId: m.channelId,
    pinnedBy: m.pinnedBy,
    pinnedAt: Wire.time(m.pinnedAt),
  );
}

/// A pin and its message, as history gives it.
class PinnedMessage {
  const PinnedMessage({required this.pin, required this.message});

  final MessagePin pin;
  final ChannelMessage message;
}

/// An update to a message as the server stored it: an edit or a reaction,
/// which only [ciphertext] says, and only to the channel's members.
class MessageUpdate {
  const MessageUpdate({
    required this.updateId,
    required this.messageId,
    required this.channelId,
    required this.authorId,
    required this.sentAtUtc,
    required this.ciphertext,
    required this.epoch,
    required this.senderDeviceId,
    this.expiresAtUtc,
  });

  final String updateId;

  /// The message it updates.
  final String messageId;
  final String channelId;

  /// Who the server says sent it; the encryption proves it.
  final String authorId;
  final DateTime sentAtUtc;
  final Uint8List ciphertext;
  final int epoch;
  final String senderDeviceId;

  /// Its message's [ChannelMessage.expiresAtUtc]: it disappears with it.
  final DateTime? expiresAtUtc;

  factory MessageUpdate.fromProto(pb.MessageUpdate m) => MessageUpdate(
    updateId: m.updateId,
    messageId: m.messageId,
    channelId: m.channelId,
    authorId: m.authorId,
    sentAtUtc: Wire.time(m.sentAt),
    ciphertext: Uint8List.fromList(m.ciphertext),
    epoch: m.epoch.toInt(),
    senderDeviceId: m.senderDeviceId,
    expiresAtUtc: Wire.optionalTime(m.hasExpiresAt(), m.expiresAt),
  );
}

/// One page of a channel's updates by when they were sent, oldest first;
/// [nextCursor] leads further into the past.
class MessageUpdatesPage {
  const MessageUpdatesPage({required this.updates, this.nextCursor});

  final List<MessageUpdate> updates;
  final String? nextCursor;

  factory MessageUpdatesPage.fromProto(pb.ListMessageUpdatesResponse m) =>
      MessageUpdatesPage(
        updates: [for (final u in m.updates) MessageUpdate.fromProto(u)],
        nextCursor: m.hasNextCursor() ? m.nextCursor : null,
      );
}

/// Where a report stands.
enum ReportStatus {
  /// Nobody has dealt with it yet.
  open,

  /// An administrator acted on it.
  resolved,

  /// An administrator decided it needed nothing.
  dismissed;

  /// Off the wire: unspecified (an older server) or unknown reads as open.
  static ReportStatus fromProto(pb.ReportStatus status) => switch (status) {
    pb.ReportStatus.REPORT_STATUS_RESOLVED => resolved,
    pb.ReportStatus.REPORT_STATUS_DISMISSED => dismissed,
    _ => open,
  };

  pb.ReportStatus toProto() => switch (this) {
    open => pb.ReportStatus.REPORT_STATUS_OPEN,
    resolved => pb.ReportStatus.REPORT_STATUS_RESOLVED,
    dismissed => pb.ReportStatus.REPORT_STATUS_DISMISSED,
  };

  bool get isClosed => this != open;
}

/// A file of a reported message, or the preview its sender made of one
/// ([isThumbnail]). All but [key] is what the server stored when the file was
/// sent, so the reporter had no say in it.
class ReportedFile {
  const ReportedFile({
    required this.attachmentId,
    required this.kind,
    required this.extension,
    required this.ciphertextSize,
    required this.ciphertextSha256,
    this.key,
  });

  final String attachmentId;

  /// `file` or `thumbnail`.
  final String kind;

  /// As the sender declared it to the server; empty for none.
  final String extension;
  final int ciphertextSize;
  final Uint8List ciphertextSha256;

  /// The file's own key, as the reporter revealed it. Null when their app sent
  /// none, and once the server has erased it, a week after the report closed.
  final Uint8List? key;

  bool get isThumbnail => kind == 'thumbnail';

  factory ReportedFile.fromProto(pb.ReportedFile m) => ReportedFile(
    attachmentId: m.attachmentId,
    kind: Wire.attachmentKind(m.kind),
    extension: m.extension_3,
    ciphertextSize: m.ciphertextSize.toInt(),
    ciphertextSha256: Uint8List.fromList(m.ciphertextSha256),
    key: m.hasKey() && m.key.length == 32 ? Uint8List.fromList(m.key) : null,
  );
}

/// A reported message, for administrators. [body] was revealed by the
/// reporter and verified by the server against the author's device
/// attestation.
class MessageReport {
  const MessageReport({
    required this.reportId,
    required this.messageId,
    required this.channelId,
    required this.authorId,
    required this.senderDeviceId,
    required this.reporterId,
    required this.body,
    required this.reason,
    required this.messageSentAtUtc,
    required this.reportedAtUtc,
    this.status = ReportStatus.open,
    this.resolvedBy,
    this.resolvedAtUtc,
    this.resolutionNote,
    this.direct = false,
    this.files = const [],
  });

  final String reportId;
  final String messageId;
  final String channelId;
  final String authorId;
  final String senderDeviceId;
  final String reporterId;
  final String body;
  final String? reason;
  final DateTime messageSentAtUtc;
  final DateTime reportedAtUtc;
  final ReportStatus status;

  /// Who closed it; null while open, or when the server owner closed it at
  /// the console or on the web dashboard.
  final String? resolvedBy;
  final DateTime? resolvedAtUtc;
  final String? resolutionNote;

  /// The message was in a direct channel: nobody but its author can delete
  /// it, and only its two members can open it.
  final bool direct;

  /// The files the message carried, each followed by its preview.
  final List<ReportedFile> files;

  factory MessageReport.fromProto(pb.MessageReport m) => MessageReport(
    reportId: m.reportId,
    messageId: m.messageId,
    channelId: m.channelId,
    authorId: m.authorId,
    senderDeviceId: m.senderDeviceId,
    reporterId: m.reporterId,
    body: m.body,
    reason: m.hasReason() ? m.reason : null,
    messageSentAtUtc: Wire.time(m.messageSentAt),
    reportedAtUtc: Wire.time(m.reportedAt),
    status: ReportStatus.fromProto(m.status),
    resolvedBy: m.hasResolvedBy() ? m.resolvedBy : null,
    resolvedAtUtc: Wire.optionalTime(m.hasResolvedAt(), m.resolvedAt),
    resolutionNote: m.hasResolutionNote() ? m.resolutionNote : null,
    direct: m.direct,
    files: [for (final f in m.files) ReportedFile.fromProto(f)],
  );
}

/// One page of reports, newest reported first; [nextCursor] leads to older
/// ones and is null on the last page.
class ReportsPage {
  const ReportsPage({required this.reports, this.nextCursor});

  final List<MessageReport> reports;
  final String? nextCursor;

  factory ReportsPage.fromProto(pb.ListReportsResponse m) => ReportsPage(
    reports: [for (final r in m.reports) MessageReport.fromProto(r)],
    nextCursor: m.hasNextCursor() ? m.nextCursor : null,
  );
}

/// One page of a channel's history.
///
/// [messages] is in chronological order, oldest first, the way it is
/// rendered. Paging runs the other way: the first request returns the
/// *newest* page, and [nextCursor] leads further into the past until it
/// comes back null at the beginning of the channel. A page read around a
/// message (or after a cursor) also has [newerCursor], which leads back
/// towards the present until it comes back null at the newest message.
class MessageHistoryPage {
  const MessageHistoryPage({
    required this.channelId,
    required this.messages,
    this.nextCursor,
    this.newerCursor,
  });

  final String channelId;
  final List<ChannelMessage> messages;
  final String? nextCursor;
  final String? newerCursor;

  bool get hasMore => nextCursor != null;

  factory MessageHistoryPage.fromProto(pb.GetHistoryResponse m) =>
      MessageHistoryPage(
        channelId: m.channelId,
        messages: [
          for (final message in m.messages) ChannelMessage.fromProto(message),
        ],
        nextCursor: m.hasNextCursor() ? m.nextCursor : null,
        newerCursor: m.hasNewerCursor() ? m.newerCursor : null,
      );
}

/// `raindrop.v1.TextChannelService`. One instance per connected server, built
/// on that server's [RaindropChannel].
class TextMessagesApi {
  TextMessagesApi(this._channel)
    : _text = pb.TextChannelServiceClient(_channel.channel);

  final RaindropChannel _channel;
  final pb.TextChannelServiceClient _text;

  /// Posts a message and returns it as the server stored it, so the caller
  /// can swap its optimistic copy for the real id and timestamp.
  Future<ChannelMessage> send(
    String token, {
    required String channelId,
    required String content,
  }) async => ChannelMessage.fromProto(
    (await _channel.call(
      (o) => _text.sendMessage(
        pb.SendMessageRequest(channelId: channelId, content: content),
        options: o,
      ),
      token: token,
    )).message,
  );

  /// Posts an end-to-end encrypted message — the MLS ciphertext this
  /// device's group produced — and returns it as the server stored it. Throws
  /// `stale_epoch` when the group has moved on: catch up and encrypt again.
  ///
  /// [attachmentIds] are finished uploads (`AttachmentsApi.complete`) the
  /// message carries, in the order its payload lists them.
  Future<ChannelMessage> sendEncrypted(
    String token, {
    required String channelId,
    required Uint8List message,
    List<String> attachmentIds = const [],
  }) async => ChannelMessage.fromProto(
    (await _channel.call(
      (o) => _text.sendEncryptedMessage(
        pb.SendEncryptedMessageRequest(
          channelId: channelId,
          message: message,
          attachmentIds: attachmentIds,
        ),
        options: o,
      ),
      token: token,
    )).message,
  );

  /// Edits or reacts to a message, with the MLS ciphertext that says which.
  /// `stale_epoch` as for [sendEncrypted]; `too_many_updates` when the message
  /// has had as many as it may.
  Future<MessageUpdate> sendUpdate(
    String token, {
    required String messageId,
    required Uint8List update,
  }) async => MessageUpdate.fromProto(
    (await _channel.call(
      (o) => _text.sendMessageUpdate(
        pb.SendMessageUpdateRequest(messageId: messageId, update: update),
        options: o,
      ),
      token: token,
    )).update,
  );

  /// Takes an update back: this account's own, or anyone's with
  /// `manage_messages`. One already gone is not an error.
  Future<void> deleteUpdate(String token, {required String updateId}) =>
      _channel.call(
        (o) => _text.deleteMessageUpdate(
          pb.DeleteMessageUpdateRequest(updateId: updateId),
          options: o,
        ),
        token: token,
      );

  /// One page of a channel's updates, whichever messages they are to, newest
  /// page first: what a device that was away missed.
  Future<MessageUpdatesPage> updates(
    String token, {
    required String channelId,
    String? before,
    int? limit,
  }) async => MessageUpdatesPage.fromProto(
    await _channel.call(
      (o) => _text.listMessageUpdates(
        pb.ListMessageUpdatesRequest(
          channelId: channelId,
          before: before,
          limit: limit,
        ),
        options: o,
      ),
      token: token,
    ),
  );

  /// Pins a message to its channel. Needs `manage_messages`;
  /// `too_many_pins` past 50 in a channel.
  Future<MessagePin> pin(String token, {required String messageId}) async =>
      MessagePin.fromProto(
        (await _channel.call(
          (o) => _text.pinMessage(
            pb.PinMessageRequest(messageId: messageId),
            options: o,
          ),
          token: token,
        )).pin,
      );

  /// Unpins a message. One that is not pinned is not an error.
  Future<void> unpin(String token, {required String messageId}) =>
      _channel.call(
        (o) => _text.unpinMessage(
          pb.UnpinMessageRequest(messageId: messageId),
          options: o,
        ),
        token: token,
      );

  /// A channel's pinned messages, most recently pinned first.
  Future<List<PinnedMessage>> pins(
    String token, {
    required String channelId,
  }) async => [
    for (final p in (await _channel.call(
      (o) =>
          _text.listPins(pb.ListPinsRequest(channelId: channelId), options: o),
      token: token,
    )).pins)
      PinnedMessage(
        pin: MessagePin.fromProto(p.pin),
        message: ChannelMessage.fromProto(p.message),
      ),
  ];

  /// Tells everybody else in the channel that this account is writing there.
  Future<void> notifyTyping(String token, {required String channelId}) =>
      _channel.call(
        (o) => _text.notifyTyping(
          pb.NotifyTypingRequest(channelId: channelId),
          options: o,
        ),
        token: token,
      );

  /// Reports an end-to-end encrypted message to the server's administrators,
  /// revealing its text. [attestation] is the author's device signature from
  /// the message's payload over the other fields, which the server checks
  /// against that device's key — `invalid_attestation` if it does not match.
  ///
  /// [updateId]: the text is an edit's, as are the other fields.
  ///
  /// [revealedFiles]: the keys of the message's files and their previews, for
  /// administrators to open them. Needs the server's [reportFilesCapability].
  ///
  /// [senderCertificate]: the sending device's, as the encryption proved it,
  /// for a device whose key in the group is not the one the server knows.
  Future<void> report(
    String token, {
    required String messageId,
    required String body,
    required String clientMessageId,
    required DateTime clientSentAt,
    required String type,
    required Uint8List attestation,
    String? reason,
    String? updateId,
    List<({String attachmentId, Uint8List ciphertextSha256})>? attachments,
    List<({String attachmentId, Uint8List key})> revealedFiles = const [],
    Uint8List? senderCertificate,
  }) => _channel.call(
    (o) => _text.reportMessage(
      pb.ReportMessageRequest(
        messageId: messageId,
        body: body,
        clientMessageId: clientMessageId,
        clientSentAtUnixMs: Wire.int64(clientSentAt.millisecondsSinceEpoch),
        type: type,
        attestation: attestation,
        reason: reason,
        updateId: updateId,
        senderCertificate: senderCertificate,
        // Present only for a message that carries files, whose attestation is
        // the v2 one that also covers them — its presence is what says so.
        attestedFiles: attachments == null
            ? null
            : pb.AttestedFiles(
                attachments: [
                  for (final a in attachments)
                    pb.AttestedAttachment(
                      attachmentId: a.attachmentId,
                      ciphertextSha256: a.ciphertextSha256,
                    ),
                ],
              ),
        revealedFiles: [
          for (final f in revealedFiles)
            pb.RevealedFile(attachmentId: f.attachmentId, key: f.key),
        ],
      ),
      options: o,
    ),
    token: token,
  );

  /// One page of reported messages, newest reported first. With [channelId],
  /// that channel's; without, every channel's, direct channels' included.
  /// Either way only administrators may read them. [statuses] filters
  /// (empty: all) and [before] is a `nextCursor` from a previous page. All but
  /// [channelId] need the server's [reportsCapability].
  Future<ReportsPage> reports(
    String token, {
    String? channelId,
    Set<ReportStatus> statuses = const {},
    String? before,
    int? limit,
  }) async => ReportsPage.fromProto(
    await _channel.call(
      (o) => _text.listReports(
        pb.ListReportsRequest(
          channelId: channelId,
          statuses: [for (final s in statuses) s.toProto()],
          before: before,
          limit: limit,
        ),
        options: o,
      ),
      token: token,
    ),
  );

  /// Resolves or dismisses a report, with an optional [note], or reopens it
  /// ([ReportStatus.open]). Returns the report as it now stands. Needs the
  /// server's [reportsCapability].
  Future<MessageReport> resolveReport(
    String token, {
    required String reportId,
    required ReportStatus status,
    String? note,
  }) async => MessageReport.fromProto(
    (await _channel.call(
      (o) => _text.resolveReport(
        pb.ResolveReportRequest(
          reportId: reportId,
          status: status.toProto(),
          note: note,
        ),
        options: o,
      ),
      token: token,
    )).report,
  );

  /// One page of history. [before] is a `nextCursor` from a previous page —
  /// null asks for the newest messages. The cursor is opaque: pass it back
  /// untouched, never parse it.
  ///
  /// [aroundMessageId] asks for the page centred on that message instead, and
  /// [after] (a `newerCursor`) for the page after a previous one; both need the
  /// server's `history.around.v1`.
  Future<MessageHistoryPage> history(
    String token, {
    required String channelId,
    String? before,
    String? after,
    String? aroundMessageId,
    int? limit,
  }) async => MessageHistoryPage.fromProto(
    await _channel.call(
      (o) => _text.getHistory(
        pb.GetHistoryRequest(
          channelId: channelId,
          before: before,
          after: after,
          aroundMessageId: aroundMessageId,
          limit: limit,
        ),
        options: o,
      ),
      token: token,
    ),
  );

  /// Deletes a message and returns the tombstone the server now holds in its
  /// place, the same record `message.deleted` carries. The author may always
  /// delete their own; anybody else's needs `manage_messages` in the channel.
  /// Deleting one that is already deleted is not an error.
  Future<ChannelMessage> delete(
    String token, {
    required String messageId,
  }) async => ChannelMessage.fromProto(
    (await _channel.call(
      (o) => _text.deleteMessage(
        pb.DeleteMessageRequest(messageId: messageId),
        options: o,
      ),
      token: token,
    )).message,
  );
}
