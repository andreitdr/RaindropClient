import 'package:flutter/material.dart';

import '../../../core/network/text_messages_api.dart';
import '../../chat/widgets/attachments/attachment_previews.dart';
import '../models/report_files.dart';

/// The files a reported message carried. Nothing is fetched, not even a
/// preview, until the administrator asks to see them: what was reported may be
/// something nobody wants to come across by scrolling.
class ReportFiles extends StatefulWidget {
  const ReportFiles({super.key, required this.serverId, required this.report});

  final String serverId;
  final MessageReport report;

  @override
  State<ReportFiles> createState() => _ReportFilesState();
}

class _ReportFilesState extends State<ReportFiles> {
  bool _shown = false;

  @override
  Widget build(BuildContext context) {
    final attachments = reportAttachments(widget.report);
    if (attachments.isEmpty) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final count = attachments.length == 1
        ? '1 file'
        : '${attachments.length} files';
    final openable = attachments.any((a) => !a.unavailable);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!openable)
            Text(
              '$count, which cannot be opened from this report: the '
              'reporter\'s app did not send the keys, or the report was closed '
              'more than a week ago.',
              style: theme.textTheme.bodySmall,
            )
          else
            OutlinedButton.icon(
              icon: Icon(
                _shown
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined,
              ),
              label: Text(_shown ? 'Hide files' : 'Show $count'),
              onPressed: () => setState(() => _shown = !_shown),
            ),
          if (openable && _shown)
            MessageAttachments(
              serverId: widget.serverId,
              attachments: attachments,
            ),
        ],
      ),
    );
  }
}
