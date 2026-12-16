import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_exception.dart';
import '../../servers/controllers/session_controller.dart';
import '../controllers/profiles.dart';
import '../models/member_profile.dart';
import 'username_dialog.dart';

/// Opens the editor for this person's profile on [serverId]: a picture and a
/// line about them, and the way to change their username. Only the username is
/// there when the server keeps no profiles.
Future<void> showProfileEditor(BuildContext context, String serverId) =>
    showDialog<void>(
      context: context,
      builder: (_) => ProfileEditor(serverId: serverId),
    );

class ProfileEditor extends ConsumerStatefulWidget {
  const ProfileEditor({super.key, required this.serverId});

  final String serverId;

  @override
  ConsumerState<ProfileEditor> createState() => _ProfileEditorState();
}

class _ProfileEditorState extends ConsumerState<ProfileEditor> {
  late final TextEditingController _about;
  Uint8List? _picture;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final self = ref
        .read(serverSessionProvider(widget.serverId))
        .valueOrNull
        ?.currentUser
        .userId;
    final current = self == null
        ? null
        : ref.read(
            memberProfileProvider((serverId: widget.serverId, userId: self)),
          );
    _picture = current?.picture;
    _about = TextEditingController(text: current?.about ?? '');
  }

  @override
  void dispose() {
    _about.dispose();
    super.dispose();
  }

  Future<void> _choosePicture() async {
    final picked = await FilePicker.pickFiles(type: FileType.image);
    if (picked.isEmpty || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final picture = await compute(
        profilePictureFrom,
        await picked.first.readAsBytes(),
      );
      if (!mounted) return;
      setState(() {
        if (picture == null) {
          _error = 'That picture could not be read. Try a JPEG or PNG.';
        } else {
          _picture = picture;
        }
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(profilesProvider(widget.serverId).notifier)
          .setOwn(MemberProfile(picture: _picture, about: _about.text));
      if (mounted) Navigator.of(context).pop();
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } on Object catch (e) {
      if (mounted) setState(() => _error = 'Your profile could not be saved.');
      debugPrint('profile editor: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final supported = ref.watch(profilesSupportedProvider(widget.serverId));
    final picture = _picture;

    return AlertDialog(
      title: const Text('Your profile'),
      // Taller than what a phone's keyboard leaves.
      scrollable: true,
      content: SizedBox(
        width: 360,
        child: !supported
            ? Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  UsernameTile(
                    serverId: widget.serverId,
                    contentPadding: EdgeInsets.zero,
                  ),
                  const Text('This server does not keep profiles.'),
                ],
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: CircleAvatar(
                      radius: 48,
                      backgroundColor:
                          theme.colorScheme.surfaceContainerHighest,
                      backgroundImage: picture == null
                          ? null
                          : MemoryImage(picture),
                      child: picture == null
                          ? Icon(
                              Icons.person_outline,
                              size: 40,
                              color: theme.colorScheme.onSurfaceVariant,
                            )
                          : null,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 8,
                    children: [
                      TextButton.icon(
                        onPressed: _busy ? null : _choosePicture,
                        icon: const Icon(Icons.image_outlined, size: 18),
                        label: Text(
                          picture == null ? 'Choose picture' : 'Change',
                        ),
                      ),
                      if (picture != null)
                        TextButton(
                          onPressed: _busy
                              ? null
                              : () => setState(() => _picture = null),
                          child: const Text('Remove'),
                        ),
                    ],
                  ),
                  UsernameTile(
                    serverId: widget.serverId,
                    contentPadding: EdgeInsets.zero,
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _about,
                    enabled: !_busy,
                    maxLength: MemberProfile.maxAbout,
                    maxLines: 3,
                    minLines: 1,
                    decoration: const InputDecoration(
                      labelText: 'About you',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  Text(
                    'Encrypted on this device. Members see it once they '
                    'have read a message from you; the server cannot.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        _error!,
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                    ),
                ],
              ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: Text(supported ? 'Cancel' : 'Close'),
        ),
        if (supported)
          FilledButton(
            onPressed: _busy ? null : _save,
            child: const Text('Save'),
          ),
      ],
    );
  }
}
