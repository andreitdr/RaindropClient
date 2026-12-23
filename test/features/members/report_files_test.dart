// What a report of files reveals, and how an administrator is shown it.
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raindrop_client/core/crypto/attachment_cipher.dart';
import 'package:raindrop_client/core/crypto/message_payload.dart';
import 'package:raindrop_client/core/network/attachments_api.dart';
import 'package:raindrop_client/core/network/grpc/protocol.dart' as pb;
import 'package:raindrop_client/core/network/text_messages_api.dart';
import 'package:raindrop_client/core/theme/app_colors.dart';
import 'package:raindrop_client/features/chat/controllers/attachment_transfers.dart';
import 'package:raindrop_client/features/chat/controllers/chat_controller.dart';
import 'package:raindrop_client/features/chat/models/message.dart';
import 'package:raindrop_client/features/chat/models/message_updates.dart';
import 'package:raindrop_client/features/chat/widgets/attachments/file_card.dart';
import 'package:raindrop_client/features/chat/widgets/message_row.dart';
import 'package:raindrop_client/features/members/models/report_files.dart';
import 'package:raindrop_client/features/members/widgets/report_files.dart';
import 'package:raindrop_client/features/servers/controllers/session_controller.dart';
import 'package:raindrop_client/features/servers/controllers/user_lookup.dart';

final _hash = Uint8List(32);
Uint8List _key(int fill) => Uint8List(32)..fillRange(0, 32, fill);

ReportedFile _file(
  String id, {
  String kind = 'file',
  String extension = 'pdf',
  Uint8List? key,
}) => ReportedFile(
  attachmentId: id,
  kind: kind,
  extension: extension,
  ciphertextSize: attachmentCiphertextLength(2048),
  ciphertextSha256: _hash,
  key: key,
);

MessageReport _report(List<ReportedFile> files) => MessageReport(
  reportId: 'r1',
  messageId: 'm1',
  channelId: 'c1',
  authorId: 'alice',
  senderDeviceId: 'd1',
  reporterId: 'bob',
  body: '',
  reason: null,
  messageSentAtUtc: DateTime.utc(2026),
  reportedAtUtc: DateTime.utc(2026),
  files: files,
);

AttachmentDescriptor _descriptor(String id, {ThumbnailDescriptor? preview}) =>
    AttachmentDescriptor(
      attachmentId: id,
      key: _key(id.length),
      name: 'holiday.pdf',
      mimeType: 'application/pdf',
      size: 10,
      ciphertextSha256: _hash,
      thumbnail: preview,
    );

ChatMessage _message(List<AttachmentDescriptor> files) => ChatMessage(
  id: 'm1',
  authorId: 'alice',
  content: '',
  sentAt: DateTime.utc(2026),
  senderDeviceId: 'd1',
  attestation: Uint8List(64),
  clientMessageId: 'c',
  clientSentAt: DateTime.utc(2026),
  payloadType: MessagePayload.filesType,
  attachments: [
    for (final f in files)
      ChatAttachment(
        name: f.name,
        size: f.size,
        mimeType: f.mimeType,
        descriptor: f,
      ),
  ],
);

/// Records whether each report was to reveal the files.
class _FakeChat extends ChatController {
  static final revealed = <bool>[];

  @override
  Future<ChatTimeline> build(ChatScope arg) async =>
      const ChatTimeline(messages: []);

  @override
  Future<void> report(
    ChatMessage message, {
    ChatUpdate? edit,
    String? reason,
    bool revealFiles = false,
  }) async => revealed.add(revealFiles);
}

class _NoSession extends ServerSessionController {
  @override
  Future<ServerSession?> build(String serverId) async => null;
}

void main() {
  test('a ciphertext length says how long the file is', () {
    const segment = 64 * 1024;
    for (final size in [0, 1, segment - 1, segment, segment + 1, 5 * segment]) {
      expect(attachmentPlaintextLength(attachmentCiphertextLength(size)), size);
    }
    expect(attachmentPlaintextLength(0), 0);
    expect(attachmentPlaintextLength(35), 0);
  });

  test('a key that is not a whole one reads as none', () {
    ReportedFile read(List<int>? key) =>
        ReportedFile.fromProto(pb.ReportedFile(attachmentId: 'a', key: key));
    expect(read(_key(1)).key, _key(1));
    expect(read(null).key, isNull);
    expect(read([1, 2]).key, isNull);
  });

  test('a report reveals each file and preview once', () {
    final preview = ThumbnailDescriptor(
      attachmentId: 'preview',
      key: _key(9),
      ciphertextSha256: _hash,
    );
    final revealed = revealedFilesOf(
      _message([
        _descriptor('a', preview: preview),
        _descriptor('bb'),
        _descriptor('a'),
      ]),
    );
    expect(revealed.map((f) => f.attachmentId), ['a', 'preview', 'bb']);
    expect(revealed.map((f) => f.key), [_key(1), _key(9), _key(2)]);
  });

  test('reported files are numbered, keep the server\'s type and go through '
      'the report', () {
    final files = reportAttachments(
      _report([
        _file('a', extension: 'jpg', key: _key(1)),
        _file('a-preview', kind: 'thumbnail', extension: 'jpg', key: _key(2)),
        _file('b', extension: '', key: _key(3)),
        _file('c', extension: 'mp4'),
        _file('c-preview', kind: 'thumbnail', key: _key(4)),
      ]),
    );
    expect(files.map((f) => f.name), [
      'Reported file 1.jpg',
      'Reported file 2',
      'Reported file 3.mp4',
    ]);
    expect(files.map((f) => f.size), everyElement(2048));
    expect(files.map((f) => f.reportId), everyElement('r1'));
    expect(files.map((f) => f.extensionMismatch), everyElement(isFalse));
    expect(files[0].mimeType, 'image/jpeg');
    expect(files[0].descriptor!.thumbnail!.attachmentId, 'a-preview');
    expect(files[1].descriptor!.thumbnail, isNull);
    // No key: listed, and nothing to open.
    expect(files.map((f) => f.unavailable), [false, false, true]);
  });

  Widget app(Widget child, {bool reveals = true}) => ProviderScope(
    overrides: [
      chatProvider.overrideWith(_FakeChat.new),
      reportsRevealFilesProvider.overrideWith((ref, _) async => reveals),
      attachmentPolicyProvider.overrideWith(
        (ref, _) async =>
            const AttachmentPolicy(enabled: true, maximumFileBytes: 1),
      ),
      userLookupProvider.overrideWith((ref, who) async => null),
      serverSessionProvider.overrideWith(_NoSession.new),
    ],
    child: MaterialApp(
      theme: ThemeData(extensions: const [AppSurfaces.light]),
      home: Scaffold(body: child),
    ),
  );

  testWidgets('shows no file until asked, and can hide them again', (
    tester,
  ) async {
    await tester.pumpWidget(
      app(
        ReportFiles(
          serverId: 's1',
          report: _report([_file('a', key: _key(1)), _file('b', key: _key(1))]),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(FileCard), findsNothing);

    await tester.tap(find.text('Show 2 files'));
    await tester.pumpAndSettle();
    expect(find.byType(FileCard), findsNWidgets(2));
    expect(find.text('Reported file 1.pdf'), findsOneWidget);

    await tester.tap(find.text('Hide files'));
    await tester.pumpAndSettle();
    expect(find.byType(FileCard), findsNothing);
  });

  testWidgets('says so when no key is left, and nothing without files', (
    tester,
  ) async {
    await tester.pumpWidget(
      app(ReportFiles(serverId: 's1', report: _report([_file('a')]))),
    );
    expect(
      find.textContaining('1 file, which cannot be opened'),
      findsOneWidget,
    );
    expect(find.byType(OutlinedButton), findsNothing);

    await tester.pumpWidget(
      app(ReportFiles(serverId: 's1', report: _report(const []))),
    );
    expect(find.byType(Text), findsNothing);
  });

  for (final reveals in [true, false]) {
    testWidgets(
      'reporting ${reveals ? 'says the files go too' : 'to an older server keeps the files back'}',
      (tester) async {
        _FakeChat.revealed.clear();
        await tester.pumpWidget(
          app(
            MessageRow(
              scope: (serverId: 's1', channelId: 'c1'),
              message: _message([_descriptor('a')]),
              currentUserId: 'bob',
              canDelete: false,
            ),
            reveals: reveals,
          ),
        );
        await tester.pumpAndSettle();
        await tester.longPress(find.byType(MessageRow));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Report message'));
        await tester.pumpAndSettle();

        expect(
          find.textContaining('its text and files'),
          reveals ? findsOneWidget : findsNothing,
        );
        await tester.tap(find.widgetWithText(FilledButton, 'Report'));
        await tester.pumpAndSettle();
        expect(_FakeChat.revealed, [reveals]);
      },
    );
  }
}
